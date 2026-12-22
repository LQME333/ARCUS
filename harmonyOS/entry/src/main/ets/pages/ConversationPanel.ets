import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { image } from '@kit.ImageKit';
import { media } from '@kit.MediaKit';
import { fileUri } from '@kit.CoreFileKit';
import { ChatItem, chatItems, ChatRecord, CHAT_TEXT_LIMIT, chatKind, shownKind } from '../common/ConversationStore';
import { PastedContent, runtime, SendResult } from '../common/Runtime';
import { confirmDeviceDeletion } from '../common/DeviceActions';
import { MAX_FILES, Peer, Phase, SMOOTH_RATE, Transfer, utf8 } from '../model/Protocol';
import { mimeType } from '../network/FileTransfer';

/** Full date and 24-hour time, for the file details. */
function fullTime(ms: number): string {
  const d = new Date(ms);
  const two = (n: number): string => (n < 10 ? '0' : '') + n;
  return `${d.getFullYear()}/${d.getMonth() + 1}/${d.getDate()} ${two(d.getHours())}:${two(d.getMinutes())}`;
}

/** 24-hour time; the date is added for older days (same on every platform, whatever the system locale). */
function messageTime(ms: number): string {
  const d = new Date(ms), now = new Date();
  const two = (n: number): string => (n < 10 ? '0' : '') + n;
  const time = `${two(d.getHours())}:${two(d.getMinutes())}`;
  if (d.toDateString() === now.toDateString()) { return time; }
  return (d.getFullYear() === now.getFullYear() ? '' : `${d.getFullYear()}/`) + `${d.getMonth() + 1}/${d.getDate()} ${time}`;
}

const KINDS: string[] = ['text', 'image', 'video', 'pdf', 'spreadsheet', 'document', 'audio', 'archive', 'other'];

@Component
export struct ConversationPanel {
  @Prop peer: Peer;
  @Prop @Watch('peerChanged') peerID: string = '';
  @Prop online: boolean = false;
  @Prop @Watch('recordsChanged') records: ChatRecord[] = [];
  @Prop transfer: Transfer | undefined = undefined;
  @Prop notice: string = '';
  @Prop embedded: boolean = false;
  @Prop compactHeight: boolean = false;
  @State private draft: string = '';
  @State private search: string = '';
  @State private kind: string = '';
  @State private days: number = 0;
  @State private filters: boolean = false;
  @State private sending: boolean = false;
  @State private error: string = '';
  @State private renaming: boolean = false;
  @State private newName: string = '';
  /** Files waiting to be sent from this conversation: chosen or pasted. Swipe the tray sideways to see them all. */
  @State private staged: string[] = [];
  /** The attachment whose menu is open: long press (touch) or right click (mouse) set it. */
  @State private menuFor: string = '';
  /** Cards of several files that are open as a list. */
  @State private expanded: string[] = [];
  private readonly list: Scroller = new Scroller();
  private scrollTimer: number = -1;
  private settleTimer: number = -1;
  /** Peer, record count and newest record last seen: the app republishes the same records many times a minute. */
  private shownKey: string = '';
  private gone: boolean = false;
  /**
   * The last message that failed. Sent again untouched it keeps its id, so it cannot appear twice; once the field was
   * edited it is a new message. It may still have arrived, and then a sync brings it into the conversation.
   */
  private failedId: string = '';
  private failedText: string = '';
  private failedEdited: boolean = false;

  aboutToAppear(): void { this.recordsChanged(); }
  aboutToDisappear(): void {
    this.gone = true;
    clearTimeout(this.scrollTimer);
    clearTimeout(this.settleTimer);
  }

  /**
   * Follows the newest message only when the conversation really changed, and only when the reader is already at the
   * bottom or just sent it. Scrolling to the bottom on every refresh made the list jump back and flicker while the
   * reader was scrolling up through older messages.
   */
  private recordsChanged(): void {
    this.failedArrived();
    const newest = this.records.length > 0 ? this.records[this.records.length - 1] : undefined;
    const key = this.peerID + '|' + this.records.length + '|' + (newest?.id ?? '');
    if (key === this.shownKey) { return; }
    // A conversation opens empty and its records arrive a moment later: that still counts as opening it.
    const opened = !this.shownKey.startsWith(this.peerID + '|') || this.shownKey === this.peerID + '|0|';
    this.shownKey = key;
    if (this.filters) { return; }
    if (!opened && !newest?.outgoing && !this.list.isAtEnd()) { return; }
    clearTimeout(this.scrollTimer);
    clearTimeout(this.settleTimer);
    this.scrollTimer = setTimeout((): void => { this.list.scrollEdge(Edge.Bottom); }, 45);
    // Pictures take their real height once loaded; when a conversation opens, follow them to the bottom once more.
    if (opened) { this.settleTimer = setTimeout((): void => { this.list.scrollEdge(Edge.Bottom); }, 600); }
  }

  /** The failed message is in the conversation after all: nothing is left to send again. */
  private failedArrived(): void {
    if (this.failedId === '' || !this.records.some((record: ChatRecord): boolean =>
      record.outgoing && record.id === this.failedId)) { return; }
    this.failedId = '';
    if (this.draft.trim() === this.failedText) { this.draft = ''; }
    if (this.error === 'chat_send_error') { this.error = ''; }
  }

  private peerChanged(): void {
    this.draft = '';
    this.failedId = '';
    this.staged = [];
    this.search = '';
    this.kind = '';
    this.days = 0;
    this.filters = false;
    this.error = '';
    this.renaming = false;
    this.shownKey = '';
    this.recordsChanged();
  }

  private visibleRecords(): ChatRecord[] {
    const query = this.search.trim().toLowerCase();
    const since = this.days === 0 ? 0 : Date.now() - this.days * 86400000;
    return this.records.filter((entry: ChatRecord): boolean => entry.date >= since &&
      (this.kind === '' || shownKind(entry) === this.kind) && (query === '' || entry.body.toLowerCase().includes(query)));
  }

  private title(key: string): string { return runtime()?.string(key) ?? ''; }

  private typeMenu(): Array<MenuElement> {
    const all: MenuElement = { value: this.title('chat_all'), action: (): void => { this.kind = ''; } };
    return [all, ...KINDS.map((kind: string): MenuElement => ({
      value: this.title('chat_kind_' + kind), action: (): void => { this.kind = kind; }
    }))];
  }

  private toast(key: string): void {
    try { this.getUIContext().getPromptAction().showToast({ message: this.title(key), duration: 1800 }); } catch (_) {}
  }

  private stage(uris: string[]): void {
    if (uris.length === 0) { return; }
    const next = this.staged.slice();
    for (const uri of uris) { if (!next.includes(uri)) { next.push(uri); } }
    if (next.length > MAX_FILES) {
      next.splice(MAX_FILES);
      this.toast('tray_limit');
    }
    this.staged = next;
  }

  private async pick(visuals: boolean): Promise<void> {
    const peer = this.peerID;
    const uris = await runtime()?.pickFiles(visuals) ?? [];
    if (this.peerID === peer) { this.stage(uris); }
  }

  private async paste(): Promise<void> {
    const peer = this.peerID;
    const pasted: PastedContent = await runtime()?.pasteForChat() ?? { uris: [], text: '' };
    if (this.peerID !== peer) { return; }
    this.stage(pasted.uris);
    if (pasted.text !== '' && this.peer.info.arcusChat === true) {
      this.failedEdited = true;
      this.draft = (this.draft + pasted.text).slice(0, CHAT_TEXT_LIMIT);
    }
    if (pasted.failed || (pasted.uris.length === 0 && pasted.text === '')) { this.toast('paste_failed'); }
  }

  private canSend(): boolean {
    if (this.sending || !this.online) { return false; }
    if (this.staged.length > 0) { return true; }
    return this.peer.info.arcusChat === true && this.draft.trim() !== '';
  }

  private async send(): Promise<void> {
    if (this.staged.length > 0 && this.online) {
      const files = this.staged;
      this.staged = [];
      this.error = '';
      void this.sendFiles(files);
      if (this.draft.trim() === '' || this.peer.info.arcusChat !== true) { return; }
    }
    const message = this.draft.trim();
    if (this.sending || !message || !this.online || this.peer.info.arcusChat !== true) { return; }
    if (utf8(message).length > CHAT_TEXT_LIMIT) { this.error = 'chat_too_long'; return; }
    this.sending = true;
    this.error = '';
    const peer = this.peerID;
    const id = this.failedId !== '' && !this.failedEdited ? this.failedId : util.generateRandomUUID();
    this.failedId = '';
    const sent = await runtime()?.sendChat(peer, message, id);
    if (this.peerID === peer) {
      if (sent) {
        this.draft = '';
      } else {
        this.error = 'chat_send_error';
        this.failedId = id;
        this.failedText = message;
        this.failedEdited = this.draft.trim() !== message;
        // A sync may have brought it while this answer was awaited.
        this.failedArrived();
      }
    }
    this.sending = false;
  }

  /** Files that could not be sent go back to the tray, with the reason, so nothing is lost without a word. */
  private async sendFiles(files: string[]): Promise<void> {
    const peer = this.peerID;
    const result: SendResult = await runtime()?.sendStaged(this.peer, files) ?? { error: 'transfer_failed', unsent: files };
    if (result.error === '') { return; }
    if (this.gone || this.peerID !== peer) { runtime()?.notice(result.error); return; }
    this.staged = [...result.unsent, ...this.staged.filter((uri: string): boolean => !result.unsent.includes(uri))]
      .slice(0, MAX_FILES);
    this.error = result.error;
  }

  private confirmDelete(): void {
    const peer = this.peerID;
    confirmDeviceDeletion(this.getUIContext(), peer.startsWith('web-'), (): void => {
      runtime()?.deleteDevice(peer).then((success: boolean): void => {
        if (!success && this.peerID === peer) { this.error = 'device_delete_failed'; }
      });
    });
  }

  private async rename(): Promise<void> {
    const peer = this.peerID;
    const renamed = await runtime()?.renameWebDevice(peer, this.newName);
    if (this.peerID !== peer) { return; }
    if (renamed) { this.renaming = false; this.error = ''; } else { this.error = 'device_rename_failed'; }
  }

  private confirmClear(): void {
    this.getUIContext().showAlertDialog({
      title: this.title('chat_clear'),
      message: this.title('chat_clear_help'),
      primaryButton: { value: this.title('transfer_cancel'), action: (): void => {} },
      secondaryButton: {
        value: this.title('chat_clear'),
        fontColor: '#C43652',
        action: (): void => {
          runtime()?.clearChat(this.peerID).then((success: boolean): void => {
            if (!success) { this.error = 'chat_storage_error'; }
          });
        }
      }
    });
  }

  build() {
    Column({ space: this.compactHeight ? 6 : 9 }) {
      Row({ space: 10 }) {
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.chevron_left')).fontSize(21).fontColor([$r('app.color.accent')])
        }
        .width(42).height(42).backgroundColor($r('app.color.symbol_well'))
        .accessibilityText($r('app.string.settings_back'))
        .onClick((): void => runtime()?.closeChat())
        Column({ space: 3 }) {
          Text(this.peer.info.alias).fontSize(19).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Row({ space: 5 }) {
            Circle({ width: 6, height: 6 }).fill(this.online && this.peer.away !== true ? '#409C78' : '#82909A')
            Text(!this.online ? $r('app.string.device_offline') : this.peer.info.deviceType !== 'web' ? $r('app.string.device_online') :
              this.peer.away === true ? $r('app.string.device_web_offline') : $r('app.string.device_web'))
              .fontSize(13).fontColor($r('app.color.muted'))
          }
        }
        .alignItems(HorizontalAlign.Start).layoutWeight(1)
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.line_3_horizontal')).fontSize(20).fontColor([$r('app.color.accent')])
        }
        .width(42).height(42).backgroundColor($r('app.color.symbol_well'))
        .accessibilityText($r('app.string.chat_filters'))
        .onClick((): void => { this.filters = !this.filters; })
      }
      .width('100%')
      Divider().color($r('app.color.surface_edge'))
      if (this.filters) { this.filterPanel() }
      List({ space: 8, scroller: this.list }) {
        if (this.visibleRecords().length === 0) {
          ListItem() {
            // "No matching records" only makes sense while a search or filter is active.
            Text(this.records.length === 0 && this.search === '' && this.kind === '' && this.days === 0 ?
              $r('app.string.chat_no_messages') : $r('app.string.chat_empty')).fontSize(14).fontColor($r('app.color.muted'))
              .width('100%').textAlign(TextAlign.Center).padding(21)
          }
        }
        ForEach(chatItems(this.visibleRecords()), (item: ChatItem) => {
          ListItem() {
            if (item.records.length > 1) { this.groupCard(item.records, item.key) } else { this.entry(item.records[0]) }
          }
        }, (item: ChatItem): string => item.key)
      }
      .layoutWeight(1).width('100%').scrollBar(BarState.Auto)
      if (this.transfer && this.transfer.peer === this.peerID) {
        if (this.transfer.phase === Phase.Waiting) {
          Text($r('app.string.transfer_waiting')).fontSize(13).fontColor($r('app.color.muted'))
        } else if (this.transfer.phase === Phase.Running && this.transfer.id === '') {
          // An upload to a web device reports no progress.
          LoadingProgress().width(27).height(27).color($r('app.color.accent'))
        } else if (this.transfer.phase === Phase.Running) {
          Progress({ value: this.transfer.bytes, total: Math.max(1, this.transfer.total) })
            .color($r('app.color.accent')).width('100%')
        }
      }
      if (this.error !== '' || this.notice === 'chat_storage_error' || this.notice === 'transfer_failed' ||
        this.notice === 'window_pin_error') {
        Text(this.title(this.error || this.notice)).fontSize(13).fontColor($r('app.color.muted'))
      }
      this.composer()
    }
    .width('100%').height('100%')
    .padding({ left: this.embedded ? 18 : 16, top: this.compactHeight ? 6 : 12,
      right: this.embedded ? 18 : 16, bottom: this.compactHeight ? 6 : 13 })
  }

  @Builder
  private filterPanel() {
    Column({ space: 7 }) {
      TextInput({ text: this.search, placeholder: $r('app.string.chat_search') })
        .onChange((value: string): void => { this.search = value; }).height(38).width('100%')
      Row({ space: 7 }) {
        Button(this.days === 7 ? $r('app.string.chat_week') : this.days === 30 ?
          $r('app.string.chat_month') : $r('app.string.chat_time'))
          .buttonStyle(ButtonStyleMode.TEXTUAL).fontSize(13).fontColor($r('app.color.accent'))
          .bindMenu([
            { value: this.title('chat_all'), action: (): void => { this.days = 0; } },
            { value: this.title('chat_week'), action: (): void => { this.days = 7; } },
            { value: this.title('chat_month'), action: (): void => { this.days = 30; } }
          ], { placement: Placement.BottomLeft })
        Button(this.kind === '' ? $r('app.string.chat_type') : this.title('chat_kind_' + this.kind))
          .buttonStyle(ButtonStyleMode.TEXTUAL).fontSize(13).fontColor($r('app.color.accent'))
          .bindMenu(this.typeMenu(), { placement: Placement.BottomLeft })
      }
      .width('100%')
      Row({ space: 7 }) {
        Text(runtime()?.string('chat_storage', runtime()?.size(
          this.records.reduce((sum: number, record: ChatRecord): number => sum + record.bytes, 0)) ?? '') ?? '')
          .fontSize(12).fontColor($r('app.color.muted')).layoutWeight(1)
        Button($r('app.string.chat_clear')).buttonStyle(ButtonStyleMode.TEXTUAL)
          .fontSize(13).fontColor('#C43652').enabled(this.records.length > 0)
          .onClick((): void => this.confirmClear())
      }
      .width('100%')
      if (this.renaming) {
        Row({ space: 7 }) {
          TextInput({ text: this.newName, placeholder: $r('app.string.device_name') }).maxLength(64)
            .onChange((value: string): void => { this.newName = value; }).height(38).layoutWeight(1)
          Button($r('app.string.settings_save')).buttonStyle(ButtonStyleMode.TEXTUAL)
            .fontSize(13).fontColor($r('app.color.accent'))
            .onClick((): void => { void this.rename(); })
        }
        .width('100%')
      }
      Row({ space: 7 }) {
        Blank()
        if (this.peerID.startsWith('web-')) {
          Button($r('app.string.device_rename')).buttonStyle(ButtonStyleMode.TEXTUAL)
            .fontSize(13).fontColor($r('app.color.accent'))
            .onClick((): void => { this.newName = this.peer.info.alias; this.renaming = !this.renaming; })
        }
        Button($r('app.string.device_delete')).buttonStyle(ButtonStyleMode.TEXTUAL)
          .fontSize(13).fontColor('#C43652')
          .onClick((): void => this.confirmDelete())
      }
      .width('100%')
    }
    .alignItems(HorizontalAlign.Start).padding(9).width('100%').borderRadius(13)
    .backgroundColor($r('app.color.card_background'))
  }

  @Builder
  private tray() {
    Column({ space: 4 }) {
      Text(this.title('tray_count').replace('%s', String(this.staged.length)))
        .fontSize(12).fontColor($r('app.color.muted'))
      Scroll() {
        Row({ space: 8 }) {
          ForEach(this.staged, (uri: string) => {
            Stack({ alignContent: Alignment.TopEnd }) {
              if (['image', 'video'].includes(chatKind(this.stagedName(uri), ''))) {
                ChatThumbnail({ path: uri, video: chatKind(this.stagedName(uri), '') === 'video',
                  thumbnailWidth: 74, thumbnailHeight: 74 })
              } else {
                Text(this.stagedName(uri)).fontSize(11).fontColor($r('app.color.ink')).maxLines(3)
                  .textOverflow({ overflow: TextOverflow.Ellipsis }).textAlign(TextAlign.Center)
                  .width(74).height(74).padding({ left: 6, right: 6, top: 24, bottom: 6 }).borderRadius(10)
                  .backgroundColor($r('app.color.symbol_well'))
              }
              Button({ type: ButtonType.Circle }) {
                Text('×').fontSize(15).fontColor(Color.White)
              }
              .width(24).height(24).margin(3).backgroundColor('#B3281F31')
              .accessibilityText(this.title('file_remove') + ' ' + this.stagedName(uri))
              .onClick((): void => { this.staged = this.staged.filter((item: string): boolean => item !== uri); })
            }
          }, (uri: string): string => uri)
        }
      }
      .scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%').align(Alignment.Start)
    }
    .alignItems(HorizontalAlign.Start).width('100%')
  }

  private stagedName(uri: string): string {
    try { return new fileUri.FileUri(uri).name || uri.slice(uri.lastIndexOf('/') + 1); }
    catch (_) { return decodeURIComponent(uri.slice(uri.lastIndexOf('/') + 1)); }
  }

  @Builder
  private composer() {
    if (this.staged.length > 0) { this.tray() }
    Row({ space: 6 }) {
      Button({ type: ButtonType.Circle }) {
        SymbolGlyph($r('sys.symbol.paperclip')).fontSize(18).fontColor([$r('app.color.accent')])
      }
      .width(40).height(40).backgroundColor($r('app.color.symbol_well'))
      .accessibilityText($r('app.string.chat_attach')).enabled(this.online)
      .onClick((): void => { void this.pick(false); })
      Button({ type: ButtonType.Circle }) {
        Image($r('app.media.arcus_chat_photo')).width(19).height(19).fillColor($r('app.color.accent'))
      }
      .width(40).height(40).backgroundColor($r('app.color.symbol_well'))
      .accessibilityText($r('app.string.chat_media')).enabled(this.online)
      .onClick((): void => { void this.pick(true); })
      if (this.online) {
        // Pastes files, pictures (screenshots) and text; the system only lets an app read the clipboard this way.
        PasteButton({ icon: PasteIconStyle.LINES, buttonType: ButtonType.Circle })
          .width(40).height(40).iconSize(18).iconColor($r('app.color.accent'))
          .backgroundColor($r('app.color.symbol_well'))
          .onClick((_event: ClickEvent, result: PasteButtonOnClickResult): void => {
            if (result === PasteButtonOnClickResult.SUCCESS) { void this.paste(); }
          })
      }
      TextInput({ text: this.draft, placeholder: this.online && this.peer.info.arcusChat !== true ?
        $r('app.string.chat_text_unavailable') : $r('app.string.chat_placeholder') })
        .enabled(this.online && this.peer.info.arcusChat === true && !this.sending)
        .maxLength(CHAT_TEXT_LIMIT).height(40).layoutWeight(1)
        .enterKeyType(EnterKeyType.Send)
        .onChange((value: string): void => {
          if (value !== this.draft) { this.failedEdited = true; }
          this.draft = value;
        })
        .onSubmit((): void => { void this.send(); })
      // Shared design: the send button uses the orange-to-violet brand gradient on every platform.
      Button($r('app.string.chat_send_short'), { type: ButtonType.Capsule })
      .height(40).padding({ left: 16, right: 16 }).fontSize(15).fontWeight(FontWeight.Medium).fontColor(Color.White)
      .backgroundColor(Color.Transparent)
      .linearGradient({ angle: 135, colors: [['#FF8A3D', 0], ['#8B5CF6', 1]] })
      .opacity(this.canSend() ? 1 : 0.45)
      .accessibilityText($r('app.string.chat_send'))
      .enabled(this.canSend())
      .onClick((): void => { void this.send(); })
    }
    .width('100%')
  }

  @Builder
  private entry(record: ChatRecord) {
    Row() {
      Column({ space: 5 }) {
        if (record.kind === 'text') {
          // Shared design: outgoing bubbles use the orange-to-violet brand gradient with white text.
          Text(record.body).fontSize(16).fontColor(record.outgoing ? Color.White : $r('app.color.ink'))
            .copyOption(CopyOptions.LocalDevice).textSelectable(TextSelectableMode.SELECTABLE_UNFOCUSABLE)
            .padding({ left: 12, right: 12, top: 8, bottom: 8 })
            .borderRadius({ topLeft: 16, topRight: 16, bottomLeft: record.outgoing ? 16 : 6, bottomRight: record.outgoing ? 6 : 16 })
            .backgroundColor(record.outgoing ? Color.Transparent : $r('app.color.card_background'))
            .linearGradient(record.outgoing ? { angle: 135, colors: [['#FF8A3D', 0], ['#8B5CF6', 1]] } :
              { angle: 135, colors: [['#00000000', 0], ['#00000000', 1]] })
        } else {
          Button({ type: ButtonType.Normal }) {
            if (shownKind(record) === 'image' || shownKind(record) === 'video') {
              ChatThumbnail({ path: runtime()?.chatAttachment(this.peerID, record) ?? '', video: shownKind(record) === 'video',
                fitShape: true })
                .accessibilityText(record.body)
            } else {
              this.document(record)
            }
          }
          .borderRadius(13).backgroundColor($r('app.color.card_background'))
          .padding(0).constraintSize({ maxWidth: '100%' })
          .onClick((): void => { void runtime()?.openChatAttachment(this.peerID, record); })
          // Hold (touch) or right-click (mouse): open, copy, save. A second bindContextMenu would replace the
          // first, so one state-driven menu serves both.
          .gesture(LongPressGesture().onAction((): void => { this.menuFor = record.id; }))
          .onMouse((event: MouseEvent): void => {
            if (event.button === MouseButton.Right && event.action === MouseAction.Release) {
              this.menuFor = record.id;
            }
          })
          .bindContextMenu(this.menuFor === record.id, this.fileMenu(record), {
            onDisappear: (): void => { if (this.menuFor === record.id) { this.menuFor = ''; } }
          })
        }
        Text(messageTime(record.date))
          .fontSize(11).fontColor($r('app.color.muted'))
      }
      .alignItems(record.outgoing ? HorizontalAlign.End : HorizontalAlign.Start)
      .constraintSize({ maxWidth: '82%' })
    }
    .width('100%').justifyContent(record.outgoing ? FlexAlign.End : FlexAlign.Start)
  }

  @Builder
  private fileMenu(record: ChatRecord) {
    Menu() {
      MenuItem({ content: this.title('file_open') })
        .onClick((): void => { void runtime()?.openChatAttachment(this.peerID, record); })
      MenuItem({ content: this.title('file_copy') })
        .onClick((): void => {
          runtime()?.copyChatAttachment(this.peerID, record).then((done: boolean): void => {
            this.toast(done ? 'file_copied' : 'transfer_failed');
          });
        })
      MenuItem({ content: this.title('file_save') })
        .onClick((): void => {
          runtime()?.saveChatAttachment(this.peerID, record).then((message: string): void => {
            if (message !== '') { this.toast(message); }
          });
        })
      if (shownKind(record) === 'image' || shownKind(record) === 'video') {
        MenuItem({ content: this.title('file_save_gallery') })
          .onClick((): void => {
            runtime()?.saveChatToGallery(this.peerID, record).then((message: string): void => {
              if (message !== '') { this.toast(message); }
            });
          })
      }
      MenuItem({ content: this.title('file_details') })
        .onClick((): void => { void this.showDetails(record); })
    }
  }

  private fill(key: string, values: string[]): string {
    let text = this.title(key);
    values.forEach((value: string): void => { text = text.replace('%s', (): string => value); });
    return text;
  }

  /** Name, kind, exact size, picture size, when and with whom. */
  private async showDetails(record: ChatRecord): Promise<void> {
    const path = runtime()?.chatAttachment(this.peerID, record) ?? '';
    let bytes = record.bytes;
    try { if (path !== '') { bytes = fs.statSync(path).size; } } catch (_) {}
    const lines: string[] = [
      this.fill('details_name', [record.body]),
      this.fill('details_kind', [mimeType(record.body)]),
      // Below 1,000 bytes the short form already is the exact size.
      bytes < 1000 ? this.fill('details_size_short', [runtime()?.size(bytes) ?? '']) :
        this.fill('details_size', [runtime()?.size(bytes) ?? '', new Intl.NumberFormat().format(bytes)])
    ];
    if (path !== '' && shownKind(record) === 'image') {
      try {
        const source = image.createImageSource(path);
        try {
          const info = await source.getImageInfo();
          lines.push(this.fill('details_dimensions', [String(info.size.width), String(info.size.height)]));
        } finally { await source.release(); }
      } catch (_) {}
    }
    lines.push(this.fill(record.outgoing ? 'details_sent' : 'details_received', [fullTime(record.date)]));
    lines.push(this.fill(record.outgoing ? 'details_to' : 'details_from', [this.peer.info.alias]));
    this.getUIContext().showAlertDialog({
      title: this.title('file_details'), message: lines.join('\n'), autoCancel: true, alignment: DialogAlignment.Center,
      confirm: { value: this.title('details_ok'), action: (): void => {} }
    });
  }

  private toggleGroup(key: string): void {
    this.getUIContext().animateTo({ duration: 260, curve: Curve.FastOutSlowIn, expectedFrameRateRange: SMOOTH_RATE }, (): void => {
      this.expanded = this.expanded.includes(key) ? this.expanded.filter((item: string): boolean => item !== key) :
        [...this.expanded, key];
    });
  }

  private extension(name: string): string {
    const dot = name.lastIndexOf('.');
    return dot < 0 ? '?' : name.slice(dot + 1, dot + 5).toUpperCase();
  }

  /** Several files sent together: one card with the first four and the count; a tap lists them all. */
  @Builder
  private groupCard(records: ChatRecord[], key: string) {
    Row() {
      Column({ space: 5 }) {
        Column() {
          Column({ space: 9 }) {
            Row({ space: 6 }) {
              ForEach(records.slice(0, 4), (record: ChatRecord, index: number) => {
                this.tile(record, 62, index === 3 ? records.length - 4 : 0)
              }, (record: ChatRecord): string => record.id)
            }
            Row() {
              Text(this.fill('group_summary', [String(records.length),
                runtime()?.size(records.reduce((sum: number, record: ChatRecord): number => sum + record.bytes, 0)) ?? '']))
                .fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink')).layoutWeight(1)
              SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(16).fontColor([$r('app.color.muted')])
                .rotate({ angle: this.expanded.includes(key) ? 180 : 0 })
            }
            .width('100%')
          }
          .width('100%')
          .onClick((): void => this.toggleGroup(key))
          if (this.expanded.includes(key)) {
            Column() {
              Divider().color($r('app.color.surface_edge')).margin({ top: 9, bottom: 4 })
              ForEach(records, (record: ChatRecord) => { this.groupRow(record) }, (record: ChatRecord): string => record.id)
            }
            .width('100%')
            .transition(TransitionEffect.OPACITY.animation({ duration: 220, expectedFrameRateRange: SMOOTH_RATE }))
          }
        }
        .padding(10).width(286).borderRadius(14).backgroundColor($r('app.color.card_background'))
        Text(messageTime(records[records.length - 1].date)).fontSize(11).fontColor($r('app.color.muted'))
      }
      .alignItems(records[0].outgoing ? HorizontalAlign.End : HorizontalAlign.Start)
    }
    .width('100%').justifyContent(records[0].outgoing ? FlexAlign.End : FlexAlign.Start)
  }

  @Builder
  private groupRow(record: ChatRecord) {
    Row({ space: 9 }) {
      this.tile(record, 36, 0)
      Column({ space: 2 }) {
        Text(record.body).fontSize(14).fontColor($r('app.color.ink')).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(runtime()?.size(record.bytes) ?? '').fontSize(11).fontColor($r('app.color.muted'))
      }
      .layoutWeight(1).alignItems(HorizontalAlign.Start)
    }
    .width('100%').padding({ top: 5, bottom: 5 })
    .onClick((): void => { void runtime()?.openChatAttachment(this.peerID, record); })
    .gesture(LongPressGesture().onAction((): void => { this.menuFor = record.id; }))
    .onMouse((event: MouseEvent): void => {
      if (event.button === MouseButton.Right && event.action === MouseAction.Release) { this.menuFor = record.id; }
    })
    .bindContextMenu(this.menuFor === record.id, this.fileMenu(record), {
      onDisappear: (): void => { if (this.menuFor === record.id) { this.menuFor = ''; } }
    })
  }

  /** A square in a card: the picture (photos and videos) or the extension in the kind's color; "+N" on the fourth. */
  @Builder
  private tile(record: ChatRecord, side: number, more: number) {
    Stack() {
      if (shownKind(record) === 'image' || shownKind(record) === 'video') {
        ChatThumbnail({ path: runtime()?.chatAttachment(this.peerID, record) ?? '', video: shownKind(record) === 'video',
          thumbnailWidth: side, thumbnailHeight: side })
      } else {
        Text(this.extension(record.body)).fontSize(side > 40 ? 11 : 9).fontWeight(FontWeight.Bold)
          .fontColor(fileColor(shownKind(record))).textAlign(TextAlign.Center)
          .width(side).height(side).borderRadius(side > 40 ? 10 : 8).backgroundColor($r('app.color.symbol_well'))
      }
      if (more > 0) {
        Text('+' + more).fontSize(17).fontWeight(FontWeight.Bold).fontColor(Color.White).textAlign(TextAlign.Center)
          .width(side).height(side).backgroundColor('#80140C24')
      }
    }
    .width(side).height(side).borderRadius(side > 40 ? 10 : 8).clip(true)
  }

  @Builder
  private document(record: ChatRecord) {
    Row({ space: 8 }) {
      Stack() {
        Image($r('app.media.arcus_chat_file')).width(21).height(21).fillColor(fileColor(shownKind(record))).draggable(false)
      }
      .width(34).height(34).borderRadius(9).backgroundColor($r('app.color.symbol_well'))
      Column({ space: 3 }) {
        Text(record.body).fontSize(14).fontColor($r('app.color.ink')).maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(runtime()?.size(record.bytes) ?? '').fontSize(11).fontColor($r('app.color.muted'))
      }
      .alignItems(HorizontalAlign.Start).constraintSize({ maxWidth: 195 })
    }.padding(9)
  }
}

export function fileColor(kind: string): string {
  switch (kind) {
    case 'pdf': return '#E14C59';
    case 'spreadsheet': return '#2C956C';
    case 'document': return '#4083DC';
    case 'audio': return '#A871DB';
    case 'archive': return '#CA7728';
    default: return '#7C7992';
  }
}

/** Width ÷ height of each picture already shown, so a bubble that scrolls back keeps its shape at once. */
const thumbnailShapes: Map<string, number> = new Map<string, number>();

@Component
export struct ChatThumbnail {
  @Prop path: string = '';
  @Prop video: boolean = false;
  @Prop thumbnailWidth: number = 190;
  @Prop thumbnailHeight: number = 122;
  /** A chat bubble: takes the picture's own shape (at most 240 × 260, cropped past 120 × 90), so no empty bands. */
  @Prop fitShape: boolean = false;
  @State private thumbnail: image.PixelMap | undefined = undefined;
  @State private ratio: number = 0;
  private visible: boolean = false;
  private loading: boolean = false;

  aboutToAppear(): void {
    this.ratio = thumbnailShapes.get(this.path) ?? 0;
  }

  private boxWidth(): number {
    if (!this.fitShape || this.ratio <= 0) { return this.thumbnailWidth; }
    return this.ratio >= 240 / 260 ? 240 : Math.max(120, Math.round(260 * this.ratio));
  }

  private boxHeight(): number {
    if (!this.fitShape || this.ratio <= 0) { return this.thumbnailHeight; }
    return this.ratio >= 240 / 260 ? Math.max(90, Math.round(240 / this.ratio)) : 260;
  }

  aboutToDisappear(): void {
    this.thumbnailVisibility(false);
  }

  private thumbnailVisibility(visible: boolean): void {
    this.visible = visible;
    if (visible) {
      if (!this.thumbnail && !this.loading) { void this.load(); }
      return;
    }
    const previous = this.thumbnail;
    this.thumbnail = undefined;
    void previous?.release().catch((): void => {});
  }

  private async load(): Promise<void> {
    if (this.path === '') { return; }
    this.loading = true;
    try {
      const file = await fs.open(this.path, fs.OpenMode.READ_ONLY);
      try {
        const thumbnail = this.video ? await this.videoCover(file) : await this.photo(file);
        const size = (await thumbnail.getImageInfo()).size;
        if (size.width > 0 && size.height > 0) {
          thumbnailShapes.set(this.path, size.width / size.height);
          this.ratio = size.width / size.height;
        }
        if (this.visible) { this.thumbnail = thumbnail; }
        else { await thumbnail.release(); }
      } finally { await fs.close(file); }
    } catch (_) {}
    finally { this.loading = false; }
  }

  private async videoCover(file: fs.File): Promise<image.PixelMap> {
    const generator = await media.createAVImageGenerator();
    try {
      generator.fdSrc = { fd: file.fd, offset: 0, length: (await fs.stat(file.fd)).size };
      return await generator.fetchScaledFrameByTime(0, media.AVImageQueryOptions.AV_IMAGE_QUERY_NEXT_SYNC,
        { width: 480, height: 320 });
    } finally { await generator.release().catch((): void => {}); }
  }

  private async photo(file: fs.File): Promise<image.PixelMap> {
    const source = image.createImageSource(file.fd);
    try {
      const info = await source.getImageInfo();
      const scale = Math.min(1, 520 / Math.max(1, info.size.width, info.size.height));
      return await source.createPixelMap({ desiredSize: {
        width: Math.max(1, Math.round(info.size.width * scale)),
        height: Math.max(1, Math.round(info.size.height * scale))
      } });
    } finally { await source.release().catch((): void => {}); }
  }

  build() {
    Stack() {
      if (this.thumbnail) {
        Image(this.thumbnail).width('100%').height('100%')
          .objectFit(this.fitShape || this.thumbnailWidth < 100 ? ImageFit.Cover : ImageFit.Contain)
          // Images start a system drag on long press, which would swallow the bubble's menu.
          .draggable(false)
      } else if (!this.video) {
        Image($r('app.media.arcus_chat_photo')).width(24).height(24).fillColor($r('app.color.muted')).draggable(false)
      }
      if (this.video) {
        Text('▶').fontColor(Color.White).fontSize(20).width(36).height(36)
          .textAlign(TextAlign.Center).borderRadius(18).backgroundColor('#A6282131')
      }
    }
    .width(this.boxWidth()).height(this.boxHeight()).clip(true)
    .borderRadius(this.thumbnailWidth < 100 ? 7 : 13)
    .backgroundColor($r('app.color.symbol_well'))
    .onVisibleAreaChange([0.05], (visible: boolean): void => this.thumbnailVisibility(visible))
  }
}

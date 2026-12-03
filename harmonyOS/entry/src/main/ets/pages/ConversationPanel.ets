import { fileIo as fs } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { media } from '@kit.MediaKit';
import { ChatRecord, CHAT_TEXT_LIMIT } from '../common/ConversationStore';
import { runtime } from '../common/Runtime';
import { confirmDeviceDeletion } from '../common/DeviceActions';
import { Peer, Phase, Transfer, utf8 } from '../model/Protocol';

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
  private readonly list: Scroller = new Scroller();
  private scrollTimer: number = -1;

  aboutToAppear(): void { this.recordsChanged(); }
  aboutToDisappear(): void { clearTimeout(this.scrollTimer); }

  private recordsChanged(): void {
    clearTimeout(this.scrollTimer);
    if (this.filters) { return; }
    this.scrollTimer = setTimeout((): void => { this.list.scrollEdge(Edge.Bottom); }, 45);
  }

  private peerChanged(): void {
    this.draft = '';
    this.search = '';
    this.kind = '';
    this.days = 0;
    this.filters = false;
    this.error = '';
    this.renaming = false;
    this.recordsChanged();
  }

  private visibleRecords(): ChatRecord[] {
    const query = this.search.trim().toLowerCase();
    const since = this.days === 0 ? 0 : Date.now() - this.days * 86400000;
    return this.records.filter((entry: ChatRecord): boolean => entry.date >= since &&
      (this.kind === '' || entry.kind === this.kind) && (query === '' || entry.body.toLowerCase().includes(query)));
  }

  private title(key: string): string { return runtime()?.string(key) ?? ''; }

  private typeMenu(): Array<MenuElement> {
    const all: MenuElement = { value: this.title('chat_all'), action: (): void => { this.kind = ''; } };
    return [all, ...KINDS.map((kind: string): MenuElement => ({
      value: this.title('chat_kind_' + kind), action: (): void => { this.kind = kind; }
    }))];
  }

  private async send(): Promise<void> {
    const message = this.draft.trim();
    if (this.sending || !message || !this.online || this.peer.info.arcusChat !== true) { return; }
    if (utf8(message).length > CHAT_TEXT_LIMIT) { this.error = 'chat_too_long'; return; }
    this.sending = true;
    this.error = '';
    const peer = this.peerID;
    const sent = await runtime()?.sendChat(peer, message);
    if (this.peerID === peer) {
      if (sent) { this.draft = ''; } else { this.error = 'chat_send_error'; }
    }
    this.sending = false;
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
            Circle({ width: 6, height: 6 }).fill(this.online ? '#409C78' : '#82909A')
            Text(!this.online ? $r('app.string.device_offline') :
              this.peer.info.deviceType === 'web' ? $r('app.string.device_web') : $r('app.string.device_online'))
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
        ForEach(this.visibleRecords(), (record: ChatRecord) => {
          ListItem() { this.entry(record) }
        }, (record: ChatRecord): string => record.id + (record.outgoing ? 'sent' : 'received'))
      }
      .layoutWeight(1).width('100%').scrollBar(BarState.Auto)
      if (this.transfer && this.transfer.peer === this.peerID) {
        if (this.transfer.phase === Phase.Waiting) {
          Text($r('app.string.transfer_waiting')).fontSize(13).fontColor($r('app.color.muted'))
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
  private composer() {
    Row({ space: 6 }) {
      Button({ type: ButtonType.Circle }) {
        SymbolGlyph($r('sys.symbol.paperclip')).fontSize(18).fontColor([$r('app.color.accent')])
      }
      .width(40).height(40).backgroundColor($r('app.color.symbol_well'))
      .accessibilityText($r('app.string.chat_attach')).enabled(this.online)
      .onClick((): void => { void runtime()?.chooseFile(this.peer, true); })
      Button({ type: ButtonType.Circle }) {
        Image($r('app.media.arcus_chat_photo')).width(19).height(19).fillColor($r('app.color.accent'))
      }
      .width(40).height(40).backgroundColor($r('app.color.symbol_well'))
      .accessibilityText($r('app.string.chat_media')).enabled(this.online)
      .onClick((): void => { void runtime()?.chooseFile(this.peer, true, true); })
      TextInput({ text: this.draft, placeholder: this.online && this.peer.info.arcusChat !== true ?
        $r('app.string.chat_text_unavailable') : $r('app.string.chat_placeholder') })
        .enabled(this.online && this.peer.info.arcusChat === true && !this.sending)
        .maxLength(CHAT_TEXT_LIMIT).height(40).layoutWeight(1)
        .enterKeyType(EnterKeyType.Send)
        .onChange((value: string): void => { this.draft = value; })
        .onSubmit((): void => { void this.send(); })
      // Shared design: the send button uses the orange-to-violet brand gradient on every platform.
      Button($r('app.string.chat_send_short'), { type: ButtonType.Capsule })
      .height(40).padding({ left: 16, right: 16 }).fontSize(15).fontWeight(FontWeight.Medium).fontColor(Color.White)
      .backgroundColor(Color.Transparent)
      .linearGradient({ angle: 135, colors: [['#FF8A3D', 0], ['#8B5CF6', 1]] })
      .opacity(this.online && this.peer.info.arcusChat === true && !this.sending && this.draft.trim() !== '' ? 1 : 0.45)
      .accessibilityText($r('app.string.chat_send'))
      .enabled(this.online && this.peer.info.arcusChat === true && !this.sending && this.draft.trim() !== '')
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
            .textSelectable(TextSelectableMode.SELECTABLE_UNFOCUSABLE)
            .padding({ left: 12, right: 12, top: 8, bottom: 8 })
            .borderRadius({ topLeft: 16, topRight: 16, bottomLeft: record.outgoing ? 16 : 6, bottomRight: record.outgoing ? 6 : 16 })
            .backgroundColor(record.outgoing ? Color.Transparent : $r('app.color.card_background'))
            .linearGradient(record.outgoing ? { angle: 135, colors: [['#FF8A3D', 0], ['#8B5CF6', 1]] } :
              { angle: 135, colors: [['#00000000', 0], ['#00000000', 1]] })
        } else {
          Button({ type: ButtonType.Normal }) {
            if (record.kind === 'image' || record.kind === 'video') {
              ChatThumbnail({ path: runtime()?.chatAttachment(this.peerID, record) ?? '', video: record.kind === 'video' })
                .accessibilityText(record.body)
            } else {
              this.document(record)
            }
          }
          .borderRadius(13).backgroundColor($r('app.color.card_background'))
          .padding(0).constraintSize({ maxWidth: '100%' })
          .onClick((): void => { void runtime()?.openChatAttachment(this.peerID, record); })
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
  private document(record: ChatRecord) {
    Row({ space: 8 }) {
      Stack() {
        Image($r('app.media.arcus_chat_file')).width(21).height(21).fillColor(fileColor(record.kind))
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

@Component
export struct ChatThumbnail {
  @Prop path: string = '';
  @Prop video: boolean = false;
  @Prop thumbnailWidth: number = 190;
  @Prop thumbnailHeight: number = 122;
  @State private thumbnail: image.PixelMap | undefined = undefined;
  private visible: boolean = false;
  private loading: boolean = false;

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
          .objectFit(this.thumbnailWidth < 100 ? ImageFit.Cover : ImageFit.Contain)
      } else if (!this.video) {
        Image($r('app.media.arcus_chat_photo')).width(24).height(24).fillColor($r('app.color.muted'))
      }
      if (this.video) {
        Text('▶').fontColor(Color.White).fontSize(20).width(36).height(36)
          .textAlign(TextAlign.Center).borderRadius(18).backgroundColor('#A6282131')
      }
    }
    .width(this.thumbnailWidth).height(this.thumbnailHeight).clip(true)
    .borderRadius(this.thumbnailWidth < 100 ? 7 : 13)
    .backgroundColor($r('app.color.symbol_well'))
    .onVisibleAreaChange([0.05], (visible: boolean): void => this.thumbnailVisibility(visible))
  }
}

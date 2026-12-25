import { CHAT, LAN_ONLY } from '../common/Edition';
import { deviceInfo } from '@kit.BasicServicesKit';
import { display, KeyboardAvoidMode, router, window } from '@kit.ArkUI';
import { deviceIcon } from '../common/DeviceIcon';
import { CardMaterial, immersiveTitleOptions } from '../common/MaterialCompat';
import { Runtime, runtime, Snapshot } from '../common/Runtime';
import { Offer, Peer, Phase, ReceivedFile, SMOOTH_RATE, Transfer } from '../model/Protocol';
import { AmbientBackground } from './AmbientBackground';
import { ChatThumbnail, ConversationPanel, fileColor } from './ConversationPanel';
import { chatKind } from '../common/ConversationStore';
import { ChatButton } from './ChatButton';
import { util } from '@kit.ArkTS';
import { Release } from '../common/Updates';

const NO_TRANSFER: Transfer = { id: '', peer: '', name: '', total: 0, bytes: 0, started: 0, phase: Phase.Complete };

@Entry
@Component
struct Index {
  @State private view: Snapshot = Runtime.initial();
  @State private updatesOn: boolean = true;
  @State private checkingUpdates: boolean = false;
  @State private horizontalInset: number = 20;
  @State private shortWindow: boolean = false;
  @State private wideWorkspace: boolean = false;
  @State private narrowSplit: boolean = false;
  @State private extraWideFold: boolean = false;
  @State private options: boolean = false;
  @State private languageExpanded: boolean = false;
  @State private downloadFolders: string[] | undefined = undefined;
  @State private folderName: string = '';
  @State private folderBusy: boolean = false;
  @State private folderError: string = '';
  @State private explaining: boolean = false;
  @State private alias: string = '';
  @State private lanAddress: string = '';
  @State private connectingLan: boolean = false;
  @State private lanResult: string = '';
  @State private activePeer: Peer | undefined = undefined;
  @State private visible: boolean = false;
  @State private themeOpacity: number = 1;
  /** Full privacy policy on screen (from the first-launch prompt or Settings). */
  @State private policyText: string = '';
  private readonly card: CardMaterial = new CardMaterial();
  private readonly peerMaterial: CardMaterial = new CardMaterial(true);
  private readonly titleOptions: NavigationTitleOptions = immersiveTitleOptions();
  private service?: Runtime;
  private foldablePhone: boolean = false;
  private updateTimer: number = -1;
  private heldRelease?: Release;
  private appVersion: string = '';

  aboutToAppear(): void {
    // Shrink the page above the keyboard instead of pushing the chat header off screen.
    this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
    try {
      this.foldablePhone = deviceInfo.deviceType === 'phone' && display.isFoldable();
    } catch (_) {}
    this.service = runtime();
    this.appVersion = this.service?.appVersion() ?? '';
    this.service?.observe((snapshot: Snapshot): void => {
      // A conversation opened from elsewhere (for example a notification) replaces the settings screen.
      const opened = snapshot.chatPeer?.info.fingerprint;
      if (opened && opened !== this.view.chatPeer?.info.fingerprint) { this.options = false; }
      // Something shared from another app: on a phone the open conversation would hide the "choose a device" card.
      const sharedNow = snapshot.shared !== undefined && snapshot.shared !== this.view.shared;
      const offered = snapshot.offer !== undefined && !this.view.offer;
      const noticed = snapshot.notice !== '' && snapshot.noticeId !== this.view.noticeId;
      const openedNow = opened !== undefined && opened !== this.view.chatPeer?.info.fingerprint;
      this.view = snapshot;
      if (offered || sharedNow || openedNow) { this.leavePairingPage(); }
      if (this.heldRelease && !snapshot.offer) {
        const release = this.heldRelease;
        this.heldRelease = undefined;
        this.offerUpdate(release);
      }
      // The notice row is at the end of a list, often off screen, and an open conversation does not have it.
      if (noticed) { this.toast(snapshot.notice); }
      if (sharedNow) {
        this.options = false;
        if (snapshot.chatPeer && !this.wideWorkspace) { this.service?.closeChat(); }
      }
    });
    this.updatesOn = this.service?.updatesEnabled() ?? true;
    // Like the other Arcus apps: a quiet check (at most once a day) shortly after start.
    this.updateTimer = setTimeout((): void => { void this.checkUpdates(false); }, 15000);
  }

  private toast(key: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: this.service?.string(key) ?? '', duration: 3000 });
    } catch (_) {}
  }

  /** The web pairing page covers this one, with its question about incoming files and its share card. */
  private leavePairingPage(): void {
    try {
      const pages = this.getUIContext().getRouter();
      if (pages.getState().name === 'RemoteTransfer') { pages.back({ url: 'pages/Index' }); }
    } catch (_) {}
  }

  private async checkUpdates(manual: boolean): Promise<void> {
    if (!this.service || this.checkingUpdates) { return; }
    if (manual) { this.checkingUpdates = true; }
    try {
      const result = await this.service.checkUpdates(manual);
      if (result.release && !manual && this.view.offer) {
        // The system dialog would cover the question about incoming files, which expires after a minute.
        this.heldRelease = result.release;
      } else if (result.release) {
        this.offerUpdate(result.release);
      } else if (result.message) {
        this.toast(result.message);
      }
    } finally {
      this.checkingUpdates = false;
    }
  }

  /**
   * HarmonyOS only lets AppGallery install apps, so this can only open the download page: the text says how the HAP
   * is installed. Later asks again tomorrow; Skip waits for the next version.
   */
  private offerUpdate(release: Release): void {
    const service = this.service;
    if (!service) { return; }
    this.getUIContext().showAlertDialog({
      title: service.string('update_title', release.version),
      message: service.string('update_text', this.appVersion),
      buttonDirection: DialogButtonDirection.VERTICAL,
      buttons: [
        { value: service.string('update_now'), fontColor: $r('app.color.accent'),
          action: (): void => {
            service.openUpdate(release).then((opened: boolean): void => {
              if (!opened) { this.toast('update_open_failed'); }
            });
          } },
        { value: service.string('update_later'), action: (): void => {} },
        { value: service.string('update_skip'), action: (): void => service.skipUpdate(release.version) }
      ]
    });
  }

  aboutToDisappear(): void {
    clearTimeout(this.updateTimer);
    this.service?.observe();
  }

  onPageShow(): void { this.visible = true; }
  onPageHide(): void { this.visible = false; }
  onBackPress(): boolean {
    if (this.view.offer) { return false; }
    // Back closes what is on top, one step at a time, before it leaves Arcus.
    if (this.policyText !== '') {
      this.policyText = '';
    } else if (this.explaining) {
      this.explaining = false;
      this.service?.setClipboard(false);
    } else if (this.activePeer) {
      this.activePeer = undefined;
    } else if (this.view.chatPeer) {
      this.service?.closeChat();
    } else if (this.downloadFolders !== undefined) {
      if (!this.folderBusy) {
        this.folderError = '';
        this.downloadFolders = undefined;
      }
    } else if (this.options) {
      this.languageExpanded = false;
      this.options = false;
    } else {
      return false;
    }
    return true;
  }

  /**
   * Page height as if the keyboard were closed: the page shrinks while typing (KeyboardAvoidMode.RESIZE), and that
   * must not hide the device pane of an unfolded phone or split the screen of a tablet held upright.
   */
  private heightWithoutKeyboard(height: number): number {
    try {
      const ui = this.getUIContext();
      const main = window.findWindow(ui.getWindowName() ?? '');
      const keyboard = ui.px2vp(main.getWindowAvoidArea(window.AvoidAreaType.TYPE_KEYBOARD).bottomRect.height);
      if (keyboard > 0) {
        return Math.max(height, Math.min(height + keyboard, ui.px2vp(main.getWindowProperties().windowRect.height)));
      }
    } catch (_) {}
    return height;
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      AmbientBackground({ animated: this.visible && !this.options && this.view.transfer?.phase !== Phase.Running })
      Navigation() {
        if (!this.view.chatPeer && (this.options || this.downloadFolders !== undefined)) {
          List({ space: this.shortWindow ? 8 : 12 }) {
            if (this.downloadFolders !== undefined) { ListItem() { this.downloadFolderCard() } }
            else { ListItem() { this.settingsCard() } }
            this.noticeRow()
          }
          .width('100%').height('100%').constraintSize({ maxWidth: 720 })
          .padding({ left: this.horizontalInset, right: this.horizontalInset, top: 8, bottom: 16 })
          .scrollBar(BarState.Auto).align(Alignment.Top)
        } else {
          this.workspace()
        }
      }
      .title(this.downloadFolders !== undefined ? $r('app.string.settings_folder') :
        this.options ? $r('app.string.settings_title') : this.view.alias, this.titleOptions)
      .mode(NavigationMode.Stack)
      .titleMode(NavigationTitleMode.Mini)
      .hideTitleBar(this.view.chatPeer !== undefined ||
        (!this.options && this.downloadFolders === undefined && this.workspaceHeaderVisible()))
      .hideBackButton(true)
      .width('100%')
      .height('100%')
      .backgroundColor(Color.Transparent)
      .constraintSize({ maxWidth: this.wideWorkspace ? 1600 : 720 })
      .opacity(this.themeOpacity)
      if (!this.view.privacyAccepted && this.view.privacyPrompt) { this.privacyPrompt() }
      if (this.policyText !== '') { this.policyPage() }

      if (this.view.offer) {
        this.modalBackdrop()
        this.offerDialog(this.view.offer)
      } else if (this.explaining) {
        this.modalBackdrop()
        this.clipboardDialog()
      } else if (this.activePeer) {
        this.modalBackdrop()
        this.deviceDialog(this.activePeer)
      }
    }
    .width('100%')
    .height('100%')
    .onAreaChange((_oldArea: Area, area: Area): void => {
      const width = Number(area.width);
      const height = Number(area.height);
      this.horizontalInset = width >= 600 ? 32 : width >= 420 ? 24 : width < 340 ? 12 : 20;
      this.shortWindow = height < 500;
      // A book fold fits two panes on its almost-square inner screen. Cover screens and tall wide-fold windows stay single-pane.
      const full = this.heightWithoutKeyboard(height);
      const foldSplit = this.foldablePhone && width >= 600 && full >= 520 && width >= full * 0.82;
      this.wideWorkspace = foldSplit || (!this.foldablePhone && width >= 800 &&
        (deviceInfo.deviceType === '2in1' || width > full));
      this.narrowSplit = this.wideWorkspace && width < 800;
      this.extraWideFold = foldSplit && width >= 980 && width >= full * 1.24;
    })
  }

  private workspaceHeaderVisible(): boolean {
    return this.wideWorkspace || this.view.windowPinAvailable;
  }

  @Builder
  private workspace() {
    Column({ space: this.shortWindow ? 8 : 14 }) {
      if (this.workspaceHeaderVisible()) {
        Row({ space: 10 }) {
          // Same order as the other platforms: settings and this device's name on the left; web, pin and theme on the right.
          this.settingsButton()
          Text(this.view.alias !== '' ? this.view.alias : $r('app.string.app_name')).fontSize(24).fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink')).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (!LAN_ONLY) {
            this.webButton()
          }
          if (this.view.windowPinAvailable) {
            this.pinButton()
          }
          this.themeButton()
        }
        .width('100%').padding({
          left: this.wideWorkspace ? 4 : this.horizontalInset + 4,
          right: this.wideWorkspace ? 4 : this.horizontalInset + 4
        })
      }
      Row({ space: this.narrowSplit ? 10 : this.wideWorkspace ? 14 : 0 }) {
        if (this.wideWorkspace) { this.devicePane() }
        Column() {
          if (this.view.chatPeer) {
            ConversationPanel({
              peer: this.currentChatPeer(this.view.chatPeer), online: this.isChatPeerOnline(this.view.chatPeer),
              peerID: this.view.chatPeer.info.fingerprint, records: this.view.chatRecords, transfer: this.view.transfer,
              notice: this.view.notice, embedded: this.wideWorkspace, compactHeight: this.shortWindow
            })
          } else if (this.wideWorkspace) {
            this.receivedPane()
          } else {
            this.compactHome()
          }
        }
        .height('100%').layoutWeight(1)
        .borderRadius(this.wideWorkspace ? 20 : 0)
        .border({ width: this.wideWorkspace ? 0.6 : 0, color: $r('app.color.surface_edge') })
        .backgroundColor(this.wideWorkspace ? $r('app.color.card_background') : Color.Transparent)
        .clip(this.wideWorkspace)
      }
      .width('100%').layoutWeight(1)
    }
    .width('100%').height('100%')
    .padding({ left: this.narrowSplit ? 14 : this.wideWorkspace ? 24 : 0,
      right: this.narrowSplit ? 14 : this.wideWorkspace ? 24 : 0,
      top: this.workspaceHeaderVisible() ? (this.shortWindow ? 8 : 15) : 0,
      bottom: this.wideWorkspace ? (this.shortWindow ? 10 : 22) : 0 })
  }

  @Builder
  private devicePane() {
    Column({ space: 8 }) {
      this.discoveryStatus()
      List({ space: 8 }) {
        if (this.view.shared) { ListItem() { this.sharedCard() } }
        this.deviceRows()
        if (this.view.chatPeer && this.view.transfer && this.view.transfer.incomingChat !== true &&
          this.view.transfer.peer !== this.view.chatPeer.info.fingerprint) {
          ListItem() { this.progressCard() }
        }
      }
      .layoutWeight(1).width('100%').scrollBar(BarState.Auto)
      this.clipboardCard()
    }
    .width(this.extraWideFold ? '33%' : this.narrowSplit ? '42%' : '38%').height('100%')
    .padding(this.shortWindow || this.narrowSplit ? 8 : 13)
    .borderRadius(20).border({ width: 0.6, color: $r('app.color.surface_edge') })
    .backgroundColor($r('app.color.card_background')).clip(true)
  }

  @Builder
  private receivedPane() {
    Column({ space: 6 }) {
      this.receivedHeader()
      List({ space: 8 }) {
        this.transferRows(true)
      }
      .layoutWeight(1).width('100%').scrollBar(BarState.Auto)
    }
    .width('100%').height('100%').padding(this.shortWindow ? 8 : 13)
  }

  @Builder
  private compactHome() {
    List({ space: this.shortWindow ? 8 : 12 }) {
      if (!this.workspaceHeaderVisible()) { ListItem() { this.actionsBar() } }
      if (this.view.shared) { ListItem() { this.sharedCard() } }
      ListItem() { this.discoveryStatus() }
      this.deviceRows()
      ListItem() { this.clipboardCard() }
      this.transferRows(false)
    }
    .width('100%').height('100%')
    .padding({ left: this.horizontalInset, right: this.horizontalInset, top: this.shortWindow ? 4 : 12, bottom: 20 })
    .scrollBar(BarState.Auto)
  }

  @Builder
  private deviceRows() {
    ForEach(this.view.peers, (peer: Peer) => {
      ListItem() { this.deviceCard(peer) }
        .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: 8 }))
          .animation({ duration: 200, expectedFrameRateRange: SMOOTH_RATE }))
    }, (peer: Peer): string => `${peer.info.fingerprint}:${peer.online}:${peer.info.alias}:` +
      `${peer.away === true}:${peer.info.deviceType}:${peer.info.arcusFormFactor ?? ''}`)
    ForEach(this.view.chatContacts, (peer: Peer) => {
      ListItem() { this.deviceCard(peer) }
    }, (peer: Peer): string => peer.info.fingerprint)
  }

  private showPolicy(): void {
    try {
      const file = (this.service?.string('privacy_file') ?? 'privacy/en.txt').replace('.txt', CHAT ? '.txt' : '-files.txt');
      const bytes = this.getUIContext().getHostContext()?.resourceManager.getRawFileContentSync(file);
      this.policyText = bytes ? util.TextDecoder.create('utf-8').decodeToString(bytes) : '';
    } catch (_) { this.policyText = ''; }
  }

  /** First launch: what Arcus does with data, with the full policy one tap away. Nothing runs before "Agree". */
  @Builder
  private privacyPrompt() {
    Column() {
      Column({ space: 14 }) {
        Text($r('app.string.privacy_title')).fontSize(20).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
        Scroll() {
          Text(CHAT ? $r('app.string.privacy_summary') : $r('app.string.privacy_summary_files')).fontSize(15).lineHeight(23).fontColor($r('app.color.ink'))
        }
        .constraintSize({ maxHeight: 360 }).scrollBar(BarState.Auto).align(Alignment.Top)
        Button($r('app.string.privacy_read')).buttonStyle(ButtonStyleMode.TEXTUAL)
          .fontSize(15).fontColor($r('app.color.accent')).padding(0)
          .onClick((): void => this.showPolicy())
        Row({ space: 10 }) {
          Button($r('app.string.privacy_decline')).buttonStyle(ButtonStyleMode.NORMAL).layoutWeight(1)
            .fontColor($r('app.color.ink')).backgroundColor($r('app.color.symbol_well'))
            .onClick((): void => this.service?.declinePrivacy())
          Button($r('app.string.privacy_agree'), { type: ButtonType.Capsule }).layoutWeight(1)
            .fontColor(Color.White).backgroundColor(Color.Transparent)
            .linearGradient({ angle: 135, colors: [['#FF8A3D', 0], ['#8B5CF6', 1]] })
            .onClick((): void => this.service?.acceptPrivacy())
        }
        .width('100%')
      }
      .alignItems(HorizontalAlign.Start).padding(22).width('100%').constraintSize({ maxWidth: 520 })
      .borderRadius(22).backgroundColor($r('app.color.card_background'))
    }
    .width('100%').height('100%').padding(18).justifyContent(FlexAlign.Center)
    .backgroundColor('#99000000')
  }

  @Builder
  private policyPage() {
    Column() {
      Column({ space: 10 }) {
        Row() {
          Text($r('app.string.privacy_title')).fontSize(19).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
            .layoutWeight(1)
          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r('sys.symbol.xmark')).fontSize(18).fontColor([$r('app.color.accent')])
          }
          .width(40).height(40).backgroundColor($r('app.color.symbol_well'))
          .accessibilityText($r('app.string.settings_back'))
          .onClick((): void => { this.policyText = ''; })
        }
        .width('100%')
        Scroll() {
          Text(this.policyText).fontSize(14).lineHeight(22).fontColor($r('app.color.ink')).width('100%')
        }
        .layoutWeight(1).scrollBar(BarState.Auto).align(Alignment.Top)
      }
      .width('100%').height('100%').constraintSize({ maxWidth: 760 })
      .padding({ left: 20, right: 20, top: 46, bottom: 20 })
    }
    .width('100%').height('100%').alignItems(HorizontalAlign.Center)
    .backgroundColor($r('app.color.window_background'))
  }

  @Builder
  private noticeRow() {
    if (this.view.notice !== '') {
      ListItem() {
        Text(this.service?.string(this.view.notice) ?? '')
          .fontSize(14).fontColor($r('app.color.muted')).padding({ bottom: 12 })
      }
    }
  }

  @Builder
  private transferRows(wide: boolean) {
    if (this.view.transfer && this.view.transfer.incomingChat !== true) {
      ListItem() { this.progressCard() }
    }
    if (wide && this.view.recent.length === 0 && this.view.lastSaved === '') {
      ListItem() {
        Text($r('app.string.transfer_received_empty')).fontSize(14)
          .fontColor($r('app.color.muted')).width('100%').textAlign(TextAlign.Center).padding(20)
      }
    }
    if (this.view.recent.length > 0) {
      if (wide) {
        ForEach(this.view.recent, (file: ReceivedFile) => {
          ListItem() { ReceivedFileRow({ file: file }) }
            .backgroundColor($r('app.color.symbol_well')).borderRadius(13)
        }, (file: ReceivedFile): string => file.id)
      } else {
        ListItemGroup({ header: this.receivedHeader() }) {
          ForEach(this.view.recent, (file: ReceivedFile) => {
            ListItem() { ReceivedFileRow({ file: file }) }
          }, (file: ReceivedFile): string => file.id)
        }
        .divider({ strokeWidth: 0.5, color: $r('app.color.surface_edge'), startMargin: 12, endMargin: 12 })
        .borderRadius(14).backgroundColor($r('app.color.card_background'))
      }
    }
    if (this.view.lastSaved !== '') {
      ListItem() {
        Text(this.service?.string('transfer_saved_name', this.view.lastSaved) ?? '')
          .fontSize(14).fontColor($r('app.color.muted')).padding({ left: 4, right: 4 })
      }
    }
    this.noticeRow()
  }

  private isChatPeerOnline(peer: Peer): boolean {
    return this.view.peers.some((item: Peer): boolean => item.info.fingerprint === peer.info.fingerprint && item.online);
  }

  private currentChatPeer(peer: Peer): Peer {
    return this.view.peers.find((item: Peer): boolean => item.info.fingerprint === peer.info.fingerprint) ?? peer;
  }

  @Builder
  private actionsBar() {
    Row({ space: 10 }) {
      this.settingsButton()
      Blank()
      if (!LAN_ONLY) {
        this.webButton()
      }
      this.themeButton()
    }
    .width('100%')
  }

  /** Globe pill that opens web pairing: "远程" in Chinese, "Web" otherwise (same as the other platforms). */
  @Builder
  private webButton() {
    Button({ type: ButtonType.Capsule }) {
      Row({ space: 6 }) {
        Image($r('app.media.arcus_action_web')).width(20).height(20).accessibilityLevel('no')
        Text($r('app.string.web_button')).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink')).maxLines(1)
      }
    }
    .height(44).padding({ left: 14, right: 16 }).backgroundColor($r('app.color.card_background'))
    .accessibilityText($r('app.string.web_pair_title'))
    .onClick((): void => {
      if (this.view.chatPeer) { this.service?.closeChat(); }
      // Single: a double tap must not stack two pages.
      this.getUIContext().getRouter().pushUrl({ url: 'pages/RemoteTransfer' }, router.RouterMode.Single).catch((): void => {});
    })
  }

  @Builder
  private settingsButton() {
    Button({ type: ButtonType.Circle }) {
      Image($r('app.media.arcus_action_settings')).width(23).height(23).accessibilityLevel('no')
    }
    .width(44).height(44).backgroundColor($r('app.color.card_background'))
    .accessibilityText($r('app.string.settings_title'))
    .onClick((): void => {
      this.alias = this.view.alias;
      this.options = true;
      if (this.view.chatPeer) { this.service?.closeChat(); }
    })
  }

  @Builder
  private themeButton() {
    Button({ type: ButtonType.Circle }) {
      Image(this.view.darkMode ? $r('app.media.arcus_action_light') : $r('app.media.arcus_action_dark'))
        .width(23).height(23).accessibilityLevel('no')
    }
    .width(44).height(44).backgroundColor($r('app.color.card_background'))
    .accessibilityText(this.view.darkMode ? $r('app.string.settings_theme_light') :
      $r('app.string.settings_theme_dark'))
    .onClick((): void => this.toggleTheme())
  }

  @Builder
  private pinButton() {
    Button({ type: ButtonType.Circle }) {
      SymbolGlyph(this.view.windowPinned ? $r('sys.symbol.pin_fill') : $r('sys.symbol.pin'))
        .fontSize(21).fontColor([this.view.windowPinned ? $r('app.color.warm_ink') : $r('app.color.accent')])
        .accessibilityLevel('no')
    }
    .width(44).height(44)
    .backgroundColor(this.view.windowPinned ? $r('app.color.symbol_well') : $r('app.color.card_background'))
    .accessibilityText(this.view.windowPinned ? $r('app.string.window_unpin') : $r('app.string.window_pin'))
    .accessibilitySelected(this.view.windowPinned)
    .onClick((): void => { void this.service?.toggleWindowPin(); })
  }

  private toggleTheme(): void {
    if (this.themeOpacity !== 1 || !this.service) { return; }
    const uiContext = this.getUIContext();
    const dark = !this.view.darkMode;
    uiContext.animateTo({
      duration: 110,
      curve: Curve.EaseOut,
      expectedFrameRateRange: SMOOTH_RATE,
      onFinish: (): void => {
        this.service?.setDarkMode(dark);
        uiContext.animateTo({ duration: 220, curve: Curve.EaseInOut, expectedFrameRateRange: SMOOTH_RATE },
          (): void => { this.themeOpacity = 1; });
      }
    }, (): void => { this.themeOpacity = 0.8; });
  }

  @Builder
  private discoveryStatus() {
    Column({ space: 5 }) {
      Text($r('app.string.device_discovery_title'))
        .fontSize(this.wideWorkspace ? 21 : 16)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink'))
    if (this.view.peers.length === 0 && this.view.chatContacts.length === 0) {
        Text($r('app.string.device_list_empty'))
          .fontSize(14)
          .fontColor($r('app.color.muted'))
        Text($r('app.string.transfer_keep_open'))
          .fontSize(13)
          .fontColor($r('app.color.muted'))
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding({ left: 4, right: 4, top: this.wideWorkspace ? 8 : 6, bottom: 2 })
  }

  @Builder
  private itemSymbol(symbol: Resource, color: ResourceColor) {
    Stack() {
      SymbolGlyph(symbol).fontSize(20).fontColor([color])
    }
    .width(38)
    .height(38)
    .borderRadius(13)
    .backgroundColor($r('app.color.symbol_well'))
    .accessibilityLevel('no-hide-descendants')
    .hitTestBehavior(HitTestMode.None)
  }


  @Builder
  private deviceCard(peer: Peer) {
    Column() {
      Row({ space: this.narrowSplit ? 7 : 10 }) {
        Stack() {
          Image(deviceIcon(peer.info)).width(this.narrowSplit ? 20 : 25).aspectRatio(1)
            .fillColor($r('app.color.accent'))
        }
        .width(this.narrowSplit ? 30 : 38).aspectRatio(1)
        .borderRadius(this.narrowSplit ? 9 : 13).backgroundColor($r('app.color.symbol_well'))
        .accessibilityLevel('no-hide-descendants')
        .onClick((): void => this.openPeer(peer))
        Column({ space: 5 }) {
          Text(peer.info.alias).fontSize(this.narrowSplit ? 15 : 17).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink')).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          Row({ space: 5 }) {
            Circle({ width: 6, height: 6 }).fill(peer.online && peer.away !== true ? '#409C78' : '#82909A')
            Text(!peer.online ? $r('app.string.device_offline') : peer.info.deviceType !== 'web' ? $r('app.string.device_online') :
              peer.away === true ? $r('app.string.device_web_offline') : $r('app.string.device_web'))
              .fontSize(13).fontColor($r('app.color.muted'))
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        .onClick((): void => this.openPeer(peer))

        Button({ type: ButtonType.Circle }) {
          Image($r('app.media.arcus_action_send')).width(this.narrowSplit ? 18 : 22).aspectRatio(1)
            .accessibilityLevel('no')
        }
          .width(this.narrowSplit ? 36 : 44).aspectRatio(1)
          .backgroundColor($r('app.color.card_background'))
          .accessibilityText($r('app.string.transfer_send'))
          .enabled(peer.online)
          .onClick((): void => this.selectPeer(peer))

        if (CHAT) {
          ChatButton({
            diameter: this.narrowSplit ? 36 : 44, iconSize: this.narrowSplit ? 17 : 20,
            buttonFill: $r('app.color.card_background'),
            unread: this.view.unreadChats.includes(peer.info.fingerprint),
            open: (): void => {
              this.activePeer = undefined;
              if (this.view.chatPeer?.info.fingerprint !== peer.info.fingerprint) { this.service?.openChat(peer); }
            }
          })
        }
      }
      .width('100%')
    }
    .width('100%')
    .padding(this.narrowSplit ? 8 : this.wideWorkspace ? 10 : 14)
    .attributeModifier(this.peerMaterial)
    .border({ width: 0.8, color: this.view.chatPeer?.info.fingerprint === peer.info.fingerprint ?
      $r('app.color.warm_ink') : $r('app.color.surface_edge') })
  }

  /** Tapping the device itself opens its conversation (without chat, its actions); sharing still picks a target. */
  private openPeer(peer: Peer): void {
    if (this.view.shared || !CHAT) { this.selectPeer(peer); return; }
    this.activePeer = undefined;
    if (this.view.chatPeer?.info.fingerprint !== peer.info.fingerprint) { this.service?.openChat(peer); }
  }

  private selectPeer(peer: Peer): void {
    if (!peer.online) { return; }
    if (this.view.shared) { this.service?.chooseShared(peer); }
    else { this.activePeer = peer; }
  }

  @Builder
  private clipboardCard() {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        this.itemSymbol($r('sys.symbol.text_clipboard'), $r('app.color.accent'))
        Text($r('app.string.clipboard_sync')).fontSize(16).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink')).layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.view.clipboard })
          .selectedColor($r('app.color.accent'))
          .onChange((value: boolean): void => {
            if (value && !this.view.explained) { this.explaining = true; }
            else { this.service?.setClipboard(value); }
          })
      }
      .width('100%')
      if (this.view.clipboard) {
        Row({ space: 12 }) {
          Text(CHAT ? $r('app.string.clipboard_send_button') : $r('app.string.clipboard_send_target')).fontSize(14)
            .fontColor($r('app.color.muted')).layoutWeight(1)
          PasteButton()
            .onClick((_event: ClickEvent, result: PasteButtonOnClickResult): void => {
              if (result === PasteButtonOnClickResult.SUCCESS) { this.service?.paste(); }
            })
        }
        .width('100%')
        if (this.view.preview !== '') {
          Text(this.view.preview)
            .fontSize(14)
            .fontColor(this.view.flash ? $r('app.color.accent') : $r('app.color.ink'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .animation({ duration: 280, expectedFrameRateRange: SMOOTH_RATE })
        }
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding(16)
    .attributeModifier(this.card)
  }

  /**
   * Read from the state inside the card: a builder's parameter keeps the value it was first drawn with, and the card
   * then stayed at 0 % (or "waiting") until the end.
   */
  private shownTransfer(): Transfer { return this.view.transfer ?? NO_TRANSFER; }

  @Builder
  private progressCard() {
    Column({ space: 7 }) {
      Row() {
        Text(this.shownTransfer().name).fontSize(16).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink')).layoutWeight(1).maxLines(2)
        // An upload to a web device (empty id) cannot be cancelled and reports no progress.
        if (this.shownTransfer().id !== '' &&
          (this.shownTransfer().phase === Phase.Running || this.shownTransfer().phase === Phase.Waiting)) {
          Button($r('app.string.transfer_cancel'))
            .buttonStyle(ButtonStyleMode.TEXTUAL)
            .onClick((): void => this.service?.cancel(this.shownTransfer().id))
        }
      }
      .width('100%')
      if (this.shownTransfer().phase === Phase.Running && this.shownTransfer().id === '') {
        LoadingProgress().width(27).height(27).color($r('app.color.accent'))
      } else if (this.shownTransfer().phase === Phase.Running) {
        Progress({
          value: this.shownTransfer().bytes, total: Math.max(1, this.shownTransfer().total), type: ProgressType.Linear
        })
          .color($r('app.color.accent'))
          .style({ enableSmoothEffect: false })
          .width('100%')
      }
      if (this.progressText(this.shownTransfer()) !== '') {
        Text(this.progressText(this.shownTransfer())).fontSize(13).fontColor($r('app.color.muted'))
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding(16)
    .attributeModifier(this.card)
  }

  private progressText(transfer: Transfer): string {
    const service = this.service;
    if (!service) { return ''; }
    switch (transfer.phase) {
      case Phase.Waiting: return service.string('transfer_waiting');
      case Phase.Running: return transfer.id === '' ? '' : service.string('transfer_speed',
        service.size(transfer.bytes * 1000 / Math.max(200, Date.now() - transfer.started)));
      case Phase.Complete: return service.string('transfer_complete');
      case Phase.Rejected: return service.string('transfer_rejected');
      case Phase.Busy: return service.string('transfer_busy');
      case Phase.Cancelled: return service.string('transfer_cancelled');
      case Phase.Failed: return service.string('transfer_failed');
      case Phase.Nothing: return service.string('transfer_nothing');
      case Phase.Partial: return service.string('transfer_partial');
      case Phase.TooMany: return service.string('transfer_too_many');
      default: return '';
    }
  }

  @Builder
  private receivedHeader() {
    Text($r('app.string.transfer_recent'))
      .fontSize(this.wideWorkspace ? 21 : 16).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
      .width('100%').padding({ left: this.wideWorkspace ? 4 : 12, right: this.wideWorkspace ? 4 : 12,
        top: this.wideWorkspace ? 8 : 12, bottom: 5 })
  }

  @Builder
  private sharedCard() {
    Row({ space: 8 }) {
      Text($r('app.string.transfer_share_title')).fontSize(16)
        .fontColor($r('app.color.ink')).layoutWeight(1)
      Button($r('app.string.transfer_cancel')).buttonStyle(ButtonStyleMode.TEXTUAL)
        .onClick((): void => this.service?.share())
    }
    .width('100%')
    .padding(12)
  }

  @Builder
  private settingsCard() {
    Column({ space: 12 }) {
      Button($r('app.string.settings_back'))
        .buttonStyle(ButtonStyleMode.TEXTUAL)
        .fontColor($r('app.color.accent'))
        .onClick((): void => { this.languageExpanded = false; this.options = false; })
      if (this.service?.emulator) {
        Text($r('app.string.lan_ip')).fontSize(14).fontColor($r('app.color.muted'))
        Row({ space: 8 }) {
          TextInput({ text: this.lanAddress, placeholder: '192.168.1.10' }).layoutWeight(1)
            .maxLength(15).onChange((v: string): void => { this.lanAddress = v; this.lanResult = ''; })
          Button($r('app.string.lan_connect')).enabled(!this.connectingLan && this.lanAddress.trim() !== '')
            .onClick(async (): Promise<void> => {
              this.connectingLan = true;
              const connected = await this.service?.connectLanDevice(this.lanAddress);
              this.lanResult = connected ? 'lan_connected' : 'lan_failed';
              this.connectingLan = false;
            })
        }.width('100%')
        if (this.lanResult !== '') { Text(this.service?.string(this.lanResult)).fontSize(13) }
      }
      Text($r('app.string.settings_device_name')).fontSize(14).fontColor($r('app.color.muted'))
      Row({ space: 8 }) {
        TextInput({ text: this.alias, placeholder: $r('app.string.settings_device_name') })
          .maxLength(64).layoutWeight(1)
          .onChange((value: string): void => { this.alias = value; })
        Button($r('app.string.settings_save'))
          .buttonStyle(ButtonStyleMode.TEXTUAL)
          .fontColor($r('app.color.accent'))
          .onClick((): void => {
            if (this.service?.setAlias(this.alias)) { this.toast('file_saved'); }
            else { this.alias = this.view.alias; }
          })
      }.width('100%')
      Divider().color($r('app.color.surface_edge'))
      Row({ space: 12 }) {
        Text($r('app.string.settings_auto_save')).fontSize(14).fontColor($r('app.color.muted'))
          .layoutWeight(1)
          .onClick((): void => { void this.service?.setAutoSave(!this.view.autoSave); })
        if (this.view.choosingAutoSave) {
          LoadingProgress().width(27).height(27).color($r('app.color.accent'))
            .accessibilityText($r('app.string.settings_auto_save_preparing'))
        } else {
          Toggle({ type: ToggleType.Switch, isOn: this.view.autoSave })
            .selectedColor($r('app.color.accent'))
            .accessibilityText($r('app.string.settings_auto_save'))
            .onChange((enabled: boolean): void => { void this.service?.setAutoSave(enabled); })
        }
      }
      .width('100%')
      if (this.view.desktopTray) {
        Row({ space: 12 }) {
          Text($r('app.string.desktop_keep_receiving'))
            .fontSize(14).fontColor($r('app.color.muted')).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.view.keepReceivingOnClose })
            .selectedColor($r('app.color.accent'))
            .accessibilityText($r('app.string.desktop_keep_receiving'))
            .onChange((enabled: boolean): void => this.service?.setKeepReceivingOnClose(enabled))
        }
        .width('100%')
      }
      Button({ type: ButtonType.Normal }) {
        Row({ space: 8 }) {
          Text($r('app.string.settings_folder')).fontSize(15).fontColor($r('app.color.ink'))
            .layoutWeight(1).maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.view.folderLabel || $r('app.string.settings_folder_default'))
            .fontSize(14).fontColor($r('app.color.accent')).maxLines(1)
            .textAlign(TextAlign.End).textOverflow({ overflow: TextOverflow.Ellipsis })
            .constraintSize({ maxWidth: '45%' })
          SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(14).fontColor([$r('app.color.accent')])
        }.width('100%').padding({ left: 12, right: 12 })
      }
      .width('100%').constraintSize({ minHeight: 44 }).borderRadius(14)
      .backgroundColor($r('app.color.symbol_well'))
      .enabled(!this.view.choosingAutoSave && !this.folderBusy)
      .onClick((): void => { void this.openSaveFolder(); })
      if (this.folderError !== '') {
        Text(this.service?.string(this.folderError) ?? '').fontSize(13).fontColor($r('app.color.muted'))
      }
      Button({ type: ButtonType.Normal }) {
        Row({ space: 8 }) {
          Text($r('app.string.timed_receive_label')).fontSize(15).fontColor($r('app.color.ink')).layoutWeight(1)
          if (this.view.receiveUntil > 0) {
            ReceptionCountdown({ deadline: this.view.receiveUntil, visible: this.visible })
          } else {
            Text(this.view.receiveUntil === -1 ? $r('app.string.receive_always') : $r('app.string.receive_choose'))
              .fontSize(14).fontColor($r('app.color.accent'))
          }
        }.width('100%').padding({ left: 12, right: 12 })
      }
      .width('100%').constraintSize({ minHeight: 44 }).borderRadius(14)
      .backgroundColor($r('app.color.symbol_well')).enabled(this.view.autoSave)
      .bindMenu([
        { value: this.service?.string('receive_15') ?? '', action: (): void => this.service?.startTimedReceive(15) },
        { value: this.service?.string('receive_30') ?? '', action: (): void => this.service?.startTimedReceive(30) },
        { value: this.service?.string('receive_60') ?? '', action: (): void => this.service?.startTimedReceive(60) },
        { value: this.service?.string('receive_180') ?? '', action: (): void => this.service?.startTimedReceive(180) },
        { value: this.service?.string('receive_480') ?? '', action: (): void => this.service?.startTimedReceive(480) },
        { value: this.service?.string('receive_always') ?? '', action: (): void => this.service?.startTimedReceive(0) }
      ], { placement: Placement.BottomRight })
      if (this.view.receiveUntil !== 0) {
        Button($r('app.string.stop_timed_receive')).buttonStyle(ButtonStyleMode.TEXTUAL)
          .onClick((): void => this.service?.endTimedReceive())
      }
      Text(CHAT ? $r('app.string.timed_receive_help') : $r('app.string.timed_receive_help_files')).fontSize(13).fontColor($r('app.color.muted'))
        .padding({ left: 12, right: 12 })
      if (!LAN_ONLY && !this.view.desktopTray && canIUse('SystemCapability.Push.PushService')) {
        Button($r('app.string.push_pairing'))
          .buttonStyle(ButtonStyleMode.TEXTUAL).fontColor($r('app.color.accent'))
          .onClick((): void => { void this.service?.copyPushPairing(); })
      }
      Divider().color($r('app.color.surface_edge'))
      Text($r('app.string.settings_language')).fontSize(14).fontColor($r('app.color.muted'))
      Button({ type: ButtonType.Normal }) {
        Row({ space: 10 }) {
          Text(this.languageLabel(this.view.language)).fontSize(16).fontColor($r('app.color.ink')).layoutWeight(1)
          SymbolGlyph(this.languageExpanded ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
            .fontSize(16).fontColor([$r('app.color.accent')]).accessibilityLevel('no')
        }
        .width('100%').padding({ left: 14, right: 14, top: 8, bottom: 8 })
      }
      .width('100%').constraintSize({ minHeight: 44 })
      .borderRadius(14).backgroundColor($r('app.color.symbol_well'))
      .onClick((): void => { this.languageExpanded = !this.languageExpanded; })
      if (this.languageExpanded) {
        Column({ space: 2 }) {
          this.languageChoice('default')
          this.languageChoice('en')
          this.languageChoice('es')
          this.languageChoice('zh-Hans')
        }
        .width('100%')
      }
      Button($r('app.string.privacy_title')).buttonStyle(ButtonStyleMode.TEXTUAL)
        .fontSize(14).fontColor($r('app.color.accent')).padding(0)
        .onClick((): void => this.showPolicy())
      if (!LAN_ONLY) {
        Row({ space: 12 }) {
          Text($r('app.string.settings_updates')).fontSize(14).fontColor($r('app.color.muted')).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.updatesOn })
            .selectedColor($r('app.color.accent'))
            .accessibilityText($r('app.string.settings_updates'))
            .onChange((enabled: boolean): void => {
              this.updatesOn = enabled;
              this.service?.setUpdatesEnabled(enabled);
            })
        }
        .width('100%').margin({ top: 6 })
      }
      Row({ space: 12 }) {
        Text('Arcus ' + this.appVersion).fontSize(13).fontColor($r('app.color.muted')).layoutWeight(1)
        Button(this.checkingUpdates ? $r('app.string.settings_checking') : $r('app.string.settings_check_update'))
          .buttonStyle(ButtonStyleMode.TEXTUAL).enabled(!this.checkingUpdates)
          .fontSize(14).fontColor($r('app.color.accent')).padding(0)
          .onClick((): void => { void this.checkUpdates(true); })
      }
      .width('100%').margin({ top: 6 })
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding(16)
    .attributeModifier(this.card)
  }

  private async openSaveFolder(): Promise<void> {
    if (!this.service || this.folderBusy) { return; }
    this.folderError = '';
    if (this.view.nativeFolderPicker) {
      await this.service.chooseSaveFolder();
      return;
    }
    this.folderBusy = true;
    try {
      const folders = await this.service.listDownloadFolders();
      if (this.options) {
        this.folderName = '';
        this.downloadFolders = folders;
      }
    } catch (_) {
      this.folderError = 'settings_folder_error';
    } finally {
      this.folderBusy = false;
    }
  }

  private async useDownloadFolder(name: string, create: boolean): Promise<void> {
    if (!this.service || this.folderBusy) { return; }
    if (create && !this.service.isSaveFolderName(name)) {
      this.folderError = 'settings_folder_invalid';
      return;
    }
    this.folderBusy = true;
    this.folderError = '';
    try {
      await this.service.selectDownloadFolder(name, create);
      this.downloadFolders = undefined;
    } catch (_) {
      this.folderError = create ? 'settings_folder_create_error' : 'settings_folder_error';
    } finally {
      this.folderBusy = false;
    }
  }

  @Builder
  private downloadFolderCard() {
    Column({ space: 12 }) {
      Button($r('app.string.settings_back'))
        .buttonStyle(ButtonStyleMode.TEXTUAL)
        .fontColor($r('app.color.accent'))
        .enabled(!this.folderBusy)
        .onClick((): void => {
          this.folderError = '';
          this.downloadFolders = undefined;
        })
      Text($r('app.string.settings_folder_managed'))
        .fontSize(14).fontColor($r('app.color.muted'))
      this.downloadFolderChoice('')
      ForEach(this.downloadFolders ?? [], (folder: string) => {
        this.downloadFolderChoice(folder)
      }, (folder: string): string => folder)
      Divider().color($r('app.color.surface_edge'))
      Row({ space: 8 }) {
        TextInput({ text: this.folderName, placeholder: $r('app.string.settings_folder_name') })
          .maxLength(64).layoutWeight(1)
          .onChange((value: string): void => { this.folderName = value; })
        Button($r('app.string.settings_folder_create'))
          .buttonStyle(ButtonStyleMode.TEXTUAL)
          .fontColor($r('app.color.accent'))
          .enabled(!this.folderBusy && this.folderName.trim() !== '')
          .onClick((): void => { void this.useDownloadFolder(this.folderName.trim(), true); })
      }.width('100%')
      if (this.folderError !== '') {
        Text(this.service?.string(this.folderError) ?? '').fontSize(13).fontColor($r('app.color.muted'))
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%').padding(16)
    .attributeModifier(this.card)
  }

  @Builder
  private downloadFolderChoice(folder: string) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 8 }) {
        Text(folder || $r('app.string.settings_folder_default'))
          .fontSize(15).fontColor($r('app.color.ink')).layoutWeight(1)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.view.folderLabel === folder) {
          SymbolGlyph($r('sys.symbol.checkmark'))
            .fontSize(16).fontColor([$r('app.color.accent')]).accessibilityLevel('no')
        }
      }.width('100%').padding({ left: 12, right: 12 })
    }
    .width('100%').constraintSize({ minHeight: 44 }).borderRadius(14)
    .backgroundColor($r('app.color.symbol_well'))
    .accessibilitySelected(this.view.folderLabel === folder)
    .enabled(!this.folderBusy)
    .onClick((): void => { void this.useDownloadFolder(folder, false); })
  }

  private languageLabel(language: string): Resource {
    switch (language) {
      case 'en': return $r('app.string.settings_language_en');
      case 'es': return $r('app.string.settings_language_es');
      case 'zh-Hans': return $r('app.string.settings_language_zh');
      default: return $r('app.string.settings_language_system');
    }
  }

  @Builder
  private languageChoice(language: string) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 10 }) {
        Text(this.languageLabel(language)).fontSize(16).fontColor($r('app.color.ink')).layoutWeight(1)
        if (this.view.language === language) {
          SymbolGlyph($r('sys.symbol.checkmark'))
            .fontSize(16).fontColor([$r('app.color.accent')]).accessibilityLevel('no')
        }
      }
      .width('100%').padding({ left: 14, right: 14, top: 8, bottom: 8 })
    }
    .width('100%').constraintSize({ minHeight: 44 })
    .borderRadius(12)
    .backgroundColor(this.view.language === language ? $r('app.color.symbol_well') : Color.Transparent)
    .accessibilitySelected(this.view.language === language)
    .onClick((): void => {
      this.languageExpanded = false;
      this.service?.setLanguage(language);
    })
  }

  @Builder
  private modalBackdrop() {
    Column() {}
      .width('100%')
      .height('100%')
      .backgroundColor('#66000000')
      .onClick((): void => {})
  }

  @Builder
  private offerDialog(offer: Offer) {
    Column({ space: 12 }) {
      Text($r('app.string.transfer_offer_title'))
        .fontSize(20).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
      Text(this.service?.string('transfer_offer_body', offer.info.alias,
        offer.count === 1 ? offer.firstName : (this.service?.string('transfer_batch_name', String(offer.count)) ?? ''),
        this.service?.size(offer.total) ?? '') ?? '')
        .fontSize(15).fontColor($r('app.color.ink'))
      Row({ space: 8 }) {
        Button($r('app.string.transfer_reject')).buttonStyle(ButtonStyleMode.TEXTUAL)
          .onClick((): void => this.service?.decide(offer.id, false))
        Button($r('app.string.transfer_accept')).onClick((): void => this.service?.decide(offer.id, true))
      }
    }
    .alignItems(HorizontalAlign.Start)
    .accessibilityGroup(true)
    .width('88%')
    .constraintSize({ maxWidth: 500 })
    .padding(20)
    .borderRadius(22)
    .backgroundColor($r('app.color.dialog_surface'))
  }

  @Builder
  private clipboardDialog() {
    Column({ space: 12 }) {
      Text($r('app.string.clipboard_explain_title'))
        .fontSize(20).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
      Text($r('app.string.clipboard_explain_body')).fontSize(15).fontColor($r('app.color.ink'))
      Button($r('app.string.clipboard_enable')).onClick((): void => {
        this.explaining = false;
        this.service?.setClipboard(true);
      })
      Button($r('app.string.transfer_cancel')).buttonStyle(ButtonStyleMode.TEXTUAL).onClick((): void => {
        this.explaining = false;
        this.service?.setClipboard(false);
      })
    }
    .alignItems(HorizontalAlign.Start)
    .width('88%')
    .constraintSize({ maxWidth: 500 })
    .padding(20)
    .borderRadius(22)
    .backgroundColor($r('app.color.dialog_surface'))
  }

  @Builder
  private deviceDialog(peer: Peer) {
    Column({ space: 12 }) {
      Text(peer.info.alias).fontSize(20).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
      Button($r('app.string.transfer_send'))
        .onClick((): void => { this.activePeer = undefined; this.service?.chooseFile(peer); })
      if (this.view.clipboard && (!CHAT || peer.info.deviceType === 'desktop')) {
        Row({ space: 8 }) {
          Text($r('app.string.clipboard_send_target')).fontSize(14).fontColor($r('app.color.muted'))
          PasteButton().onClick((_event: ClickEvent, result: PasteButtonOnClickResult): void => {
            if (result === PasteButtonOnClickResult.SUCCESS) {
              this.activePeer = undefined;
              this.service?.paste(peer.info.fingerprint);
            }
          })
        }
      }
      Button($r('app.string.transfer_cancel')).buttonStyle(ButtonStyleMode.TEXTUAL)
        .onClick((): void => { this.activePeer = undefined; })
    }
    .alignItems(HorizontalAlign.Start)
    .width('88%')
    .constraintSize({ maxWidth: 500 })
    .padding(20)
    .borderRadius(22)
    .backgroundColor($r('app.color.dialog_surface'))
  }
}

@Component
struct ReceptionCountdown {
  @Prop @Watch('refresh') deadline: number = 0;
  @Prop @Watch('refresh') visible: boolean = false;
  @State private countdown: string = '';
  private timer: number = -1;

  aboutToAppear(): void { this.refresh(); }

  aboutToDisappear(): void { clearTimeout(this.timer); }

  private refresh(): void {
    clearTimeout(this.timer);
    const remaining = this.deadline - Date.now();
    if (remaining <= 0) {
      this.countdown = '';
      return;
    }
    const seconds = Math.ceil(remaining / 1000);
    const hours = Math.floor(seconds / 3600).toString().padStart(2, '0');
    const minutes = (Math.floor(seconds / 60) % 60).toString().padStart(2, '0');
    this.countdown = hours + ':' + minutes + ':' + (seconds % 60).toString().padStart(2, '0');
    if (this.visible) {
      this.timer = setTimeout((): void => this.refresh(), remaining - (seconds - 1) * 1000);
    }
  }

  build() {
    Text(this.countdown || $r('app.string.receive_choose'))
      .fontSize(14).fontColor($r('app.color.accent'))
  }
}

@Component
struct ReceivedFileRow {
  @Prop file: ReceivedFile;
  @State private swipeOffset: number = 0;
  private rowWidth: number = 0;
  private rowHeight: number = 0;
  private deleting: boolean = false;

  private resetSwipe(): void {
    this.getUIContext().animateTo({ duration: 150, curve: Curve.EaseOut, expectedFrameRateRange: SMOOTH_RATE }, (): void => {
      this.swipeOffset = 0;
    });
  }

  private async finishSwipe(event: GestureEvent): Promise<void> {
    if (this.deleting) { return; }
    if (this.rowWidth > 0 && event.offsetX >= this.rowWidth * 0.62 &&
      Math.abs(event.offsetY) <= event.offsetX / 2) {
      this.deleting = true;
      try { await runtime()?.deleteReceived(this.file); }
      finally { this.deleting = false; }
    }
    this.resetSwipe();
  }

  build() {
    Stack({ alignContent: Alignment.Start }) {
      if (this.swipeOffset > 0) {
        Row() {}
          .width(this.swipeOffset)
          .height(this.rowHeight)
          .linearGradient({
            direction: GradientDirection.Right,
            colors: [['#B6C34049', 0], ['#68D85154', 0.55], ['#00D85154', 1]]
          })
          .hitTestBehavior(HitTestMode.None)
          .accessibilityLevel('no')
      }

      Row({ space: 7 }) {
        if (this.file.type.startsWith('image/')) {
          ChatThumbnail({ path: this.file.path, thumbnailWidth: 40, thumbnailHeight: 32 })
            .accessibilityLevel('no')
        } else {
          Image($r('app.media.arcus_chat_file')).width(22).height(22)
            .fillColor(fileColor(chatKind(this.file.name, this.file.type))).accessibilityLevel('no')
        }
        Text(this.file.name).fontSize(15).fontColor($r('app.color.ink')).maxLines(2)
          .layoutWeight(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.file.type.startsWith('image/') || this.file.type.startsWith('video/')) {
          SaveButton({ icon: SaveIconStyle.LINES, buttonType: ButtonType.Circle })
            .onClick((_event: ClickEvent, result: SaveButtonOnClickResult): void => {
              if (result === SaveButtonOnClickResult.SUCCESS) { void runtime()?.exportGallery(this.file); }
            })
        }
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.square_and_arrow_down'))
            .fontSize(20).fontColor([$r('app.color.warm_ink')]).accessibilityLevel('no')
        }
        .width(44).height(44)
        .backgroundColor(Color.Transparent)
        .accessibilityText($r('app.string.transfer_export'))
        .onClick((): void => { void runtime()?.exportFile(this.file); })
      }
      .width('100%').padding({ left: 12, right: 4 })
      .translate({ x: this.swipeOffset })
    }
    .width('100%')
    .clip(true)
    .onAreaChange((_old: Area, area: Area): void => {
      this.rowWidth = typeof area.width === 'number' ? area.width :
        (typeof area.width === 'string' ? parseFloat(area.width) : 0);
      this.rowHeight = typeof area.height === 'number' ? area.height :
        (typeof area.height === 'string' ? parseFloat(area.height) : 0);
    })
    .gesture(
      PanGesture({ direction: PanDirection.Horizontal, distance: 16 })
        .onActionUpdate((event: GestureEvent): void => {
          if (!this.deleting && this.rowWidth > 0) {
            this.swipeOffset = Math.max(0, Math.min(event.offsetX, this.rowWidth * 0.86));
          }
        })
        .onActionEnd((event: GestureEvent): void => { void this.finishSwipe(event); })
        .onActionCancel((): void => { this.resetSwipe(); })
    )
  }
}

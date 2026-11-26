import { CardMaterial, immersiveTitleOptions } from '../common/MaterialCompat';
import { Runtime, runtime, Snapshot } from '../common/Runtime';
import { Offer, Peer, Phase, ReceivedFile, Transfer } from '../model/Protocol';
import { AmbientBackground } from './AmbientBackground';

@Entry
@Component
struct Index {
  @State private view: Snapshot = Runtime.initial();
  @State private options: boolean = false;
  @State private languageExpanded: boolean = false;
  @State private explaining: boolean = false;
  @State private alias: string = '';
  @State private activePeer: Peer | undefined = undefined;
  @State private visible: boolean = false;
  @State private themeOpacity: number = 1;
  private readonly card: CardMaterial = new CardMaterial();
  private readonly peerMaterial: CardMaterial = new CardMaterial(true);
  private readonly titleOptions: NavigationTitleOptions = immersiveTitleOptions();
  private service?: Runtime;

  aboutToAppear(): void {
    this.service = runtime();
    this.service?.observe((snapshot: Snapshot): void => { this.view = snapshot; });
  }

  aboutToDisappear(): void { this.service?.observe(); }

  onPageShow(): void { this.visible = true; }
  onPageHide(): void { this.visible = false; }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      AmbientBackground({ animated: this.visible && !this.options && this.view.transfer?.phase !== Phase.Running })
      Navigation() {
        List({ space: 12 }) {
          if (this.options) {
            ListItem() { this.settingsCard() }
          } else {
            ListItem() { this.actionsBar() }
            if (this.view.shared) {
              ListItem() { this.sharedCard() }
            }
            ListItem() {
              this.discoveryStatus()
            }
            ForEach(this.view.peers, (peer: Peer) => {
              ListItem() { this.deviceCard(peer) }
                .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: 8 }))
                  .animation({ duration: 200 }))
            }, (peer: Peer): string => peer.info.fingerprint)
            ListItem() { this.clipboardCard() }
            if (this.view.transfer) {
              ListItem() { this.progressCard(this.view.transfer) }
            }
            if (this.view.recent.length > 0) {
              ListItemGroup({ header: this.receivedHeader() }) {
                ForEach(this.view.recent, (file: ReceivedFile) => {
                  ListItem() { ReceivedFileRow({ file: file }) }
                }, (file: ReceivedFile): string => file.id)
              }
              .divider({ strokeWidth: 0.5, color: $r('app.color.surface_edge'), startMargin: 12, endMargin: 12 })
              .borderRadius(14)
              .backgroundColor($r('app.color.card_background'))
            }
            if (this.view.lastSaved !== '') {
              ListItem() {
                Text(this.service?.string('transfer_saved_name', this.view.lastSaved) ?? '')
                  .fontSize(14).fontColor($r('app.color.muted')).padding({ left: 4, right: 4 })
              }
            }
          }
          if (this.view.notice !== '') {
            ListItem() {
              Text(this.service?.string(this.view.notice) ?? '')
                .fontSize(14)
                .fontColor($r('app.color.muted'))
                .padding({ bottom: 12 })
            }
          }
        }
        .width('100%')
        .height('100%')
        .padding({ left: 20, right: 20, top: 12, bottom: 20 })
        .scrollBar(BarState.Auto)
      }
      .title(this.options ? $r('app.string.settings_title') : this.view.alias, this.titleOptions)
      .mode(NavigationMode.Stack)
      .titleMode(NavigationTitleMode.Mini)
      .hideBackButton(true)
      .width('100%')
      .height('100%')
      .backgroundColor(Color.Transparent)
      .opacity(this.themeOpacity)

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
  }

  @Builder
  private actionsBar() {
    Row({ space: 10 }) {
      Button({ type: ButtonType.Circle }) {
        Image($r('app.media.arcus_action_settings')).width(23).height(23).accessibilityLevel('no')
      }
      .width(44)
      .height(44)
      .backgroundColor($r('app.color.card_background'))
      .accessibilityText($r('app.string.settings_title'))
      .onClick((): void => { this.alias = this.view.alias; this.options = true; })

      Blank()

      Button({ type: ButtonType.Circle }) {
        Image(this.view.darkMode ? $r('app.media.arcus_action_light') : $r('app.media.arcus_action_dark'))
          .width(23).height(23).accessibilityLevel('no')
      }
      .width(44)
      .height(44)
      .backgroundColor($r('app.color.card_background'))
      .accessibilityText(this.view.darkMode ? $r('app.string.settings_theme_light') :
        $r('app.string.settings_theme_dark'))
      .onClick((): void => { this.toggleTheme(); })
    }
    .width('100%')
  }

  private toggleTheme(): void {
    if (this.themeOpacity !== 1 || !this.service) { return; }
    const uiContext = this.getUIContext();
    const dark = !this.view.darkMode;
    uiContext.animateTo({
      duration: 110,
      curve: Curve.EaseOut,
      onFinish: (): void => {
        this.service?.setDarkMode(dark);
        uiContext.animateTo({ duration: 220, curve: Curve.EaseInOut }, (): void => { this.themeOpacity = 1; });
      }
    }, (): void => { this.themeOpacity = 0.8; });
  }

  @Builder
  private discoveryStatus() {
    Column({ space: 5 }) {
      Text($r('app.string.device_discovery_title'))
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink'))
      if (this.view.peers.length === 0) {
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
    .padding({ left: 4, right: 4, top: 6, bottom: 2 })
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

  private deviceIcon(peer: Peer): Resource {
    switch (peer.info.arcusFormFactor) {
      case 'widephone': return $r('app.media.arcus_widephone');
      case 'tablet': return $r('app.media.arcus_tablet');
      case 'laptop': return $r('app.media.arcus_laptop');
      case 'desktop': return $r('app.media.arcus_desktop');
      case 'phone': return $r('app.media.arcus_phone');
    }
    const model = typeof peer.info.deviceModel === 'string' ? peer.info.deviceModel.toLowerCase() : '';
    const name = model === '' || model === 'mac' ? peer.info.alias.toLowerCase() : model;
    const type = peer.info.deviceType.toLowerCase();
    if (/wide[ _-]?(phone|slab)|阔直板|闊直板/.test(name + ' ' + type)) { return $r('app.media.arcus_widephone'); }
    if (/tablet|ipad|matepad|平板|galaxy tab|xiaomi pad|oneplus pad|honor pad/.test(name + ' ' + type)) { return $r('app.media.arcus_tablet'); }
    if (/laptop|notebook|macbook|matebook|thinkpad|笔记本|筆電/.test(name + ' ' + type)) { return $r('app.media.arcus_laptop'); }
    if (/desktop|imac|mac mini|mac studio|mac pro|台式|桌上型/.test(name + ' ' + type)) { return $r('app.media.arcus_desktop'); }
    return type === 'pc' ? $r('app.media.arcus_desktop') : $r('app.media.arcus_phone');
  }

  @Builder
  private deviceCard(peer: Peer) {
    Column() {
      Row({ space: 10 }) {
        Stack() {
          Image(this.deviceIcon(peer)).width(25).height(25).fillColor($r('app.color.accent'))
        }
        .width(38).height(38).borderRadius(13).backgroundColor($r('app.color.symbol_well'))
        .accessibilityLevel('no-hide-descendants')
        Column({ space: 5 }) {
          Text(peer.info.alias).fontSize(17).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink')).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          Row({ space: 5 }) {
            Circle({ width: 6, height: 6 }).fill(peer.online ? '#409C78' : '#82909A')
            Text(peer.online ? $r('app.string.device_online') : $r('app.string.device_offline'))
              .fontSize(13).fontColor($r('app.color.muted'))
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Button({ type: ButtonType.Circle }) {
          Image($r('app.media.arcus_action_send')).width(22).height(22).accessibilityLevel('no')
        }
          .width(44).height(44)
          .backgroundColor($r('app.color.card_background'))
          .accessibilityText($r('app.string.transfer_send'))
          .enabled(peer.online)
          .onClick((): void => this.selectPeer(peer))
      }
      .width('100%')
    }
    .width('100%')
    .padding(14)
    .attributeModifier(this.peerMaterial)
    .onClick((): void => this.selectPeer(peer))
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
          Text($r('app.string.clipboard_send_button')).fontSize(14)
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
            .animation({ duration: 280 })
        }
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding(16)
    .attributeModifier(this.card)
  }

  @Builder
  private progressCard(transfer: Transfer) {
    Column({ space: 7 }) {
      Row() {
        Text(transfer.name).fontSize(16).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink')).layoutWeight(1).maxLines(2)
        if (transfer.phase === Phase.Running || transfer.phase === Phase.Waiting) {
          Button($r('app.string.transfer_cancel'))
            .buttonStyle(ButtonStyleMode.TEXTUAL)
            .onClick((): void => this.service?.cancel(transfer.id))
        }
      }
      .width('100%')
      if (transfer.phase === Phase.Running) {
        Progress({ value: transfer.bytes, total: Math.max(1, transfer.total), type: ProgressType.Linear })
          .color($r('app.color.accent'))
          .style({ enableSmoothEffect: false })
          .width('100%')
      }
      Text(this.progressText(transfer)).fontSize(13).fontColor($r('app.color.muted'))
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
      case Phase.Running: return service.string('transfer_speed',
        service.size(transfer.bytes * 1000 / Math.max(200, Date.now() - transfer.started)));
      case Phase.Complete: return service.string('transfer_complete');
      case Phase.Rejected: return service.string('transfer_rejected');
      case Phase.Busy: return service.string('transfer_busy');
      case Phase.Cancelled: return service.string('transfer_cancelled');
      case Phase.Failed: return service.string('transfer_failed');
      default: return '';
    }
  }

  @Builder
  private receivedHeader() {
    Text($r('app.string.transfer_recent'))
      .fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
      .width('100%').padding({ left: 12, right: 12, top: 12, bottom: 5 })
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
      Text($r('app.string.settings_device_name')).fontSize(14).fontColor($r('app.color.muted'))
      TextInput({ text: this.alias, placeholder: $r('app.string.settings_device_name') })
        .maxLength(64)
        .onChange((value: string): void => { this.alias = value; })
      Button($r('app.string.settings_save'))
        .buttonStyle(ButtonStyleMode.TEXTUAL)
        .fontColor($r('app.color.accent'))
        .onClick((): void => this.service?.setAlias(this.alias))
      Divider().color($r('app.color.surface_edge'))
      Row({ space: 12 }) {
        Column({ space: 3 }) {
          Text($r('app.string.settings_auto_save')).fontSize(16).fontColor($r('app.color.ink'))
          Text(this.view.choosingAutoSave ? $r('app.string.settings_auto_save_preparing') :
            $r('app.string.settings_auto_save_help')).fontSize(13).fontColor($r('app.color.muted'))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .onClick((): void => { void this.service?.setAutoSave(!this.view.autoSave); })
        if (this.view.choosingAutoSave) {
          LoadingProgress().width(27).height(27).color($r('app.color.accent'))
        } else {
          Toggle({ type: ToggleType.Switch, isOn: this.view.autoSave })
            .selectedColor($r('app.color.accent'))
            .accessibilityText($r('app.string.settings_auto_save'))
            .onChange((enabled: boolean): void => { void this.service?.setAutoSave(enabled); })
        }
      }
      .width('100%')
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
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding(16)
    .attributeModifier(this.card)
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
      if (this.view.clipboard && peer.info.deviceType === 'desktop') {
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
struct ReceivedFileRow {
  @Prop file: ReceivedFile;
  @State private swipeOffset: number = 0;
  private rowWidth: number = 0;
  private rowHeight: number = 0;
  private deleting: boolean = false;

  private resetSwipe(): void {
    this.getUIContext().animateTo({ duration: 150, curve: Curve.EaseOut }, (): void => {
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
        SymbolGlyph($r('sys.symbol.doc_text'))
          .fontSize(20).fontColor([$r('app.color.warm_ink')]).accessibilityLevel('no')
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

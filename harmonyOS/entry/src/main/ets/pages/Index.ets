import { CardMaterial } from '../common/MaterialCompat';
import { Runtime, runtime, Snapshot } from '../common/Runtime';
import { Offer, Peer, Phase, ReceivedFile, Transfer } from '../model/Protocol';

@Entry
@Component
struct Index {
  @State private view: Snapshot = Runtime.initial();
  @State private options: boolean = false;
  @State private explaining: boolean = false;
  @State private alias: string = '';
  @State private activePeer: Peer | undefined = undefined;
  private readonly card: CardMaterial = new CardMaterial();
  private service?: Runtime;

  aboutToAppear(): void {
    this.service = runtime();
    this.service?.observe((snapshot: Snapshot): void => { this.view = snapshot; });
  }

  aboutToDisappear(): void { this.service?.observe(); }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Navigation() {
        List({ space: 12 }) {
          if (this.options) {
            ListItem() { this.settingsCard() }
          } else {
            ListItem() { this.actionsBar() }
            if (this.view.shared) {
              ListItem() { this.sharedCard() }
            }
            if (this.view.peers.length === 0) {
              ListItem() {
                Column({ space: 8 }) {
                  Text($r('app.string.device_list_empty'))
                    .fontSize(16)
                    .fontColor($r('app.color.ink'))
                  Text($r('app.string.transfer_keep_open'))
                    .fontSize(13)
                    .fontColor($r('app.color.muted'))
                }
                .alignItems(HorizontalAlign.Start)
                .width('100%')
                .padding(18)
                .attributeModifier(this.card)
              }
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
              ListItem() {
                Text($r('app.string.transfer_recent')).fontSize(17).fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.ink'))
              }
              ForEach(this.view.recent, (file: ReceivedFile) => {
                ListItem() { this.receivedCard(file) }
              }, (file: ReceivedFile): string => file.id)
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
      .title(this.view.alias)
      .mode(NavigationMode.Stack)
      .titleMode(NavigationTitleMode.Mini)
      .hideBackButton(true)
      .width('100%')
      .height('100%')
      .linearGradient({
        angle: 150,
        colors: [[$r('app.color.screen_top'), 0], [$r('app.color.screen_bottom'), 1]]
      })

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
      Button($r('app.string.settings_title'))
        .buttonStyle(ButtonStyleMode.TEXTUAL)
        .onClick((): void => { this.alias = this.view.alias; this.options = true; })
    }
    .width('100%')
  }

  @Builder
  private deviceCard(peer: Peer) {
    Column() {
      Row({ space: 10 }) {
        Column({ space: 4 }) {
          Text(peer.info.alias).fontSize(17).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink')).maxLines(2)
          Text(peer.online ? $r('app.string.device_online') : $r('app.string.device_offline'))
            .fontSize(13).fontColor($r('app.color.muted'))
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        if (this.view.transfer?.peer === peer.info.fingerprint && this.view.transfer?.phase === Phase.Running) {
          LoadingProgress().width(18).height(18).color($r('app.color.accent'))
        } else {
          Circle({ width: 8, height: 8 }).fill(peer.online ? '#36A879' : '#82909A')
        }
        Button($r('app.string.transfer_send'))
          .fontSize(13)
          .buttonStyle(ButtonStyleMode.TEXTUAL)
          .enabled(peer.online)
          .onClick((): void => this.selectPeer(peer))
      }
      .width('100%')
    }
    .width('100%')
    .padding(14)
    .attributeModifier(this.card)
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
        Text($r('app.string.clipboard_sync')).fontSize(17).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink')).layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.view.clipboard })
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
  private receivedCard(file: ReceivedFile) {
    Column({ space: 6 }) {
      Text(file.name).fontSize(16).fontColor($r('app.color.ink')).maxLines(2)
      Button($r('app.string.transfer_export'))
        .buttonStyle(ButtonStyleMode.TEXTUAL)
        .onClick((): void => { this.service?.exportFile(file); })
      if (file.type.startsWith('image/') || file.type.startsWith('video/')) {
        Row({ space: 8 }) {
          Text($r('app.string.transfer_gallery')).fontSize(14).fontColor($r('app.color.muted'))
          SaveButton()
            .onClick((_event: ClickEvent, result: SaveButtonOnClickResult): void => {
              if (result === SaveButtonOnClickResult.SUCCESS) { this.service?.exportGallery(file); }
            })
        }
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding(16)
    .attributeModifier(this.card)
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
        .onClick((): void => { this.options = false; })
      Text($r('app.string.settings_device_name')).fontSize(14).fontColor($r('app.color.muted'))
      TextInput({ text: this.alias, placeholder: $r('app.string.settings_device_name') })
        .maxLength(64)
        .onChange((value: string): void => { this.alias = value; })
      Button($r('app.string.settings_save')).buttonStyle(ButtonStyleMode.TEXTUAL)
        .onClick((): void => this.service?.setAlias(this.alias))
      Text($r('app.string.settings_language')).fontSize(14).fontColor($r('app.color.muted'))
      Select([
        { value: $r('app.string.settings_language_system') },
        { value: $r('app.string.settings_language_en') },
        { value: $r('app.string.settings_language_es') },
        { value: $r('app.string.settings_language_zh') }
      ])
        .selected(Math.max(0, ['default', 'en', 'es', 'zh-Hans'].indexOf(this.view.language)))
        .onSelect((index: number): void => { this.service?.setLanguage(['default', 'en', 'es', 'zh-Hans'][index]); })
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding(16)
    .attributeModifier(this.card)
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
    .attributeModifier(this.card)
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
    .attributeModifier(this.card)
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
    .attributeModifier(this.card)
  }
}

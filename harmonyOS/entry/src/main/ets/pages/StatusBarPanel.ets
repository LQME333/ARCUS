import { LocalizedStrings } from '../common/LocalizedStrings';
import { common } from '@kit.AbilityKit';
import { commonEventManager, deviceInfo } from '@kit.BasicServicesKit';
import { DESKTOP_BUNDLE, DESKTOP_COMMAND_EVENT, DESKTOP_STATE_EVENT, DesktopCommand, DesktopPanelState,
  listenDesktop, sendDesktop, stopListeningDesktop } from '../common/DesktopPanelChannel';

@Entry
@Component
struct StatusBarPanel {
  @State private state: DesktopPanelState = {
    receiving: false, keepReceiving: false, paused: false, darkMode: false, locale: '',
    unreadCount: 0, receivedCount: 0, lastSaved: ''
  };
  @State private connected: boolean = false;
  private subscriber?: commonEventManager.CommonEventSubscriber;
  private refresh: number = -1;
  private readonly strings = new LocalizedStrings();

  aboutToAppear(): void {
    try {
      this.subscriber = listenDesktop(DESKTOP_STATE_EVENT, (_code: number, data: string): void => {
        try {
          this.state = JSON.parse(data) as DesktopPanelState;
          this.connected = true;
        } catch (_) {}
      });
      this.command(DesktopCommand.Refresh);
      this.refresh = setTimeout((): void => {
        if (!this.connected) { this.command(DesktopCommand.Refresh); }
      }, 350);
    } catch (_) {}
  }

  aboutToDisappear(): void {
    clearTimeout(this.refresh);
    if (this.subscriber) { stopListeningDesktop(this.subscriber); }
  }

  build() {
    Column({ space: 7 }) {
      Row({ space: 9 }) {
        Circle({ width: 7, height: 7 }).fill(this.connected && !this.state.paused ? '#409C78' : '#82909A')
          .accessibilityLevel('no')
        Column({ space: 4 }) {
          Text(this.status()).fontSize(15).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink')).maxLines(2)
          if (this.state.lastSaved !== '' || this.state.unreadCount > 0 || this.state.receivedCount > 0) {
            Text(this.activity()).fontSize(12).fontColor($r('app.color.muted'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }
        .alignItems(HorizontalAlign.Start).layoutWeight(1)
        Button(this.label('desktop_open'))
          .fontSize(13).fontColor($r('app.color.accent')).backgroundColor($r('app.color.symbol_well'))
          .height(32).enabled(this.connected)
          .onClick((): void => { void this.openMain(); })
      }
      .width('100%').constraintSize({ minHeight: 41 })

      Divider().color($r('app.color.surface_edge'))

      Row({ space: 8 }) {
        Text(this.label('desktop_keep_receiving')).fontSize(13)
          .fontColor($r('app.color.ink')).layoutWeight(1).maxLines(2)
        Toggle({ type: ToggleType.Switch, isOn: this.state.keepReceiving })
          .selectedColor($r('app.color.accent')).enabled(this.connected)
          .accessibilityText(this.label('desktop_keep_receiving'))
          .onChange((enabled: boolean): void => {
            if (enabled !== this.state.keepReceiving) {
              this.command(enabled ? DesktopCommand.EnableReceive : DesktopCommand.DisableReceive);
            }
          })
      }
      .width('100%').constraintSize({ minHeight: 32 })
    }
    .width('100%').height('100%').justifyContent(FlexAlign.Center)
    .padding({ left: 16, right: 16, top: 8, bottom: 8 })
    .linearGradient({ angle: 180, colors: [[Color.Transparent, 0],
      [this.state.darkMode ? '#147B65A3' : '#0EF3AD71', 1]] })
  }

  private label(key: string, ...args: string[]): string {
    const manager = this.getUIContext().getHostContext()?.resourceManager;
    return manager ? this.strings.get(manager, this.state.locale, key, ...args) : '';
  }

  private status(): string {
    if (!this.connected) { return this.label('desktop_connecting'); }
    if (this.state.paused) { return this.label('desktop_paused'); }
    return this.state.receiving ? this.label('desktop_receiving') : this.label('desktop_ready');
  }

  private activity(): string {
    if (this.state.lastSaved !== '') { return this.label('transfer_saved_name', this.state.lastSaved); }
    const items: string[] = [];
    if (this.state.unreadCount > 0) {
      items.push(this.label('desktop_unread_count', this.state.unreadCount.toString()));
    }
    if (this.state.receivedCount > 0) {
      items.push(this.label('desktop_received_count', this.state.receivedCount.toString()));
    }
    return items.join(' · ');
  }

  private command(command: DesktopCommand): void {
    sendDesktop(DESKTOP_COMMAND_EVENT, command);
  }

  private async openMain(): Promise<void> {
    if (deviceInfo.sdkApiVersion < 26) {
      // Older versions restrict activation from the hidden main window.
      const context = this.getUIContext().getHostContext() as common.UIExtensionContext | undefined;
      if (context) {
        await context.startAbility({ bundleName: DESKTOP_BUNDLE, moduleName: 'entry', abilityName: 'EntryAbility' })
          .catch((): void => {});
      }
    }
    this.command(DesktopCommand.OpenMain);
  }
}

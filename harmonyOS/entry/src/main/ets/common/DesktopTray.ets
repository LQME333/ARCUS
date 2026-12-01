import { common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { commonEventManager, deviceInfo } from '@kit.BasicServicesKit';
import { statusBarManager } from '@kit.DeskTopExtensionKit';
import { image } from '@kit.ImageKit';
import { DESKTOP_COMMAND_EVENT, DESKTOP_STATE_EVENT, DesktopCommand, DesktopPanelState, listenDesktop,
  sendDesktop, stopListeningDesktop } from './DesktopPanelChannel';
import { Runtime, Snapshot } from './Runtime';

export class DesktopTray {
  private readonly context: common.UIAbilityContext;
  private readonly stage: window.WindowStage;
  private readonly service: Runtime;
  private readonly mainWindow: window.Window;
  private commands?: commonEventManager.CommonEventSubscriber;
  private disposed: boolean = false;
  private installed: boolean = false;
  private menuLocale: string = '';
  private payload: string = '';
  private shownOffer: string = '';

  constructor(context: common.UIAbilityContext, stage: window.WindowStage, service: Runtime) {
    this.context = context;
    this.stage = stage;
    this.service = service;
    this.mainWindow = stage.getMainWindowSync();
  }

  async install(): Promise<void> {
    try {
      if (deviceInfo.sdkApiVersion >= 26 && !await statusBarManager.isStatusBarCapabilitySupported(this.context)) {
        return;
      }
      const white = await this.icon('arcus_tray_light.svg');
      try {
        const black = await this.icon('arcus_tray_dark.svg');
        try {
          if (this.disposed) { return; }
          this.commands = listenDesktop(DESKTOP_COMMAND_EVENT, (code: number): void => this.handleCommand(code));
          const item: statusBarManager.StatusBarItem = {
            icons: { white: white, black: black },
            quickOperation: { abilityName: 'ArcusStatusBar', moduleName: 'entry', title: 'Arcus', height: 106 },
            statusBarGroupMenu: this.menu()
          };
          this.menuLocale = this.service.locale();
          await new Promise<void>((resolve, reject): void => {
            statusBarManager.addToStatusBar(this.context, item, (error): void => {
              if (error) { reject(error); } else { resolve(); }
            });
          });
          this.installed = true;
        } finally {
          await black.release().catch((): void => {});
        }
      } finally {
        await white.release().catch((): void => {});
      }
      if (this.disposed) { this.dispose(); return; }
      this.mainWindow.on('windowWillClose', this.close);
      this.stage.on('windowStageEvent', this.visibility);
      this.service.observeDesktop((value: Snapshot): void => this.update(value));
      this.service.setDesktopTrayAvailable(true);
    } catch (_) {
      this.dispose();
    }
  }

  private async icon(name: string): Promise<image.PixelMap> {
    const bytes = this.context.resourceManager.getRawFileContentSync(name);
    const source = image.createImageSource(bytes.buffer);
    try { return await source.createPixelMap(); }
    finally { await source.release().catch((): void => {}); }
  }

  private menu(): statusBarManager.StatusBarGroupMenu[] {
    return [[{
      title: this.service.string('desktop_open'),
      menuAction: { abilityName: 'EntryAbility', moduleName: 'entry' }
    }]];
  }

  private readonly visibility = (event: window.WindowStageEventType): void => {
    if (event === window.WindowStageEventType.HIDDEN) {
      this.service.setForeground(false);
    } else if (event === window.WindowStageEventType.SHOWN) {
      this.service.setForeground(true);
    }
  };

  private readonly close = async (): Promise<boolean> => {
    if (!this.service.desktopReceiveEnabled()) { return false; }
    try {
      await this.mainWindow.minimize();
      this.service.setForeground(false);
      return true;
    } catch (_) { return false; }
  };

  private update(value: Snapshot): void {
    const locale = this.service.locale();
    if (this.menuLocale !== locale) {
      try {
        statusBarManager.updateStatusBarMenu(this.context, this.menu());
        this.menuLocale = locale;
      } catch (_) {}
    }
    const panel: DesktopPanelState = {
      receiving: value.desktopReceiving,
      keepReceiving: value.keepReceivingOnClose,
      paused: value.desktopPaused,
      darkMode: value.darkMode,
      locale: locale,
      unreadCount: value.unreadChats.length,
      receivedCount: value.recent.length,
      lastSaved: value.lastSaved
    };
    const data = JSON.stringify(panel);
    if (data !== this.payload) {
      this.payload = data;
      sendDesktop(DESKTOP_STATE_EVENT, 0, data);
    }
    if (value.desktopReceiving && value.offer && value.offer.id !== this.shownOffer) {
      this.shownOffer = value.offer.id;
      void this.openWindow().catch((): void => {});
    }
  }

  private handleCommand(code: number): void {
    if (this.disposed) { return; }
    switch (code) {
      case DesktopCommand.Refresh:
        if (this.payload !== '') { sendDesktop(DESKTOP_STATE_EVENT, 0, this.payload); }
        break;
      case DesktopCommand.EnableReceive:
      case DesktopCommand.DisableReceive:
        this.service.setKeepReceivingOnClose(code === DesktopCommand.EnableReceive);
        break;
      case DesktopCommand.OpenMain:
        void this.openWindow().catch((): void => {});
        break;
    }
  }

  private async openWindow(): Promise<void> {
    const ability = this.context.abilityInfo;
    try {
      await this.context.startAbility({
        bundleName: ability.bundleName,
        moduleName: ability.moduleName,
        abilityName: ability.name
      });
    } catch (_) {
      if (!this.mainWindow.isWindowShowing()) { throw new Error('Could not open Arcus'); }
      await this.mainWindow.showWindow();
    }
  }

  dispose(): void {
    this.disposed = true;
    if (this.commands) {
      stopListeningDesktop(this.commands);
      this.commands = undefined;
    }
    if (!this.installed) { return; }
    this.installed = false;
    this.service.observeDesktop();
    this.service.setDesktopTrayAvailable(false);
    try { this.mainWindow.off('windowWillClose', this.close); } catch (_) {}
    try { this.stage.off('windowStageEvent', this.visibility); } catch (_) {}
    try { statusBarManager.removeFromStatusBar(this.context); } catch (_) {}
  }
}

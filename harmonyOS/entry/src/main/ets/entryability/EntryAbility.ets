import { AbilityConstant, Configuration, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { systemShare } from '@kit.ShareKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import lazy { DesktopTray } from '../common/DesktopTray';
import { registerRuntime, Runtime } from '../common/Runtime';
import { MAX_FILES } from '../model/Protocol';

export default class EntryAbility extends UIAbility {
  private services?: Runtime;
  private tray?: DesktopTray;

  onCreate(want: Want, _params: AbilityConstant.LaunchParam): void {
    this.services = registerRuntime(this.context);
    this.handleShare(want);
    this.handleNotification(want);
  }

  onNewWant(want: Want, _params: AbilityConstant.LaunchParam): void {
    this.handleShare(want);
    this.handleNotification(want);
  }

  /** Tapping a message notification opens its conversation. */
  private handleNotification(want: Want): void {
    const peer = want.parameters?.['openChat'];
    if (typeof peer === 'string' && peer !== '') { this.services?.openChatFromNotification(peer); }
  }

  onWindowStageCreate(stage: window.WindowStage): void {
    const mainWindow = stage.getMainWindowSync();
    this.services?.bindMainWindow(mainWindow);
    stage.loadContent('pages/Index', (error): void => {
      if (error?.code) { return; }
      if (this.services && deviceInfo.deviceType === '2in1' &&
        canIUse('SystemCapability.PCService.StatusBarManager')) {
        this.tray = new DesktopTray(this.context, stage, this.services);
        void this.tray.install();
      }
      this.services?.restoreColorMode();
      void this.services?.checkPrivacy();
      this.services?.observeSystemBars((dark: boolean): void => {
        const contentColor = dark ? '#FFFFFFFF' : '#FF242128';
        mainWindow.setWindowSystemBarProperties({
          statusBarColor: '#00000000',
          navigationBarColor: '#00000000',
          statusBarContentColor: contentColor,
          navigationBarContentColor: contentColor
        }).catch((): void => {});
      });
    });
  }

  onConfigurationUpdate(config: Configuration): void { this.services?.systemColorModeChanged(config.colorMode); }

  onForeground(): void { this.services?.setForeground(true); }
  onBackground(): void { this.services?.setForeground(false); }
  onWindowStageDestroy(): void {
    this.tray?.dispose();
    this.tray = undefined;
    this.services?.observeSystemBars();
    this.services?.bindMainWindow();
  }

  onDestroy(): void {
    this.tray?.dispose();
    this.services?.endTimedReceive();
    this.services?.setForeground(false);
  }

  private handleShare(want: Want): void {
    if (want.action !== 'ohos.want.action.sendData') { return; }
    systemShare.getSharedData(want).then((data: systemShare.SharedData): void => {
      const records = data.getRecords();
      if (records.length > MAX_FILES) {
        this.services?.notice('transfer_file_limit');
        return;
      }
      const files: string[] = [];
      for (const record of records) {
        if (record.uri) { files.push(record.uri); }
      }
      if (files.length > 0 && files.length === records.length) {
        this.services?.share({ uris: files });
      } else if (records.length === 1 && typeof records[0].content === 'string') {
        this.services?.share({ text: records[0].content });
      } else {
        this.services?.notice('transfer_share_single');
      }
    }).catch((): void => this.services?.notice('transfer_share_single'));
  }
}

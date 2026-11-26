import { AbilityConstant, Configuration, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { systemShare } from '@kit.ShareKit';
import { registerRuntime, Runtime } from '../common/Runtime';
import { MAX_FILES } from '../model/Protocol';

export default class EntryAbility extends UIAbility {
  private services?: Runtime;

  onCreate(want: Want, _params: AbilityConstant.LaunchParam): void {
    this.services = registerRuntime(this.context);
    this.handleShare(want);
  }

  onNewWant(want: Want, _params: AbilityConstant.LaunchParam): void {
    this.handleShare(want);
  }

  onWindowStageCreate(stage: window.WindowStage): void {
    const mainWindow = stage.getMainWindowSync();
    stage.loadContent('pages/Index', (error): void => {
      if (error?.code) { return; }
      this.services?.restoreColorMode();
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
  onWindowStageDestroy(): void { this.services?.observeSystemBars(); }
  onDestroy(): void { this.services?.setForeground(false); }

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

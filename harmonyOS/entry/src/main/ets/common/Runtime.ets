import { common, ConfigurationConstant, wantAgent } from '@kit.AbilityKit';
import { display } from '@kit.ArkUI';
import { util } from '@kit.ArkTS';
import { preferences } from '@kit.ArkData';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { BusinessError, deviceInfo, pasteboard } from '@kit.BasicServicesKit';
import { fileIo as fs, fileUri, picker } from '@kit.CoreFileKit';
import { i18n, intl } from '@kit.LocalizationKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { DeviceInfo, MAX_FILES, Offer, Peer, Phase, PORT, ReceivedFile, Transfer, utf8 } from '../model/Protocol';
import { ClipboardChannel, ClipboardResult } from '../network/ClipboardChannel';
import { Discovery } from '../network/Discovery';
import { FileTransfer } from '../network/FileTransfer';
import { HttpServer } from '../network/Http';

export interface SharedItem {
  uris?: string[];
  text?: string;
}

export interface Snapshot {
  alias: string;
  clipboard: boolean;
  explained: boolean;
  preview: string;
  flash: boolean;
  peers: Peer[];
  offer?: Offer;
  transfer?: Transfer;
  recent: ReceivedFile[];
  shared?: SharedItem;
  language: string;
  darkMode: boolean;
  notice: string;
  autoSave: boolean;
  choosingAutoSave: boolean;
  lastSaved: string;
}

const EMPTY: Snapshot = {
  alias: 'Arcus', clipboard: false, explained: false, preview: '', flash: false,
  peers: [], recent: [], language: 'default', darkMode: false, notice: '', autoSave: false, choosingAutoSave: false, lastSaved: ''
};

export class Runtime {
  private readonly context: common.UIAbilityContext;
  private readonly preferences: preferences.Preferences;
  private readonly fingerprint: string;
  private readonly discovery: Discovery;
  private readonly files: FileTransfer;
  private readonly http: HttpServer;
  private readonly clipboard: ClipboardChannel;
  private state: Snapshot;
  private autoSaveUri: string;
  private readonly saving: Set<string> = new Set();
  private clearSaved: number = -1;
  private preferredColorMode: string;
  private listener?: (value: Snapshot) => void;
  private systemBars?: (dark: boolean) => void;
  private foreground: boolean = false;
  private desiredForeground: boolean = false;
  private lifecycle: Promise<void> = Promise.resolve();
  private tick: number = -1;
  private clearProgress: number = -1;
  private flash: number = -1;
  private debounce: number = -1;
  private backgroundTask: boolean = false;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
    this.preferences = preferences.getPreferencesSync(context, { name: 'arcus' });
    this.autoSaveUri = this.preferences.getSync('autoSaveUri', '') as string;
    const colorMode = this.preferences.getSync('colorMode', '');
    this.preferredColorMode = colorMode === 'dark' || colorMode === 'light' ? colorMode : '';
    const storedFingerprint = this.preferences.getSync('fingerprint', '') as string;
    this.fingerprint = storedFingerprint !== '' ? storedFingerprint : util.generateRandomUUID();
    if (storedFingerprint === '') { this.set('fingerprint', this.fingerprint); }
    this.state = {
      alias: this.preferences.getSync('alias', deviceInfo.marketName || 'Huawei') as string,
      clipboard: this.preferences.getSync('clipboard', false) as boolean,
      explained: this.preferences.getSync('explained', false) as boolean,
      preview: '', flash: false, peers: [], recent: [], notice: '',
      autoSave: this.autoSaveUri !== '' && this.preferences.getSync('autoSaveEnabled', true) === true,
      choosingAutoSave: false, lastSaved: '',
      language: this.preferences.getSync('language', 'default') as string,
      darkMode: context.config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK
    };
    this.clipboard = new ClipboardChannel((): DeviceInfo => this.identity(), async (value: string): Promise<void> => {
      if (!this.foreground || !this.state.clipboard) { return; }
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, value);
      try {
        await pasteboard.getSystemPasteboard().setData(data);
        this.state.preview = value.slice(0, 140);
        this.state.flash = true;
        clearTimeout(this.flash);
        this.flash = setTimeout((): void => {
          this.state.flash = false;
          this.publish();
        }, 450);
        this.publish();
      } catch (_) { this.notice('clipboard_unavailable'); }
    });
    this.clipboard.setEnabled(this.state.clipboard);
    this.discovery = new Discovery((): DeviceInfo => this.identity(), (devices: Peer[]): void => {
      this.state.peers = devices;
      this.clipboard.update(devices);
      this.publish();
    });
    this.files = new FileTransfer(context.filesDir + '/ArcusReceived', {
      identity: (): DeviceInfo => this.identity(),
      discovered: (info: DeviceInfo, host: string): void => this.discovery.remember(info, host),
      approval: (offer?: Offer): void => { this.state.offer = offer; this.publish(); },
      progress: (progress: Transfer): void => this.progress(progress),
      autoSaveDirectory: (): string => this.state.autoSave ? this.autoSaveUri : '',
      received: (file: ReceivedFile, autoSaveDirectory: string): void => {
        if (autoSaveDirectory !== '') { void this.saveAutomatically(file, autoSaveDirectory); }
        else { this.addRecent(file); }
      },
      running: (running: boolean): Promise<void> => this.continuousTask(running),
      idle: (): void => this.stopInBackground(),
      foreground: (): boolean => this.foreground,
      batchName: (count: number): string => this.string('transfer_batch_name', String(count))
    }, context.filesDir + '/Received');
    this.state.recent = this.files.listReceived();
    this.http = new HttpServer((request, stream): Promise<void> => this.files.handle(request, stream));
  }

  static initial(): Snapshot { return EMPTY; }

  observe(listener?: (value: Snapshot) => void): void {
    this.listener = listener;
    this.publish();
  }

  private publish(): void {
    const s = this.state;
    this.listener?.({
      alias: s.alias, clipboard: s.clipboard, explained: s.explained, preview: s.preview, flash: s.flash,
      peers: s.peers, offer: s.offer, transfer: s.transfer, recent: s.recent, shared: s.shared,
      language: s.language, darkMode: s.darkMode, notice: s.notice,
      autoSave: s.autoSave, choosingAutoSave: s.choosingAutoSave, lastSaved: s.lastSaved
    });
  }

  private set(key: string, value: string | boolean): void {
    this.preferences.putSync(key, value);
    this.preferences.flush().catch((): void => {});
  }

  private readonly formFactor: string = this.screenFormFactor();

  private screenFormFactor(): string {
    if (deviceInfo.deviceType === 'tablet') { return 'tablet'; }
    if (deviceInfo.deviceType === '2in1') { return 'laptop'; }
    try {
      if (deviceInfo.deviceType === 'phone' && !display.isFoldable()) {
        const screen = display.getDefaultDisplaySync();
        const shorter = Math.min(screen.width, screen.height);
        const longer = Math.max(screen.width, screen.height);
        if (longer > 0 && shorter / longer >= 0.55) { return 'widephone'; }
      }
    } catch (_) {}
    return 'phone';
  }

  private identity(): DeviceInfo {
    return {
      alias: this.state.alias, version: '2.0', deviceModel: deviceInfo.marketName, deviceType: 'mobile',
      arcusFormFactor: this.formFactor,
      fingerprint: this.fingerprint, port: PORT, protocol: 'http', download: false
    };
  }

  setForeground(value: boolean): void {
    this.desiredForeground = value;
    if (!value) {
      this.foreground = false;
      this.files.onBackground();
      clearTimeout(this.debounce);
    }
    this.enqueueLifecycle(async (): Promise<void> => {
      if (value !== this.desiredForeground) { return; }
      if (value) {
        this.foreground = true;
        try { await this.http.start(PORT); } catch (_) { this.notice('device_network_issue'); }
        try { await this.clipboard.start(); } catch (_) { this.notice('clipboard_unavailable'); }
        try { await this.discovery.start(); } catch (_) { this.notice('device_network_issue'); }
        clearInterval(this.tick);
        this.tick = setInterval((): void => {
          if (!this.desiredForeground) { return; }
          this.discovery.tick();
          this.discovery.start().catch((): void => {});
        }, 1000);
      } else {
        clearInterval(this.tick);
        await this.discovery.stop();
        await this.clipboard.stop();
        if (!this.files.active) { await this.http.stop(); }
      }
    });
  }

  private enqueueLifecycle(work: () => Promise<void>): void {
    this.lifecycle = this.lifecycle.then(work).catch((): void => this.notice('device_network_issue'));
  }

  private stopInBackground(): void {
    if (this.desiredForeground) { return; }
    // A completed request still needs to send its response and close its TCP connection.
    this.enqueueLifecycle(async (): Promise<void> => {
      if (!this.desiredForeground && !this.files.active) { await this.http.stop(); }
    });
  }

  private async continuousTask(running: boolean): Promise<void> {
    if (running && !this.backgroundTask) {
      try {
        const agent = await wantAgent.getWantAgent({
          wants: [{ bundleName: this.context.abilityInfo.bundleName, abilityName: this.context.abilityInfo.name }],
          actionType: wantAgent.OperationType.START_ABILITY,
          requestCode: 1,
          actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
        });
        await backgroundTaskManager.startBackgroundRunning(this.context, backgroundTaskManager.BackgroundMode.DATA_TRANSFER,
          agent);
        this.backgroundTask = true;
      } catch (_) {}
    } else if (!running) {
      if (this.backgroundTask) {
        this.backgroundTask = false;
        await backgroundTaskManager.stopBackgroundRunning(this.context).catch((): void => {});
      }
    }
  }

  setAlias(raw: string): void {
    const value = raw.trim().slice(0, 64);
    if (value.length === 0 || utf8(value).length > 256) { return; }
    this.state.alias = value;
    this.set('alias', value);
    this.publish();
    this.discovery.announce().catch((): void => {});
  }

  setLanguage(value: string): void {
    if (value === this.state.language) { return; }
    try {
      i18n.System.setAppPreferredLanguage(value);
      if (value === 'default') {
        // Refresh this window as well as clearing the persistent language override.
        this.context.getApplicationContext().setLanguage(i18n.System.getSystemLanguage());
      }
      this.state.language = value;
      this.set('language', value);
      this.publish();
    } catch (_) { this.notice('settings_language_error'); }
  }

  restoreColorMode(): void {
    if (this.preferredColorMode !== '') {
      this.applyColorMode(this.preferredColorMode === 'dark');
    }
  }

  observeSystemBars(listener?: (dark: boolean) => void): void {
    this.systemBars = listener;
    listener?.(this.state.darkMode);
  }

  systemColorModeChanged(mode: ConfigurationConstant.ColorMode | undefined): void {
    if (this.preferredColorMode !== '' || mode === undefined) { return; }
    const dark = mode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    if (dark === this.state.darkMode) { return; }
    this.state.darkMode = dark;
    this.systemBars?.(dark);
    this.publish();
  }

  setDarkMode(dark: boolean): void {
    if (!this.applyColorMode(dark)) { return; }
    this.preferredColorMode = dark ? 'dark' : 'light';
    this.set('colorMode', this.preferredColorMode);
  }

  private applyColorMode(dark: boolean): boolean {
    try {
      this.context.getApplicationContext().setColorMode(dark ?
        ConfigurationConstant.ColorMode.COLOR_MODE_DARK : ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT);
      this.state.darkMode = dark;
      this.systemBars?.(dark);
      this.publish();
      return true;
    } catch (_) {
      this.notice('settings_theme_error');
      return false;
    }
  }

  notice(key: string): void { this.state.notice = key; this.publish(); }

  string(key: string, ...values: string[]): string {
    return this.context.resourceManager.getStringByNameSync(key, ...values);
  }

  size(bytes: number): string {
    const locale = i18n.System.getAppPreferredLanguage();
    const language = locale.startsWith('zh') ? 'zh-CN' : locale.startsWith('es') ? 'es' : 'en';
    let divisor = 1;
    let unit = 'byte';
    if (bytes >= 1000000000) { divisor = 1000000000; unit = 'gigabyte'; }
    else if (bytes >= 1000000) { divisor = 1000000; unit = 'megabyte'; }
    else if (bytes >= 1000) { divisor = 1000; unit = 'kilobyte'; }
    const options: intl.NumberOptions = {
      style: 'unit', unit, unitDisplay: 'short', maximumFractionDigits: 1
    };
    return new intl.NumberFormat(language, options).format(bytes / divisor);
  }

  setClipboard(value: boolean): void {
    this.state.clipboard = value;
    if (value) {
      this.state.explained = true;
      this.set('explained', true);
    }
    this.set('clipboard', value);
    this.clipboard.setEnabled(value);
    if (!value) { clearTimeout(this.debounce); }
    this.publish();
  }

  async paste(target?: string): Promise<void> {
    if (!this.state.clipboard) { return; }
    try {
      const data = await pasteboard.getSystemPasteboard().getData();
      const content = data.getPrimaryText();
      if (typeof content !== 'string') { this.notice('clipboard_empty'); return; }
      this.sendText(content, target);
    } catch (_) { this.notice('clipboard_unavailable'); }
  }

  private sendText(content: string, target?: string, shared?: SharedItem): void {
    if (!this.state.clipboard) { this.notice('clipboard_unavailable'); return; }
    clearTimeout(this.debounce);
    this.debounce = setTimeout(async (): Promise<void> => {
      if (shared && this.state.shared !== shared) { return; }
      try {
        const result = await this.clipboard.send(content, target);
        if (result === ClipboardResult.Unavailable) {
          this.notice('clipboard_no_mac');
          return;
        }
        if (shared && this.state.shared === shared) { this.share(); }
        if (result === ClipboardResult.Truncated) { this.notice('clipboard_truncated'); }
      } catch (_) { this.notice('clipboard_unavailable'); }
    }, 300);
  }

  share(item?: SharedItem): void { this.state.shared = item; this.publish(); }

  chooseShared(device: Peer): void {
    const item = this.state.shared;
    if (item?.uris) { this.send(item.uris, device, item); }
    else if (item?.text !== undefined) { this.sendText(item.text, device.info.fingerprint, item); }
  }

  async chooseFile(peer: Peer): Promise<void> {
    try {
      const selection = new picker.DocumentSelectOptions();
      selection.maxSelectNumber = MAX_FILES;
      const result = await new picker.DocumentViewPicker(this.context).select(selection);
      if (result.length > 0) { this.send(result, peer); }
    } catch (_) { this.notice('transfer_failed'); }
  }

  private send(uris: string[], peer: Peer, shared?: SharedItem): void {
    if (this.files.active) { this.notice('transfer_busy'); return; }
    if (uris.length > MAX_FILES) { this.notice('transfer_file_limit'); return; }
    this.files.send(uris, peer).then((complete: boolean): void => {
      if (complete && shared && this.state.shared === shared) { this.share(); }
    }).catch((): void => this.notice('transfer_failed'));
  }

  decide(id: string, accept: boolean): void { this.files.decide(id, accept); }
  cancel(id: string): void { this.files.cancel(id); }

  private progress(progress: Transfer): void {
    const update: Transfer = {
      id: progress.id, peer: progress.peer, name: progress.name, total: progress.total,
      bytes: progress.bytes, phase: progress.phase, started: progress.started
    };
    this.state.transfer = update;
    clearTimeout(this.clearProgress);
    if (update.phase !== Phase.Waiting && update.phase !== Phase.Running) {
      this.clearProgress = setTimeout((): void => {
        if (this.state.transfer?.id === update.id) { this.state.transfer = undefined; this.publish(); }
      }, 3000);
    }
    this.publish();
  }

  async setAutoSave(enabled: boolean): Promise<void> {
    if (this.state.choosingAutoSave || enabled === this.state.autoSave) { return; }
    if (!enabled || this.autoSaveUri !== '') {
      this.updateAutoSave(enabled);
      return;
    }

    this.state.choosingAutoSave = true;
    this.publish();
    try {
      const options = new picker.DocumentSaveOptions();
      options.pickerMode = picker.DocumentPickerMode.DOWNLOAD;
      const result = await new picker.DocumentViewPicker(this.context).save(options);
      const uri = result[0] ?? '';
      if (uri === '' || !await fs.access(new fileUri.FileUri(uri).path)) {
        throw new Error('Downloads unavailable');
      }
      this.autoSaveUri = uri;
      this.set('autoSaveUri', uri);
      this.state.choosingAutoSave = false;
      this.updateAutoSave(true);
      return;
    } catch (_) {
      this.state.notice = 'settings_auto_save_error';
    }
    this.state.choosingAutoSave = false;
    this.publish();
  }

  private updateAutoSave(enabled: boolean): void {
    this.state.autoSave = enabled;
    this.set('autoSaveEnabled', enabled);
    if (this.state.notice === 'settings_auto_save_error' || this.state.notice === 'transfer_auto_save_failed') {
      this.state.notice = '';
    }
    this.publish();
  }

  private addRecent(file: ReceivedFile): void {
    this.state.recent = [file, ...this.state.recent];
    this.publish();
  }

  private async saveAutomatically(file: ReceivedFile, uri: string): Promise<void> {
    const dot = file.name.lastIndexOf('.');
    const base = dot > 0 ? file.name.slice(0, dot) : file.name;
    const ext = dot > 0 ? file.name.slice(dot) : '';
    let staging = '';
    let directory = '';
    let moveError = 0;
    try {
      directory = new fileUri.FileUri(uri).path;
      if (directory === '') { throw new Error('Invalid downloads directory'); }
      staging = directory + '/.arcus-' + util.generateRandomUUID() + '.part';
      await fs.copyFile(file.path, staging);
      for (let number = 0; number < 10000; number++) {
        const name = number === 0 ? file.name : base + ' (' + number + ')' + ext;
        try {
          await fs.moveFile(staging, directory + '/' + name, 1);
        } catch (error) {
          const code = (error as BusinessError).code;
          if (code === 13900015) { continue; }
          moveError = code;
          throw new Error('Could not publish the downloaded file');
        }
        staging = '';
        await this.saved(file, name);
        return;
      }
      throw new Error('No available download name');
    } catch (error) {
      const code = moveError || (error as BusinessError).code;
      if (this.autoSaveUri === uri && (code === 13900012 || code === 13900013 || directory === '' ||
        !await fs.access(directory).catch((): boolean => false))) {
        this.autoSaveUri = '';
        this.set('autoSaveUri', '');
        this.updateAutoSave(false);
      }
      this.addRecent(file);
      this.notice('transfer_auto_save_failed');
    } finally {
      if (staging !== '') {
        try { await fs.unlink(staging); } catch (_) {}
      }
    }
  }

  async exportFile(file: ReceivedFile): Promise<void> {
    if (this.saving.size !== 0 || !this.isPending(file)) { return; }
    this.saving.add(file.id);
    try {
      const options = new picker.DocumentSaveOptions();
      options.newFileNames = [file.name];
      const result = await new picker.DocumentViewPicker(this.context).save(options);
      if (result.length === 0) { return; }
      await this.copy(file.path, result[0]);
      await this.saved(file, new fileUri.FileUri(result[0]).name || file.name);
    } catch (_) { this.notice('transfer_failed'); }
    finally { this.saving.delete(file.id); }
  }

  async exportGallery(file: ReceivedFile): Promise<void> {
    if (this.saving.size !== 0 || !this.isPending(file)) { return; }
    this.saving.add(file.id);
    try {
      const helper = photoAccessHelper.getPhotoAccessHelper(this.context);
      const type = file.type.startsWith('image/') ? photoAccessHelper.PhotoType.IMAGE : photoAccessHelper.PhotoType.VIDEO;
      const dot = file.name.lastIndexOf('.');
      const extension = dot > 0 ? file.name.slice(dot + 1) : (type === photoAccessHelper.PhotoType.IMAGE ? 'jpg' : 'mp4');
      const target = await helper.createAsset(type, extension);
      await this.copy(file.path, target);
      await this.saved(file, file.name);
    } catch (_) { this.notice('transfer_failed'); }
    finally { this.saving.delete(file.id); }
  }

  private isPending(file: ReceivedFile): boolean {
    return this.state.recent.some((entry: ReceivedFile): boolean => entry.id === file.id);
  }

  async deleteReceived(file: ReceivedFile): Promise<void> {
    if (this.saving.has(file.id) || !this.isPending(file)) { return; }
    this.saving.add(file.id);
    try {
      await this.removeReceived(file);
      this.publish();
    } catch (_) {
      this.notice('transfer_delete_failed');
    } finally {
      this.saving.delete(file.id);
    }
  }

  private async removeReceived(file: ReceivedFile): Promise<void> {
    await fs.unlink(file.path);
    this.state.recent = this.state.recent.filter((entry: ReceivedFile): boolean => entry.id !== file.id);
  }

  private async saved(file: ReceivedFile, name: string): Promise<void> {
    await this.removeReceived(file);
    this.state.lastSaved = name;
    clearTimeout(this.clearSaved);
    this.clearSaved = setTimeout((): void => {
      this.state.lastSaved = '';
      this.publish();
    }, 5000);
    this.publish();
  }

  private async copy(source: string, destination: string): Promise<void> {
    const target = fs.openSync(destination, fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
    try { await fs.copyFile(source, target.fd); }
    finally { fs.closeSync(target); }
  }
}

let current: Runtime | undefined;

export function registerRuntime(context: common.UIAbilityContext): Runtime {
  current = new Runtime(context);
  return current;
}

export function runtime(): Runtime | undefined { return current; }

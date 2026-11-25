import { common, wantAgent } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { preferences } from '@kit.ArkData';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { deviceInfo, pasteboard } from '@kit.BasicServicesKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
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
  notice: string;
}

const EMPTY: Snapshot = {
  alias: 'Arcus', clipboard: false, explained: false, preview: '', flash: false,
  peers: [], recent: [], language: 'default', notice: ''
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
  private listener?: (value: Snapshot) => void;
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
    const storedFingerprint = this.preferences.getSync('fingerprint', '') as string;
    this.fingerprint = storedFingerprint !== '' ? storedFingerprint : util.generateRandomUUID();
    if (storedFingerprint === '') { this.set('fingerprint', this.fingerprint); }
    this.state = {
      alias: this.preferences.getSync('alias', deviceInfo.marketName || 'Huawei') as string,
      clipboard: this.preferences.getSync('clipboard', false) as boolean,
      explained: this.preferences.getSync('explained', false) as boolean,
      preview: '', flash: false, peers: [], recent: [], notice: '',
      language: this.preferences.getSync('language', 'default') as string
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
      received: (file: ReceivedFile): void => {
        this.state.recent = [file, ...this.state.recent];
        this.publish();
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
      language: s.language, notice: s.notice
    });
  }

  private set(key: string, value: string | boolean): void {
    this.preferences.putSync(key, value);
    this.preferences.flush().catch((): void => {});
  }

  private identity(): DeviceInfo {
    return {
      alias: this.state.alias, version: '2.0', deviceModel: deviceInfo.marketName, deviceType: 'mobile',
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
    try {
      i18n.System.setAppPreferredLanguage(value);
      this.state.language = value;
      this.set('language', value);
      this.publish();
    } catch (_) { this.notice('settings_language_error'); }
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

  async exportFile(file: ReceivedFile): Promise<void> {
    try {
      const options = new picker.DocumentSaveOptions();
      options.newFileNames = [file.name];
      const result = await new picker.DocumentViewPicker(this.context).save(options);
      if (result.length === 0) { return; }
      await this.copy(file.path, result[0]);
      this.notice('transfer_exported');
    } catch (_) { this.notice('transfer_failed'); }
  }

  async exportGallery(file: ReceivedFile): Promise<void> {
    try {
      const helper = photoAccessHelper.getPhotoAccessHelper(this.context);
      const type = file.type.startsWith('image/') ? photoAccessHelper.PhotoType.IMAGE : photoAccessHelper.PhotoType.VIDEO;
      const dot = file.name.lastIndexOf('.');
      const extension = dot > 0 ? file.name.slice(dot + 1) : (type === photoAccessHelper.PhotoType.IMAGE ? 'jpg' : 'mp4');
      const target = await helper.createAsset(type, extension);
      await this.copy(file.path, target);
      this.notice('transfer_exported');
    } catch (_) { this.notice('transfer_failed'); }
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

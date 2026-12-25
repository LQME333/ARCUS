import { CHAT, LAN_ONLY } from './Edition';
import { WEB_FILE_LOST, WebConnection, WebMessage } from './WebConnection';
import { read as readWebFile, write as writeWebFile } from '../workers/FileIO';
import { bundleManager, common, ConfigurationConstant, Want, wantAgent, wantConstant } from '@kit.AbilityKit';
import lazy { updateManager } from '@kit.StoreKit';
import { latestRelease, newer, Release, UPDATE_INTERVAL, UpdateCheck } from './Updates';
import { display, window } from '@kit.ArkUI';
import { util } from '@kit.ArkTS';
import { preferences } from '@kit.ArkData';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { BusinessError, deviceInfo, pasteboard } from '@kit.BasicServicesKit';
import { notificationManager } from '@kit.NotificationKit';
import lazy { pushService } from '@kit.PushKit';
import { fileIo as fs, fileShare, fileUri, picker } from '@kit.CoreFileKit';
import lazy { filePreview } from '@kit.PreviewKit';
import { i18n, intl } from '@kit.LocalizationKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { image } from '@kit.ImageKit';
import { privacyManager } from '@kit.AppGalleryKit';
import { DeviceInfo, FileInfo, HttpError, MAX_FILES, Offer, Peer, Phase, PORT, ReceivedFile, ROOT, Transfer, text, utf8,
  ipv4, readDevice, safeName, validName } from '../model/Protocol';
import { ClipboardChannel, ClipboardResult } from '../network/ClipboardChannel';
import { Discovery } from '../network/Discovery';
import { LocalizedStrings } from './LocalizedStrings';
import { FileTransfer, mimeType } from '../network/FileTransfer';
import { HttpClient, HttpServer, HttpStream, Request } from '../network/Http';
import { CHAT_ROUTE, CHAT_TEXT_LIMIT, ChatEnvelope, ChatRecord, ConversationStore, chatKind, shownKind, validChat,
  validRecordId } from './ConversationStore';

export interface PastedContent {
  uris: string[];
  text: string;
  failed?: boolean;
}

interface ChatContact {
  id: string;
  alias: string;
  // Remembered so the device keeps its icon while offline.
  deviceType?: string;
  formFactor?: string;
  model?: string;
}

interface PushPairing {
  peer: string;
  token: string;
}

/** What a conversation shows after sending files: a message key ('' when all went) and the files that did not go. */
interface SharedAttempt { item: SharedItem; peer: string; id: string; }

/** Invisible format characters (Unicode "Cf"): the web service refuses them, also the joiners inside some emoji. */
const INVISIBLE: RegExp = new RegExp('[\\u00ad\\u0600-\\u0605\\u061c\\u06dd\\u070f\\u0890\\u0891\\u08e2\\u180e\\u200b-\\u200f' +
  '\\u202a-\\u202e\\u2060-\\u2064\\u2066-\\u206f\\ufeff\\ufff9-\\ufffb\\u{110bd}\\u{110cd}\\u{13430}-\\u{1343f}' +
  '\\u{1bca0}-\\u{1bca3}\\u{1d173}-\\u{1d17a}\\u{e0001}\\u{e0020}-\\u{e007f}]', 'gu');

function webName(name: string): string {
  const clean = safeName(name.replace(INVISIBLE, ''));
  return clean.trim() === '' || clean === '.' || clean === '..' ? 'file' : clean;
}

export interface SendResult {
  error: string;
  unsent: string[];
}

export interface SharedItem {
  uris?: string[];
  text?: string;
}

interface SaveDestination {
  uri: string;
  subfolder: string;
  needsPermission: boolean;
}

export interface Snapshot {
  alias: string;
  clipboard: boolean;
  explained: boolean;
  /** The user agreed to the privacy policy on first launch; nothing starts on the network before that. */
  privacyAccepted: boolean;
  /** Show Arcus's own consent screen: the AppGallery hosted privacy pop-up is not available (debug builds, sideloads). */
  privacyPrompt: boolean;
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
  /** Grows with every notice, so the same message can be shown again. */
  noticeId: number;
  autoSave: boolean;
  receiveMinutes: number;
  receiveUntil: number;
  folderLabel: string;
  nativeFolderPicker: boolean;
  choosingAutoSave: boolean;
  lastSaved: string;
  desktopTray: boolean;
  keepReceivingOnClose: boolean;
  desktopReceiving: boolean;
  desktopPaused: boolean;
  windowPinAvailable: boolean;
  windowPinned: boolean;
  chatPeer?: Peer;
  chatRecords: ChatRecord[];
  chatContacts: Peer[];
  unreadChats: string[];
}

const EMPTY: Snapshot = {
  alias: 'Arcus', clipboard: false, explained: false, privacyAccepted: true, privacyPrompt: false, preview: '', flash: false,
  peers: [], recent: [], language: 'default', darkMode: false, notice: '', noticeId: 0, autoSave: false, receiveMinutes: 0, receiveUntil: 0, folderLabel: '', nativeFolderPicker: false, choosingAutoSave: false, lastSaved: '',
  desktopTray: false, keepReceivingOnClose: false, desktopReceiving: false, desktopPaused: false,
  windowPinAvailable: false, windowPinned: false, chatRecords: [], chatContacts: [], unreadChats: []
};

export class Runtime {
  private readonly context: common.UIAbilityContext;
  readonly emulator = deviceInfo.productModel === 'emulator';
  private lanTarget: string = '';
  private nextDirectCheck: number = 0;
  private mainWindow?: window.Window;
  private pinInProgress: boolean = false;
  readonly web: WebConnection;
  private webBusy: boolean = false;
  private lastWebSync: number = 0;
  private readonly preferences: preferences.Preferences;
  private readonly localizedStrings = new LocalizedStrings();
  private readonly fingerprint: string;
  private readonly discovery: Discovery;
  private readonly files: FileTransfer;
  private readonly http: HttpServer;
  private readonly clipboard: ClipboardChannel;
  private readonly conversations: ConversationStore;
  private chatContacts: ChatContact[] = [];
  private unreadChats: Set<string> = new Set<string>();
  private state: Snapshot;
  private autoSaveUri: string;
  private autoSaveSubfolder: string;
  private readonly saving: Set<string> = new Set();
  private clearSaved: number = -1;
  private preferredColorMode: string;
  private listener?: (value: Snapshot) => void;
  private desktopListener?: (value: Snapshot) => void;
  private systemBars?: (dark: boolean) => void;
  private foreground: boolean = false;
  private desiredForeground: boolean = false;
  private lifecycle: Promise<void> = Promise.resolve();
  private receiveTimer: number = -1;
  private tick: number = -1;
  private clearProgress: number = -1;
  private flash: number = -1;
  private debounce: number = -1;
  private noticeTimer: number = -1;
  private httpFailed: boolean = false;
  private sharingText: boolean = false;
  private backgroundTask: boolean = false;
  private backgroundFiles: number = 0;
  // HarmonyOS suspends background apps; a continuous task keeps Arcus reachable while a transfer runs
  // or while the user chose to keep receiving in the background.
  private transferRunning: boolean = false;
  /** HTTP port in use; it moves off 53317 when another app (often LocalSend) already holds it. */
  private httpPort: number = PORT;
  private receiveRunning: boolean = false;
  /** The device list last published (without lastSeen), so an unchanged list does not redraw every screen. */
  private shownPeers: string = '';

  constructor(context: common.UIAbilityContext) {
    this.context = context;
    this.preferences = preferences.getPreferencesSync(context, { name: 'arcus' });
    this.web = new WebConnection(this.preferences);
    this.conversations = new ConversationStore(context.filesDir + '/Conversations');
    try { this.chatContacts = JSON.parse(this.preferences.getSync('chatContacts', '[]') as string) as ChatContact[]; }
    catch (_) {}
    try {
      const unread = JSON.parse(this.preferences.getSync('unreadChats', '[]') as string) as string[];
      this.unreadChats = new Set<string>(unread);
    } catch (_) {}
    this.autoSaveUri = this.preferences.getSync('autoSaveUri', '') as string;
    this.autoSaveSubfolder = this.preferences.getSync('autoSaveSubfolder', '') as string;
    const colorMode = this.preferences.getSync('colorMode', '');
    this.preferredColorMode = colorMode === 'dark' || colorMode === 'light' ? colorMode : '';
    const storedFingerprint = this.preferences.getSync('fingerprint', '') as string;
    this.fingerprint = storedFingerprint !== '' ? storedFingerprint : util.generateRandomUUID();
    if (storedFingerprint === '') { this.set('fingerprint', this.fingerprint); }
    // The 7.0 phone emulator advertises FolderSelection but opens a file browser without directory confirmation.
    const emulatorFolderPickerUnavailable = deviceInfo.deviceType === 'phone' &&
      deviceInfo.productModel === 'emulator' && deviceInfo.osFullName.startsWith('OpenHarmony-7.0.0.');
    this.state = {
      alias: this.preferences.getSync('alias', deviceInfo.marketName || 'Huawei') as string,
      clipboard: this.preferences.getSync('clipboard', false) as boolean,
      explained: this.preferences.getSync('explained', false) as boolean,
      privacyAccepted: this.preferences.getSync('privacyAccepted', false) === true,
      privacyPrompt: false,
      preview: '', flash: false, peers: [], recent: [], notice: '', noticeId: 0,
      autoSave: this.autoSaveUri !== '' && this.preferences.getSync('autoSaveEnabled', true) === true,
      // The AppGallery edition cannot keep access to folders chosen with the picker (see entry/hvigorfile.ts).
      nativeFolderPicker: !LAN_ONLY && !emulatorFolderPickerUnavailable &&
        canIUse('SystemCapability.FileManagement.UserFileService.FolderSelection') &&
        (deviceInfo.sdkApiVersion >= 26 || deviceInfo.deviceType === 'tablet' || deviceInfo.deviceType === '2in1'),
      receiveMinutes: 0, receiveUntil: 0, folderLabel: this.preferences.getSync('autoSaveFolderLabel', '') as string, choosingAutoSave: false, lastSaved: '',
      desktopTray: false, keepReceivingOnClose: this.preferences.getSync('keepReceivingOnClose', false) === true,
      desktopReceiving: false, desktopPaused: false,
      windowPinAvailable: false, windowPinned: false,
      chatRecords: [], chatContacts: [], unreadChats: [],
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
      if (this.foreground) { this.clipboard.update(devices); }
      // Discovery reports every second; the screens only change when a device appears, leaves or changes.
      const shown = devices.map((peer: Peer): string => JSON.stringify(peer.info) + '|' + peer.host + '|' + peer.online)
        .join('\n');
      if (shown === this.shownPeers) { return; }
      this.shownPeers = shown;
      this.publish();
    });
    this.files = new FileTransfer(context.filesDir + '/ArcusReceived', {
      identity: (): DeviceInfo => this.identity(),
      discovered: (info: DeviceInfo, host: string): void => this.discovery.remember(info, host),
      approval: (offer?: Offer): void => { this.state.offer = offer; this.publish(); },
      progress: (progress: Transfer): void => this.progress(progress),
      autoSaveDirectory: (): string => this.state.autoSave ? this.saveDestination() : '',
      received: (file: ReceivedFile, autoSaveDirectory: string): void => {
        this.notifyReceivedFile(file);
        if (autoSaveDirectory === '') { this.addRecent(file); }
        else { void this.saveAutomatically(file, JSON.parse(autoSaveDirectory) as SaveDestination); }
      },
      chatAttachment: (path: string, file: FileInfo, peer: string): Promise<void> =>
        this.archiveChatFile(peer, path, file, false),
      running: (running: boolean): Promise<void> => { this.transferRunning = running; return this.syncContinuousTask(); },
      idle: (): void => this.stopInBackground(),
      foreground: (): boolean => this.foreground || this.receiveInBackground(),
      batchName: (count: number): string => this.string('transfer_batch_name', String(count))
    }, context.filesDir + '/Received');
    this.state.recent = this.files.listReceived();
    this.cleanPasted();
    this.http = new HttpServer((request, stream): Promise<void> => {
      // HDC forwards connections from the host Mac to the emulator over loopback.
      if (this.emulator && request.host === '127.0.0.1') { request.host = '10.0.2.2'; }
      if (request.route !== ROOT + CHAT_ROUTE) { return this.files.handle(request, stream); }
      if (!CHAT) { throw new HttpError(404); }
      return this.receiveChat(request, stream);
    });
  }

  static initial(): Snapshot { return EMPTY; }

  observe(listener?: (value: Snapshot) => void): void {
    this.listener = listener;
    this.publish();
  }

  observeDesktop(listener?: (value: Snapshot) => void): void {
    this.desktopListener = listener;
    this.publish();
  }

  private publish(): void {
    const s = this.state;
    const snapshot: Snapshot = {
      alias: s.alias, clipboard: s.clipboard, explained: s.explained, privacyAccepted: s.privacyAccepted,
      privacyPrompt: s.privacyPrompt,
      preview: s.preview, flash: s.flash,
      peers: [...s.peers,...this.web.peers], offer: s.offer, transfer: s.transfer, recent: s.recent, shared: s.shared,
      language: s.language, darkMode: s.darkMode, notice: s.notice, noticeId: s.noticeId,
      autoSave: s.autoSave, receiveMinutes: s.receiveMinutes, receiveUntil: s.receiveUntil, folderLabel: s.folderLabel,
      nativeFolderPicker: s.nativeFolderPicker, choosingAutoSave: s.choosingAutoSave, lastSaved: s.lastSaved,
      desktopTray: s.desktopTray, keepReceivingOnClose: s.keepReceivingOnClose,
      desktopReceiving: !this.desiredForeground && this.receiveInBackground(),
      desktopPaused: !this.desiredForeground && !this.receiveInBackground(),
      windowPinAvailable: s.windowPinAvailable, windowPinned: s.windowPinned,
      chatPeer: s.chatPeer, chatRecords: s.chatRecords, unreadChats: CHAT ? Array.from(this.unreadChats) : [],
      chatContacts: this.chatContacts.filter((contact: ChatContact): boolean =>
        CHAT && !contact.id.startsWith('web-') && !s.peers.some((peer: Peer): boolean => peer.info.fingerprint === contact.id))
        .map((contact: ChatContact): Peer => ({
          info: { alias: contact.alias, fingerprint: contact.id, version: '2.0', port: PORT,
            protocol: 'http', deviceType: contact.deviceType ?? '', arcusFormFactor: contact.formFactor,
            deviceModel: contact.model, download: false, arcusChat: true },
          host: '', lastSeen: 0, online: false
        }))
    };
    this.listener?.(snapshot);
    this.desktopListener?.(snapshot);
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
      alias: this.state.alias, version: '2.0', deviceModel: deviceInfo.marketName,
      deviceType: deviceInfo.deviceType === '2in1' ? 'desktop' : 'mobile',
      arcusFormFactor: this.formFactor,
      fingerprint: this.fingerprint, port: this.emulator ? 53319 : this.httpPort, protocol: 'http', download: false, arcusChat: true
    };
  }

  private timedReceiveActive(): boolean {
    return this.state.autoSave && (this.state.receiveUntil === -1 || Date.now() < this.state.receiveUntil);
  }

  desktopReceiveEnabled(): boolean {
    return this.state.desktopTray && this.state.keepReceivingOnClose;
  }

  private receiveInBackground(): boolean {
    return this.desktopReceiveEnabled() || this.timedReceiveActive();
  }

  setDesktopTrayAvailable(available: boolean): void {
    this.state.desktopTray = available;
    this.publish();
  }

  setKeepReceivingOnClose(enabled: boolean): void {
    if (!this.state.desktopTray || this.state.keepReceivingOnClose === enabled) { return; }
    this.state.keepReceivingOnClose = enabled;
    this.set('keepReceivingOnClose', enabled);
    if (!this.desiredForeground) { this.setForeground(false); }
    else { this.publish(); }
  }

  async copyPushPairing(): Promise<void> {
    if (LAN_ONLY) { return; }
    try {
      if (!await notificationManager.isNotificationEnabled()) {
        await notificationManager.requestEnableNotification(this.context);
      }
      if (!await notificationManager.isNotificationEnabled()) {
        this.notice('push_pairing_error');
        return;
      }
      const token = await pushService.getToken();
      if (token === '') {
        this.notice('push_pairing_error');
        return;
      }
      const pairing: PushPairing = { peer: this.fingerprint, token: token };
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, JSON.stringify(pairing));
      const property = data.getProperty();
      property.shareOption = pasteboard.ShareOption.LOCALDEVICE;
      data.setProperty(property);
      await pasteboard.getSystemPasteboard().setData(data);
      this.notice('push_pairing_copied');
    } catch (_) { this.notice('push_pairing_error'); }
  }

  startTimedReceive(minutes: number): void {
    if (!this.foreground || !this.state.autoSave) { return; }
    clearTimeout(this.receiveTimer);
    if (this.state.receiveUntil === 0) {
      // Ask while the window is visible. Receiving still works if the user declines.
      void this.requestChatNotifications();
    }
    this.state.receiveMinutes = minutes;
    this.state.receiveUntil = minutes === 0 ? -1 : Date.now() + minutes * 60000;
    if (minutes > 0) { this.receiveTimer = setTimeout((): void => this.endTimedReceive(), minutes * 60000); }
    this.publish();
  }

  endTimedReceive(): void {
    clearTimeout(this.receiveTimer);
    if (this.state.receiveUntil === 0) { return; }
    this.state.receiveMinutes = 0;
    this.state.receiveUntil = 0;
    this.publish();
    if (!this.desiredForeground) { this.setForeground(false); }
  }

  /**
   * First launch: the standard privacy pop-up of AppGallery's privacy hosting (the policy hosted in AppGallery
   * Connect). Where that service is not available, Arcus shows its own consent screen instead.
   */
  async checkPrivacy(): Promise<void> {
    if (this.state.privacyAccepted || this.privacyChecking) { return; }
    this.privacyChecking = true;
    try {
      const agreed = (results: privacyManager.AppPrivacyResult[]): boolean => results.some(
        (item: privacyManager.AppPrivacyResult): boolean => item.type === privacyManager.AppPrivacyType.PRIVACY_AGREEMENT &&
          item.result === privacyManager.AppPrivacyResultType.FULL_MODE_AGREED);
      if (agreed(privacyManager.getAppPrivacyResult())) { this.acceptPrivacy(); return; }
      const consent = await privacyManager.requestAppPrivacyConsent(this.context);
      if (agreed(consent.results)) { this.acceptPrivacy(); }
      else { this.declinePrivacy(); }
    } catch (_) {
      this.state.privacyPrompt = true;
      this.publish();
    } finally { this.privacyChecking = false; }
  }

  private privacyChecking: boolean = false;

  acceptPrivacy(): void {
    this.state.privacyAccepted = true;
    this.state.privacyPrompt = false;
    this.set('privacyAccepted', true);
    this.publish();
    this.setForeground(this.desiredForeground);
  }

  declinePrivacy(): void { this.context.terminateSelf().catch((): void => {}); }

  setForeground(value: boolean): void {
    this.desiredForeground = value;
    // Until the user agrees to the privacy policy, Arcus does not announce itself or listen on the network.
    if (value && !this.state.privacyAccepted) { return; }
    if (value) {
      this.backgroundFiles = 0;
      this.expireNotice();
    }
    let read = false;
    if (value && this.state.chatPeer) { read = this.markChatRead(this.state.chatPeer.info.fingerprint); }
    if (!value) {
      this.foreground = false;
      if (!this.receiveInBackground()) { this.files.onBackground(); }
      clearTimeout(this.debounce);
    }
    this.enqueueLifecycle(async (): Promise<void> => {
      if (value !== this.desiredForeground) { return; }
      if (value && this.state.receiveUntil !== 0 && !this.timedReceiveActive()) { this.endTimedReceive(); }
      if (value) {
        this.receiveRunning = false;
        await this.syncContinuousTask();
        this.foreground = true;
        this.httpFailed = false;
        try { await this.openHttp(true); } catch (_) { this.httpFailed = true; this.notice('device_network_issue'); }
        try { await this.clipboard.start(); }
        catch (_) { if (this.state.clipboard) { this.notice('clipboard_unavailable'); } }
        try { await this.discovery.start(); this.networkRecovered(); } catch (_) { this.notice('device_network_issue'); }
        this.startDiscoveryTick();
      } else {
        await this.clipboard.stop();
        if (this.receiveInBackground()) {
          this.receiveRunning = true;
          await this.syncContinuousTask();
          await this.openHttp(this.desktopReceiveEnabled());
          await this.discovery.start();
          this.startDiscoveryTick();
          return;
        }
        this.receiveRunning = false;
        await this.syncContinuousTask();
        clearInterval(this.tick);
        await this.discovery.stop();
        if (!this.files.active) { await this.http.stop(); }
      }
    });
    if (this.state.desktopTray || read) { this.publish(); }
  }

  async connectLanDevice(address: string): Promise<boolean> {
    const host = address.trim();
    if (!this.emulator || !ipv4(host) || host.startsWith('127.') || Number(host.split('.')[0]) >= 224 ||
      host.startsWith('0.')) { return false; }
    try {
      await this.discovery.connectHost(host);
      this.lanTarget = host;
      return true;
    } catch (_) { return false; }
  }

  private refreshEmulatorPeers(): void {
    if (!this.emulator || Date.now() < this.nextDirectCheck) { return; }
    this.nextDirectCheck = Date.now() + 8000;
    void this.discovery.connectHost('10.0.2.2').catch((): void => {});
    if (this.lanTarget !== '' && this.lanTarget !== '10.0.2.2') {
      void this.discovery.connectHost(this.lanTarget).catch((): void => {});
    }
  }

  private startDiscoveryTick(): void {
    clearInterval(this.tick);
    this.tick = setInterval((): void => {
      if (!this.desiredForeground && !this.receiveInBackground()) { return; }
      if(this.web.enrolled && Date.now() >= this.lastWebSync+this.web.syncDelay()){this.lastWebSync=Date.now();void this.syncWeb();}
      this.refreshEmulatorPeers();
      this.discovery.tick();
      this.discovery.start().then((): void => this.networkRecovered()).catch((): void => {});
    }, 1000);
  }

  private enqueueLifecycle(work: () => Promise<void>): void {
    this.lifecycle = this.lifecycle.then(work).catch((): void => this.notice('device_network_issue'));
  }

  private stopInBackground(): void {
    if (this.desiredForeground) { return; }
    // A completed request still needs to send its response and close its TCP connection.
    this.enqueueLifecycle(async (): Promise<void> => {
      if (!this.desiredForeground && !this.receiveInBackground() && !this.files.active) { await this.http.stop(); }
    });
  }

  /** Listens on the current port, or on 53317 and then 53319… when that port is taken. */
  private async openHttp(resume: boolean): Promise<void> {
    const ports: number[] = [this.httpPort];
    if (!this.emulator) {
      if (this.httpPort !== PORT) { ports.push(PORT); }
      for (let port = 53319; port <= 53339; port++) { if (port !== this.httpPort) { ports.push(port); } }
    }
    let failure: Error | undefined = undefined;
    for (const port of ports) {
      try {
        if (resume) { await this.http.resume(port); } else { await this.http.start(port); }
        if (port !== this.httpPort) {
          this.httpPort = port;
          if (port !== PORT) { this.notice('port_moved'); }
          this.discovery.announce().catch((): void => {});
        }
        return;
      } catch (error) { failure = error as Error; }
    }
    throw failure ?? new Error('listen');
  }

  private syncContinuousTask(): Promise<void> {
    return this.continuousTask(this.transferRunning || this.receiveRunning);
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

  setAlias(raw: string): boolean {
    const value = raw.trim().slice(0, 64);
    if (value.length === 0 || utf8(value).length > 256) { return false; }
    this.state.alias = value;
    this.set('alias', value);
    this.publish();
    this.discovery.announce().catch((): void => {});
    // Web devices show the new name too (same as the other apps).
    if (this.web.enrolled) { this.web.request('rename', { name: value }).catch((): void => {}); }
    return true;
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

  private readonly refreshWindowPin = (): void => {
    const mainWindow = this.mainWindow;
    if (!mainWindow) { return; }
    let available = false;
    try {
      available = deviceInfo.sdkApiVersion >= 22 ? mainWindow.isInFreeWindowMode() :
        mainWindow.getWindowStatus() === window.WindowStatusType.FLOATING;
    } catch (_) {}
    if (available !== this.state.windowPinAvailable) {
      this.state.windowPinAvailable = available;
      this.publish();
    }
  };

  bindMainWindow(mainWindow?: window.Window): void {
    const previous = this.mainWindow;
    if (previous) {
      try { previous.off('windowStatusChange', this.refreshWindowPin); } catch (_) {}
      if (deviceInfo.sdkApiVersion >= 22) {
        try { previous.off('freeWindowModeChange', this.refreshWindowPin); } catch (_) {}
      }
    }
    this.mainWindow = undefined;
    this.pinInProgress = false;
    this.state.windowPinAvailable = false;
    this.state.windowPinned = false;
    if (!mainWindow || (deviceInfo.deviceType !== '2in1' && deviceInfo.deviceType !== 'tablet')) { return; }
    this.mainWindow = mainWindow;
    try { mainWindow.on('windowStatusChange', this.refreshWindowPin); } catch (_) {}
    if (deviceInfo.sdkApiVersion >= 22) {
      try { mainWindow.on('freeWindowModeChange', this.refreshWindowPin); } catch (_) {}
    }
    this.refreshWindowPin();
  }

  async toggleWindowPin(): Promise<void> {
    const mainWindow = this.mainWindow;
    if (!mainWindow || !this.state.windowPinAvailable || this.pinInProgress) { return; }
    this.pinInProgress = true;
    const pinned = !this.state.windowPinned;
    try {
      await mainWindow.setWindowTopmost(pinned);
      if (this.mainWindow === mainWindow) {
        this.state.windowPinned = pinned;
        this.publish();
      }
    } catch (_) {
      if (this.mainWindow === mainWindow) {
        this.refreshWindowPin();
        this.notice('window_pin_error');
      }
    } finally {
      if (this.mainWindow === mainWindow) { this.pinInProgress = false; }
    }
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

  notice(key: string): void {
    this.state.notice = key;
    this.state.noticeId++;
    this.expireNotice();
    this.publish();
  }

  /** A notice goes away after being on screen for a while; the network one stays until the network is back. */
  private expireNotice(): void {
    clearTimeout(this.noticeTimer);
    if (this.state.notice === '' || this.state.notice === 'device_network_issue' || !this.desiredForeground) { return; }
    this.noticeTimer = setTimeout((): void => {
      if (!this.desiredForeground) { return; }
      this.state.notice = '';
      this.publish();
    }, 10000);
  }

  private networkRecovered(): void {
    if (this.state.notice !== 'device_network_issue' || this.httpFailed) { return; }
    this.state.notice = '';
    this.publish();
  }

  /** This Arcus's version, as the system installed it. */
  appVersion(): string {
    try { return bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT).versionName; }
    catch (_) { return ''; }
  }

  updatesEnabled(): boolean { return this.preferences.getSync('updates', true) as boolean; }

  setUpdatesEnabled(enabled: boolean): void { this.set('updates', enabled); }

  /**
   * Looks for a newer Arcus. The AppGallery edition asks AppGallery (StoreKit), which shows its own update dialog
   * and installs the update itself. Other builds ask GitHub at most once a day, or whenever Check now is tapped,
   * and return the release to offer; a skipped version is only offered again by Check now.
   */
  async checkUpdates(manual: boolean): Promise<UpdateCheck> {
    if (LAN_ONLY) {
      if (!manual) { return {}; }
      try {
        const result = await updateManager.checkAppUpdate(this.context);
        if (result.updateAvailable === updateManager.UpdateAvailableCode.LATER_VERSION_EXIST) {
          const shown = await updateManager.showUpdateDialog(this.context);
          return shown === updateManager.ShowUpdateResultCode.SHOW_DIALOG_FAILURE ? { message: 'update_failed' } : {};
        }
        return { message: 'update_none' };
      } catch (_) {
        return { message: 'update_failed' };
      }
    }
    if (!manual) {
      // Nothing goes out to the internet before the user agreed to the privacy policy.
      if (!this.updatesEnabled() || !this.state.privacyAccepted) { return {}; }
      const last = this.preferences.getSync('updateChecked', 0) as number;
      if (Date.now() - last < UPDATE_INTERVAL) { return {}; }
    }
    try {
      const release = await latestRelease();
      this.preferences.putSync('updateChecked', Date.now());
      this.preferences.flush().catch((): void => {});
      const current = this.appVersion();
      // Without our own version every release would look newer: offer nothing rather than the same version.
      if (current === '') { return manual ? { message: 'update_failed' } : {}; }
      if (!newer(release.version, current)) { return manual ? { message: 'update_none' } : {}; }
      if (!manual && this.preferences.getSync('skipVersion', '') === release.version) { return {}; }
      return { release: release };
    } catch (_) {
      return manual ? { message: 'update_failed' } : {};
    }
  }

  skipUpdate(version: string): void { this.set('skipVersion', version); }

  /** Opens the release page in the browser, where the new HAP can be downloaded; false when no browser opened. */
  async openUpdate(release: Release): Promise<boolean> {
    if (!release.page.startsWith('https://github.com/')) { return false; }
    const want: Want = { action: 'ohos.want.action.viewData', entities: ['entity.system.browsable'], uri: release.page };
    try {
      await this.context.startAbility(want);
      return true;
    } catch (_) { return false; }
  }

  string(key: string, ...values: string[]): string {
    return this.localizedStrings.get(this.context.resourceManager, this.locale(), key, ...values);
  }

  locale(): string {
    switch (this.state.language) {
      case 'en': return 'en-US';
      case 'es': return 'es-ES';
      case 'zh-Hans': return 'zh-CN';
      default: return i18n.System.getSystemLanguage();
    }
  }

  size(bytes: number): string {
    const locale = this.locale();
    const language = locale.startsWith('zh') ? 'zh-CN' : locale.startsWith('es') ? 'es' : 'en';
    let divisor = 1;
    let unit = 'byte';
    if (bytes >= 1000000000) { divisor = 1000000000; unit = 'gigabyte'; }
    else if (bytes >= 1000000) { divisor = 1000000; unit = 'megabyte'; }
    else if (bytes >= 1000) { divisor = 1000; unit = 'kilobyte'; }
    // Sizes are drawn for every file in a conversation; building an ICU formatter each time is slow.
    const key = language + '|' + unit;
    let format = this.sizeFormats.get(key);
    if (!format) {
      const options: intl.NumberOptions = {
        style: 'unit', unit, unitDisplay: 'short', maximumFractionDigits: 1
      };
      format = new intl.NumberFormat(language, options);
      this.sizeFormats.set(key, format);
    }
    return format.format(bytes / divisor);
  }

  private readonly sizeFormats: Map<string, intl.NumberFormat> = new Map<string, intl.NumberFormat>();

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

  private sendText(content: string, target?: string): void {
    if (!this.state.clipboard) { this.notice('clipboard_unavailable'); return; }
    clearTimeout(this.debounce);
    this.debounce = setTimeout(async (): Promise<void> => {
      try {
        const result = await this.clipboard.send(content, target);
        if (result === ClipboardResult.Unavailable) {
          this.notice(CHAT ? 'clipboard_no_mac' : 'clipboard_no_device');
          return;
        }
        if (result === ClipboardResult.Truncated) { this.notice('clipboard_truncated'); }
      } catch (_) { this.notice('clipboard_unavailable'); }
    }, 300);
  }

  share(item?: SharedItem): void { this.state.shared = item; this.publish(); }

  chooseShared(shown: Peer): void {
    const item = this.state.shared;
    // The row may have been drawn before the device got another address.
    const device = [...this.state.peers, ...this.web.peers].find((candidate: Peer): boolean =>
      candidate.info.fingerprint === shown.info.fingerprint) ?? shown;
    if (item?.uris) { this.send(item.uris, device, item); }
    else if (item?.text !== undefined) { void this.shareText(item, item.text, device); }
  }

  /**
   * Text shared from another app: to the device's clipboard while both sync it, otherwise as a message in its
   * conversation (clipboard sync is off by default, and web devices do not have it).
   */
  private sharedAttempt?: SharedAttempt;

  private async shareText(item: SharedItem, content: string, device: Peer): Promise<void> {
    if (this.sharingText) { return; }
    this.sharingText = true;
    const id = device.info.fingerprint;
    try {
      const result = this.state.clipboard ? await this.clipboard.send(content, id) : ClipboardResult.Unavailable;
      if (result !== ClipboardResult.Unavailable) {
        if (this.state.shared === item) { this.share(); }
        if (result === ClipboardResult.Truncated) { this.notice('clipboard_truncated'); }
        return;
      }
      if (!CHAT) { this.notice('clipboard_share_text'); return; }
      if (device.info.arcusChat !== true) { this.notice('chat_text_unavailable'); return; }
      if (utf8(content.trim()).length > CHAT_TEXT_LIMIT) { this.notice('chat_too_long'); return; }
      if (this.sharedAttempt?.item !== item || this.sharedAttempt.peer !== id) {
        this.sharedAttempt = { item: item, peer: id, id: util.generateRandomUUID() };
      }
      if (!await this.sendChat(id, content, this.sharedAttempt.id)) { this.notice('chat_send_error'); return; }
      if (this.state.shared === item) {
        this.share();
        this.openChat(device);
      }
    } catch (_) { this.notice('chat_send_error'); }
    finally { this.sharingText = false; }
  }

  async enrollWeb(base: string,key: string): Promise<void> {
    await this.web.enroll(base,key,this.fingerprint,this.state.alias,this.webType());
  }
  /** Phone, tablet or laptop (2-in-1), for this device's icon on the web devices. */
  private webType(): string {
    return this.formFactor === 'tablet' || this.formFactor === 'laptop' ? this.formFactor : 'phone';
  }
  /** Unreadable answers for one attachment: it may be the connection, but after three the file itself is taken as lost. */
  private unreadableSeq: number = -1;
  private unreadableCount: number = 0;

  private webFile(seq: number, answer: string): Uint8Array {
    try {
      const data = (JSON.parse(answer) as Record<string, string>).data;
      if (typeof data !== 'string' || data.length % 4 !== 0) { throw new Error('Unreadable attachment'); }
      return data === '' ? new Uint8Array(0) : new util.Base64Helper().decodeSync(data);
    } catch (e) {
      this.unreadableCount = this.unreadableSeq === seq ? this.unreadableCount + 1 : 1;
      this.unreadableSeq = seq;
      throw this.unreadableCount >= 3 ? new Error(WEB_FILE_LOST) : e as Error;
    }
  }

  async syncWeb(): Promise<void> {
    if(!this.web.enrolled||this.webBusy){return;}
    this.webBusy=true;
    try {
      const messages=await this.web.sync(this.webType());
      if(messages.some((m:WebMessage):boolean=>m.sender!==this.fingerprint)){this.web.active();}
      const open=this.state.chatPeer;
      if(open?.info.deviceType==='web'){this.state.chatPeer=this.web.peers.find((p:Peer):boolean=>p.info.fingerprint===open.info.fingerprint);}
      for(const m of messages){
        // A malformed message is skipped (and acknowledged) so it cannot block the ones after it.
        if(!validRecordId(m.id)||typeof m.body!=='string'){await this.web.accepted(m.seq);continue;}
        const sent=m.sender===this.fingerprint;
        const id=sent?m.recipient:m.sender;
        const record:ChatRecord={id:m.id,date:m.date,outgoing:sent,kind:'text',body:m.body,bytes:utf8(m.body).length};
        if(m.file){
          const clean = safeName(String(m.file));
          const name = validName(clean) ? clean : 'Arcus-' + m.seq + '.bin';
          let bytes: Uint8Array;
          try { bytes = this.webFile(m.seq, await this.web.request('file-json',{seq:m.seq})); }
          catch (e) {
            // Any other failure is temporary and tried again. This one would block every later message, so the
            // conversation says which file was lost and goes on.
            if ((e as Error).message !== WEB_FILE_LOST) { throw e as Error; }
            record.body = this.string('web_file_lost', name);
            record.bytes = utf8(record.body).length;
            await this.appendChat(id, record);
            await this.web.accepted(m.seq);
            continue;
          }
          const path=this.context.cacheDir+'/'+util.generateRandomUUID();
          try {
            const file=await fs.open(path,fs.OpenMode.CREATE|fs.OpenMode.WRITE_ONLY);
            try{if(bytes.length){await writeWebFile(file.fd,0,[bytes]);}}finally{await fs.close(file);}
            record.kind=chatKind(name,mimeType(name));record.body=name;record.bytes=bytes.length;
            await this.appendChat(id,record,path);
          }finally{await fs.unlink(path).catch(():void=>{});}
        }else{await this.appendChat(id,record);}
        await this.web.accepted(m.seq);
      }
    }catch(_){ this.web.failures++; /* Retried soon: see WebConnection.syncDelay. */ }finally{
      this.webBusy=false;
      // web.sync() may have changed the web devices (names, online state) even when a later message failed.
      this.publish();
    }
  }

  /** Send from the device dialog: pick files and send them right away. */
  async chooseFile(peer: Peer): Promise<void> {
    const target = [...this.state.peers,...this.web.peers].find((candidate: Peer): boolean =>
      candidate.online && candidate.info.fingerprint === peer.info.fingerprint);
    if (!target) { this.notice('transfer_failed'); return; }
    const uris = await this.pickFiles(false);
    if (uris.length > 0) { this.send(uris, target); }
  }

  private send(uris: string[], peer: Peer, shared?: SharedItem): void {
    if(peer.info.deviceType==='web'){
      if (this.webSending) { this.notice('transfer_busy'); return; }
      this.sendWebFiles(uris, peer.info.fingerprint).then((result: SendResult): void => {
        this.notice(result.error === '' ? 'transfer_complete' : result.error);
        if (result.error === '' && shared && this.state.shared === shared) { this.share(); }
      });
      return;
    }
    if (this.files.active) { this.notice('transfer_busy'); return; }
    if (uris.length > MAX_FILES) { this.notice('transfer_file_limit'); return; }
    this.files.send(uris, peer).then((phase: Phase): void => {
      if ((phase === Phase.Complete || phase === Phase.Partial) && shared && this.state.shared === shared) { this.share(); }
    }).catch((): void => this.notice('transfer_failed'));
  }

  private webSending: boolean = false;
  /** Ids of uploads without an answer yet, by device and file: a retry keeps its id, so the file cannot arrive twice. */
  private readonly webUploads: Map<string, string> = new Map<string, string>();

  /** Uploads one file after another; the first failure stops it and the rest are returned as not sent. */
  private async sendWebFiles(uris: string[], id: string): Promise<SendResult> {
    this.webSending = true;
    let done = 0;
    let error = '';
    try {
      this.webProgress(id, uris, Phase.Running);
      for(const uri of uris){
        const f=await fs.open(uri,fs.OpenMode.READ_ONLY);
        try{
          const stat=await fs.stat(f.fd);
          const size=stat.size;
          if(size>33554432){throw new Error('web_err_file_limit');}
          const bytes=size?await readWebFile(f.fd,0,size):new Uint8Array(0);
          if(bytes.length!==size){throw new Error('Incomplete read');}
          const attempt = `${id}|${uri}|${size}|${stat.mtime}`;
          const upload = this.webUploads.get(attempt) ?? util.generateRandomUUID();
          this.webUploads.set(attempt, upload);
          this.web.active();await this.web.request('send',{id:upload,to:id,body:'',file:webName(new fileUri.FileUri(uri).name),data:new util.Base64Helper().encodeToStringSync(bytes)});
          this.webUploads.delete(attempt);
        }finally{await fs.close(f);}
        done++;
      }
    } catch (e) {
      const message = (e as Error).message ?? '';
      error = message.startsWith('web_err_') ? message : 'transfer_failed';
    } finally {
      this.webSending = false;
      this.webProgress(id, uris, error === '' ? Phase.Complete : Phase.Failed);
    }
    if (done > 0) { await this.syncWeb(); }
    return { error: error, unsent: uris.slice(done) };
  }

  /**
   * Shows that an upload to a web device is running (it can take minutes). Its id is empty: the service gives no
   * progress and the upload cannot be cancelled. A transfer on the local network has priority on screen.
   */
  private webProgress(peer: string, uris: string[], phase: Phase): void {
    // The end is always shown when the card on screen is this upload's, or it would stay "sending" for ever.
    if (phase === Phase.Running ? this.files.active : this.state.transfer?.id !== '') { return; }
    this.progress({ id: '', peer: peer, name: uris.length === 1 ? new fileUri.FileUri(uris[0]).name :
      this.string('transfer_batch_name', String(uris.length)), total: 0, bytes: 0, started: Date.now(), phase: phase });
  }

  /** A message notification was tapped: show that conversation. */
  openChatFromNotification(id: string): void {
    if (!CHAT) { return; }
    const peer = [...this.state.peers, ...this.web.peers].find((candidate: Peer): boolean => candidate.info.fingerprint === id);
    if (peer) { this.openChat(peer); return; }
    const contact = this.chatContacts.find((item: ChatContact): boolean => item.id === id);
    if (!contact) { return; }
    this.openChat({
      info: { alias: contact.alias, fingerprint: contact.id, version: '2.0', port: PORT, protocol: 'http',
        deviceType: contact.deviceType ?? '', arcusFormFactor: contact.formFactor, deviceModel: contact.model,
        download: false, arcusChat: true },
      host: '', lastSeen: 0, online: false
    });
  }

  openChat(peer: Peer): void {
    if (!CHAT) { return; }
    const id = peer.info.fingerprint;
    this.state.chatPeer = peer;
    this.state.chatRecords = [];
    if (this.desiredForeground) { this.markChatRead(id); }
    this.publish();
    this.conversations.records(id).then((records: ChatRecord[]): void => {
      this.updateChat(id, records);
    }).catch((): void => this.notice('chat_storage_error'));
  }

  closeChat(): void {
    this.state.chatPeer = undefined;
    this.state.chatRecords = [];
    this.publish();
  }

  private updateChat(peer: string, records: ChatRecord[]): void {
    if (this.state.chatPeer?.info.fingerprint === peer) { this.state.chatRecords = records; }
    this.publish();
  }

  private markChatRead(peer: string): boolean {
    if (!this.unreadChats.delete(peer)) { return false; }
    this.set('unreadChats', JSON.stringify(Array.from(this.unreadChats)));
    return true;
  }

  async clearChat(peer: string): Promise<boolean> {
    try {
      await this.conversations.clear(peer);
      this.chatContacts = this.chatContacts.filter((contact: ChatContact): boolean => contact.id !== peer);
      this.set('chatContacts', JSON.stringify(this.chatContacts));
      this.markChatRead(peer);
      this.updateChat(peer, []);
      return true;
    } catch (_) { return false; }
  }

  /** Deletes a device's local conversation; a web device is also removed from the Arcus service. */
  async deleteDevice(peer: string): Promise<boolean> {
    try {
      if (peer.startsWith('web-')) {
        await this.web.request('remove', { peer: peer });
        this.web.peers = this.web.peers.filter((candidate: Peer): boolean => candidate.info.fingerprint !== peer);
      }
    } catch (_) { return false; }
    const cleared = await this.clearChat(peer);
    if (cleared && this.state.chatPeer?.info.fingerprint === peer) { this.closeChat(); }
    return cleared;
  }

  async renameWebDevice(peer: string, name: string): Promise<boolean> {
    const value = name.trim();
    if (!peer.startsWith('web-') || value === '' || value.length > 64) { return false; }
    try {
      await this.web.request('rename', { peer: peer, name: value });
      await this.syncWeb();
      return true;
    } catch (_) { return false; }
  }

  /**
   * id: the same one when an unchanged message is sent again after a failure. It may have arrived although its answer
   * was lost, and then it does not appear twice.
   */
  async sendChat(peerID: string, value: string, id: string): Promise<boolean> {
    if (!CHAT) { return false; }
    const message: ChatEnvelope = { id: id, sender: this.fingerprint, text: value.trim() };
    if(peerID.startsWith('web-') && validChat(message)){
      try{this.web.active();await this.web.request('send',{id:message.id,to:peerID,body:message.text});await this.syncWeb();return true;}catch(_){return false;}
    }
    const peer = this.state.peers.find((candidate: Peer): boolean =>
      candidate.online && candidate.info.arcusChat === true && candidate.info.fingerprint === peerID);
    if (!peer || !validChat(message)) { return false; }
    try {
      const answer = await HttpClient.post(peer, 'register', JSON.stringify(this.identity()), 4000);
      const remote = readDevice(JSON.parse(text(answer)) as DeviceInfo);
      if (remote.fingerprint !== peerID || remote.arcusChat !== true) { return false; }
      await HttpClient.post(peer, CHAT_ROUTE, JSON.stringify(message), 8000);
      await this.storeChat(message, peerID, true);
      return true;
    } catch (_) { return false; }
  }

  private async receiveChat(request: Request, stream: HttpStream): Promise<void> {
    if (!this.foreground && !this.receiveInBackground()) { throw new HttpError(503); }
    let message: ChatEnvelope;
    try { message = JSON.parse(await stream.metadata(request)) as ChatEnvelope; }
    catch (_) { throw new HttpError(400); }
    if (!validChat(message)) { throw new HttpError(400); }
    if (!this.state.peers.some((peer: Peer): boolean => peer.host === request.host &&
      peer.info.fingerprint === message.sender && peer.info.arcusChat === true)) { throw new HttpError(403); }
    await this.storeChat(message, message.sender, false);
    await stream.respond(200);
  }

  private async storeChat(message: ChatEnvelope, peer: string, outgoing: boolean): Promise<void> {
    const record: ChatRecord = {
      id: message.id, date: Date.now(), outgoing, kind: 'text', body: message.text, bytes: utf8(message.text).length
    };
    await this.appendChat(peer, record);
  }

  private rememberChatContact(id: string): void {
    const peer = [...this.state.peers,...this.web.peers].find((candidate: Peer): boolean => candidate.info.fingerprint === id);
    const name = peer?.info.alias ?? id;
    const contact = this.chatContacts.find((item: ChatContact): boolean => item.id === id);
    if (!peer && contact) { return; }
    if (contact?.alias === name && contact.deviceType === peer?.info.deviceType &&
      contact.formFactor === peer?.info.arcusFormFactor) { return; }
    this.chatContacts = [...this.chatContacts.filter((item: ChatContact): boolean => item.id !== id),
      { id: id, alias: name, deviceType: peer?.info.deviceType, formFactor: peer?.info.arcusFormFactor, model: peer?.info.deviceModel }];
    this.set('chatContacts', JSON.stringify(this.chatContacts));
  }

  private async archiveChatFile(peer: string, uri: string, file: FileInfo, outgoing: boolean): Promise<void> {
    const record: ChatRecord = {
      id: util.generateRandomUUID(), date: Date.now(), outgoing, kind: chatKind(file.fileName, file.fileType),
      body: file.fileName, bytes: file.size
    };
    await this.appendChat(peer, record, uri);
  }

  private async requestChatNotifications(): Promise<void> {
    try {
      if (!await notificationManager.isNotificationEnabled() && this.desiredForeground) {
        await notificationManager.requestEnableNotification(this.context);
      }
    } catch (_) {}
  }

  /** Posts a background notification; one id per sender or per kind so newer content replaces older. */
  private async notifyInBackground(id: number, title: string, text: string, chatPeer?: string): Promise<void> {
    try {
      if (!await notificationManager.isNotificationEnabled() || this.desiredForeground) { return; }
      const parameters: Record<string, Object> = {};
      if (chatPeer) { parameters['openChat'] = chatPeer; }
      const launch = await wantAgent.getWantAgent({
        wants: [{ bundleName: this.context.abilityInfo.bundleName, abilityName: this.context.abilityInfo.name,
          parameters: parameters }],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: id,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      });
      if (this.desiredForeground) { return; }
      await notificationManager.publish({
        id: id,
        wantAgent: launch,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: { title: title, text: text }
        }
      });
    } catch (_) {
      // Notification availability must not affect acknowledgement of saved content.
    }
  }

  private async notifyReceivedChat(peer: string, record: ChatRecord): Promise<void> {
    const sender = [...this.state.peers, ...this.web.peers].find((candidate: Peer): boolean =>
      candidate.info.fingerprint === peer)?.info.alias ??
      this.chatContacts.find((contact: ChatContact): boolean => contact.id === peer)?.alias ?? 'Arcus';
    const body = record.kind === 'text' ? record.body : this.string('notification_attachment', record.body);
    const preview = body.length > 120 ? body.slice(0, 119) + '…' : body;
    let slot = 0;
    for (let i = 0; i < peer.length; i++) { slot = (slot * 31 + peer.charCodeAt(i)) % 900; }
    await this.notifyInBackground(100 + slot, sender, preview || this.string('chat_received_notification'), peer);
  }

  private notifyReceivedFile(file: ReceivedFile): void {
    if (this.desiredForeground) { this.backgroundFiles = 0; return; }
    this.backgroundFiles++;
    const text = this.backgroundFiles === 1 ? file.name :
      this.string('notification_files_received', String(this.backgroundFiles));
    void this.notifyInBackground(3, this.string('notification_file_received'), text);
  }

  private async appendChat(peer: string, record: ChatRecord, source: string = ''): Promise<void> {
    const result = await this.conversations.append(peer, record, source, !record.outgoing);
    if (result.inserted) {
      this.rememberChatContact(peer);
      if (!record.outgoing && !this.desiredForeground) { void this.notifyReceivedChat(peer, record); }
      if (!record.outgoing && !(this.desiredForeground && this.state.chatPeer?.info.fingerprint === peer) &&
        !this.unreadChats.has(peer)) {
        this.unreadChats.add(peer);
        this.set('unreadChats', JSON.stringify(Array.from(this.unreadChats)));
      }
    }
    this.updateChat(peer, result.records);
  }

  chatAttachment(peer: string, record: ChatRecord): string { return this.conversations.attachment(peer, record); }

  async openChatAttachment(peer: string, record: ChatRecord): Promise<void> {
    const path = this.chatAttachment(peer, record);
    if (path === '') { return; }
    const uri = fileUri.getUriFromPath(path);
    try {
      if (canIUse('SystemCapability.FileManagement.FilePreview.Core') && await filePreview.canPreview(this.context, uri)) {
        const info: filePreview.PreviewInfo = { uri: uri, title: record.body, mimeType: mimeType(record.body) };
        // Going back from the preview leaves its window alive in the background: opening again then fails
        // silently, and loading new data into it does not bring it back. Close it and open a fresh one.
        if (await filePreview.hasDisplayed(this.context)) {
          await filePreview.closePreview(this.context).catch((): void => {});
          await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 250); });
        }
        await filePreview.openPreview(this.context, info);
        return;
      }
    } catch (_) {}
    // No preview for this type (or it failed): let the user pick an app that can open it.
    try {
      const want: Want = { action: 'ohos.want.action.viewData', uri: uri, type: mimeType(record.body),
        flags: wantConstant.Flags.FLAG_AUTH_READ_URI_PERMISSION };
      await this.context.startAbility(want);
      return;
    } catch (_) {}
    try {
      const options = new picker.DocumentSaveOptions();
      options.newFileNames = [record.body];
      const result = await new picker.DocumentViewPicker(this.context).save(options);
      if (result.length > 0) { await this.copy(path, result[0]); }
    } catch (_) { this.notice('transfer_failed'); }
  }

  /** Copy: other apps can paste the file; pictures are also copied as a picture for chat and note apps. */
  async copyChatAttachment(peer: string, record: ChatRecord): Promise<boolean> {
    const path = this.chatAttachment(peer, record);
    if (path === '') { return false; }
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_URI, fileUri.getUriFromPath(path));
      if (shownKind(record) === 'image') {
        const source = image.createImageSource(path);
        try {
          const picture = await source.createPixelMap();
          data.addRecord(pasteboard.MIMETYPE_PIXELMAP, picture);
        } catch (_) {} finally { await source.release().catch((): void => {}); }
      }
      await pasteboard.getSystemPasteboard().setData(data);
      return true;
    } catch (_) { return false; }
  }

  /** Save a conversation attachment where the user chooses (Files app). Returns the message to show, '' if cancelled. */
  async saveChatAttachment(peer: string, record: ChatRecord): Promise<string> {
    const path = this.chatAttachment(peer, record);
    if (path === '') { return 'transfer_failed'; }
    // Some versions report closing the system dialog as error 13900042 instead of an empty answer.
    let chosen = false;
    try {
      const options = new picker.DocumentSaveOptions();
      options.newFileNames = [record.body];
      const result = await new picker.DocumentViewPicker(this.context).save(options);
      if (result.length === 0) { return ''; }
      chosen = true;
      await this.copy(path, result[0]);
      return 'file_saved';
    } catch (error) { return !chosen && (error as BusinessError).code === 13900042 ? '' : 'transfer_failed'; }
  }

  /** Save a photo or video to the Gallery; the system asks the user to confirm. Returns like saveChatAttachment. */
  async saveChatToGallery(peer: string, record: ChatRecord): Promise<string> {
    const path = this.chatAttachment(peer, record);
    if (path === '') { return 'transfer_failed'; }
    // Some versions report closing the system dialog as error 13900042 instead of an empty answer.
    let chosen = false;
    try {
      const video = shownKind(record) === 'video';
      const dot = record.body.lastIndexOf('.');
      const config: photoAccessHelper.PhotoCreationConfig = {
        title: dot > 0 ? record.body.slice(0, dot) : record.body,
        fileNameExtension: dot > 0 ? record.body.slice(dot + 1).toLowerCase() : (video ? 'mp4' : 'jpg'),
        photoType: video ? photoAccessHelper.PhotoType.VIDEO : photoAccessHelper.PhotoType.IMAGE
      };
      const targets = await photoAccessHelper.getPhotoAccessHelper(this.context)
        .showAssetsCreationDialog([fileUri.getUriFromPath(path)], [config]);
      if (targets.length === 0) { return ''; }
      chosen = true;
      await this.copy(path, targets[0]);
      return 'file_saved';
    } catch (error) { return !chosen && (error as BusinessError).code === 13900042 ? '' : 'transfer_failed'; }
  }

  /** Files for the conversation tray: the picker returns them, Send sends them later. */
  async pickFiles(visuals: boolean): Promise<string[]> {
    try {
      if (visuals) {
        const options = new photoAccessHelper.PhotoSelectOptions();
        options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_VIDEO_TYPE;
        options.maxSelectNumber = MAX_FILES;
        return (await new photoAccessHelper.PhotoViewPicker().select(options)).photoUris;
      }
      const selection = new picker.DocumentSelectOptions();
      selection.maxSelectNumber = MAX_FILES;
      return await new picker.DocumentViewPicker(this.context).select(selection);
    } catch (_) {
      this.notice('transfer_failed');
      return [];
    }
  }

  async sendStaged(peer: Peer, uris: string[]): Promise<SendResult> {
    const target = [...this.state.peers, ...this.web.peers].find((candidate: Peer): boolean =>
      candidate.online && candidate.info.fingerprint === peer.info.fingerprint);
    if (!target) { return { error: 'transfer_failed', unsent: uris }; }
    const id = target.info.fingerprint;
    if (target.info.deviceType === 'web') {
      return this.webSending ? { error: 'transfer_busy', unsent: uris } : this.sendWebFiles(uris, id);
    }
    if (this.files.active) { return { error: 'transfer_busy', unsent: uris }; }
    let unsent = uris;
    let phase = Phase.Failed;
    try {
      phase = await this.files.send(uris, target, (uri: string, file: FileInfo): void => {
        unsent = unsent.filter((item: string): boolean => item !== uri);
        this.archiveChatFile(id, uri, file, true).catch((): void => this.notice('chat_storage_error'));
      }, true);
    } catch (_) {}
    switch (phase) {
      case Phase.Complete: return { error: '', unsent: [] };
      case Phase.Cancelled: return { error: 'transfer_cancelled', unsent: [] };
      case Phase.Rejected: return { error: 'transfer_rejected', unsent: unsent };
      case Phase.Busy: return { error: 'transfer_busy', unsent: unsent };
      case Phase.Nothing: return { error: 'transfer_nothing', unsent: unsent };
      case Phase.Partial: return { error: 'transfer_partial', unsent: unsent };
      case Phase.TooMany: return { error: 'transfer_too_many', unsent: unsent };
      default: return { error: 'transfer_failed', unsent: unsent };
    }
  }

  /**
   * Paste button in a conversation: files and pictures (for example a screenshot) go to the tray as copies in
   * the cache, because the permission to read them ends soon; text is returned for the message field.
   */
  async pasteForChat(): Promise<PastedContent> {
    const result: PastedContent = { uris: [], text: '' };
    try {
      const data = await pasteboard.getSystemPasteboard().getData();
      // A copied picture often carries both its file and its pixels; the file wins so it is staged once.
      let hasFiles = false;
      for (let i = 0; i < data.getRecordCount(); i++) {
        if (data.getRecord(i).uri) { hasFiles = true; }
      }
      for (let i = 0; i < data.getRecordCount(); i++) {
        const record = data.getRecord(i);
        if (record.uri) {
          const copy = await this.cacheCopy(record.uri);
          if (copy !== '') { result.uris.push(copy); }
        } else if (record.pixelMap && !hasFiles) {
          const packer = image.createImagePacker();
          let packed: ArrayBuffer;
          try { packed = await packer.packToData(record.pixelMap, { format: 'image/png', quality: 100 }); }
          finally { await packer.release().catch((): void => {}); }
          const copy = await this.cacheBytes(this.pastedName('png'), new Uint8Array(packed));
          if (copy !== '') { result.uris.push(copy); }
        } else if (typeof record.plainText === 'string' && result.text === '') {
          result.text = record.plainText;
        }
      }
    } catch (_) { result.failed = true; }
    return result;
  }

  private pastedName(extension: string): string {
    const d = new Date();
    const two = (n: number): string => (n < 10 ? '0' : '') + n;
    return `Arcus ${d.getFullYear()}-${two(d.getMonth() + 1)}-${two(d.getDate())} ` +
      `${two(d.getHours())}.${two(d.getMinutes())}.${two(d.getSeconds())}.${extension}`;
  }

  /** Pasted copies only live in a conversation's tray, which is not kept across launches: drop the old ones. */
  private cleanPasted(): void {
    const root = this.context.cacheDir + '/pasted';
    fs.listFile(root).then(async (names: string[]): Promise<void> => {
      for (const name of names) { await fs.rmdir(root + '/' + name).catch((): void => {}); }
    }).catch((): void => {});
  }

  private async pastedFolder(): Promise<string> {
    const folder = this.context.cacheDir + '/pasted/' + util.generateRandomUUID();
    await fs.mkdir(folder, true);
    return folder;
  }

  private async cacheCopy(uri: string): Promise<string> {
    try {
      let name = decodeURIComponent(uri.slice(uri.lastIndexOf('/') + 1));
      name = safeName(name);
      if (!validName(name)) { name = this.pastedName('bin'); }
      const target = (await this.pastedFolder()) + '/' + name;
      const file = await fs.open(uri, fs.OpenMode.READ_ONLY);
      try { await fs.copyFile(file.fd, target); } finally { await fs.close(file); }
      return fileUri.getUriFromPath(target);
    } catch (_) { return ''; }
  }

  private async cacheBytes(name: string, bytes: Uint8Array): Promise<string> {
    try {
      const target = (await this.pastedFolder()) + '/' + name;
      const file = await fs.open(target, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      try { await fs.write(file.fd, bytes.buffer); } finally { await fs.close(file); }
      return fileUri.getUriFromPath(target);
    } catch (_) { return ''; }
  }

  decide(id: string, accept: boolean): void { this.files.decide(id, accept); }
  cancel(id: string): void { this.files.cancel(id); }

  private progress(progress: Transfer): void {
    const update: Transfer = {
      id: progress.id, peer: progress.peer, name: progress.name, total: progress.total,
      bytes: progress.bytes, phase: progress.phase, started: progress.started, incomingChat: progress.incomingChat
    };
    this.state.transfer = update;
    clearTimeout(this.clearProgress);
    if (update.phase !== Phase.Waiting && update.phase !== Phase.Running) {
      this.clearProgress = setTimeout((): void => {
        if (this.state.transfer?.id === update.id) { this.state.transfer = undefined; this.publish(); }
        // These say something the user has to read.
      }, update.phase >= Phase.Nothing ? 10000 : 3000);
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
      this.setSaveFolder(await this.downloadsUri(), '', '');
      this.state.choosingAutoSave = false;
      this.updateAutoSave(true);
      return;
    } catch (_) {
      this.notice('settings_auto_save_error');
    }
    this.state.choosingAutoSave = false;
    this.publish();
  }

  private folderPolicy(uri: string): fileShare.PolicyInfo {
    return { uri: uri, operationMode: fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE };
  }

  private async downloadsUri(): Promise<string> {
    let uri = this.preferences.getSync('autoSaveDownloadsUri', '') as string;
    if (uri !== '' && await fs.access(new fileUri.FileUri(uri).path).catch((): boolean => false)) {
      return uri;
    }
    if (this.autoSaveUri !== '' && this.state.folderLabel === '' &&
      await fs.access(new fileUri.FileUri(this.autoSaveUri).path).catch((): boolean => false)) {
      uri = this.autoSaveUri;
    } else {
      const options = new picker.DocumentSaveOptions();
      options.pickerMode = picker.DocumentPickerMode.DOWNLOAD;
      uri = (await new picker.DocumentViewPicker(this.context).save(options))[0] ?? '';
      if (uri === '' || !await fs.access(new fileUri.FileUri(uri).path)) {
        throw new Error('Downloads unavailable');
      }
    }
    this.set('autoSaveDownloadsUri', uri);
    return uri;
  }

  private setSaveFolder(uri: string, label: string, subfolder: string): void {
    this.autoSaveUri = uri;
    this.autoSaveSubfolder = subfolder;
    this.state.folderLabel = label;
    this.preferences.putSync('autoSaveUri', uri);
    this.preferences.putSync('autoSaveSubfolder', subfolder);
    this.preferences.putSync('autoSaveFolderLabel', label);
    this.set('autoSaveEnabled', this.state.autoSave);
  }

  private saveDestination(): string {
    const destination: SaveDestination = {
      uri: this.autoSaveUri,
      subfolder: this.autoSaveSubfolder,
      needsPermission: this.state.folderLabel !== '' && this.autoSaveSubfolder === ''
    };
    return JSON.stringify(destination);
  }

  isSaveFolderName(name: string): boolean {
    return name.length > 0 && !name.startsWith('.') && !/[\/\\:\u0000-\u001f]/.test(name);
  }

  async listDownloadFolders(): Promise<string[]> {
    const directory = new fileUri.FileUri(await this.downloadsUri()).path;
    const folders: string[] = [];
    for (const name of await fs.listFile(directory)) {
      if (!this.isSaveFolderName(name)) { continue; }
      const info = await fs.lstat(directory + '/' + name).catch((): undefined => undefined);
      if (info?.isDirectory()) { folders.push(name); }
    }
    return folders.sort((first: string, second: string): number => first.localeCompare(second));
  }

  async selectDownloadFolder(name: string, create: boolean): Promise<void> {
    if ((name !== '' || create) && !this.isSaveFolderName(name)) { throw new Error('Invalid folder name'); }
    const uri = await this.downloadsUri();
    if (name !== '') {
      const path = new fileUri.FileUri(uri).path + '/' + name;
      if (create) { await fs.mkdir(path); }
      if (!(await fs.lstat(path)).isDirectory()) { throw new Error('Expected directory'); }
    }
    this.setSaveFolder(uri, name, name);
    this.state.notice = '';
    this.publish();
  }

  async chooseSaveFolder(): Promise<void> {
    if (!this.state.nativeFolderPicker || this.state.choosingAutoSave) { return; }
    this.state.choosingAutoSave = true;
    this.publish();
    try {
      const options = new picker.DocumentSelectOptions();
      options.selectMode = picker.DocumentSelectMode.FOLDER;
      options.maxSelectNumber = 1;
      const result = await new picker.DocumentViewPicker(this.context).select(options);
      const uri = result[0];
      if (!uri) { return; }
      const folder = new fileUri.FileUri(uri);
      if (!(await fs.stat(uri)).isDirectory()) { throw new Error('Expected directory'); }
      const policy = this.folderPolicy(uri);
      await fileShare.persistPermission([policy]);
      await fileShare.activatePermission([policy]);
      this.setSaveFolder(uri, folder.name || folder.path, '');
      this.state.notice = '';
    } catch (error) {
      if ((error as BusinessError).code !== 13900042) {
        this.notice('settings_folder_error');
      }
    } finally {
      this.state.choosingAutoSave = false;
      this.publish();
    }
  }

  private updateAutoSave(enabled: boolean): void {
    this.state.autoSave = enabled;
    if (!enabled) { this.endTimedReceive(); }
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

  private async saveAutomatically(file: ReceivedFile, destination: SaveDestination): Promise<void> {
    const dot = file.name.lastIndexOf('.');
    const base = dot > 0 ? file.name.slice(0, dot) : file.name;
    const ext = dot > 0 ? file.name.slice(dot) : '';
    let staging = '';
    let directory = '';
    try {
      if (destination.needsPermission) {
        await fileShare.activatePermission([this.folderPolicy(destination.uri)]);
      }
      directory = new fileUri.FileUri(destination.uri).path;
      if (directory === '') { throw new Error('Invalid downloads directory'); }
      if (destination.subfolder !== '') {
        directory += '/' + destination.subfolder;
        if (!(await fs.lstat(directory)).isDirectory()) { throw new Error('Expected directory'); }
      }
      if (destination.needsPermission) {
        staging = directory + '/.arcus-' + util.generateRandomUUID() + '.part';
        await fs.copyFile(file.path, staging);
      }
      for (let number = 0; number < 10000; number++) {
        const name = number === 0 ? file.name : base + ' (' + number + ')' + ext;
        const target = directory + '/' + name;
        try {
          if (staging !== '') { await fs.moveFile(staging, target, 1); }
          else { await this.copyDownload(file.path, target); }
        } catch (error) {
          if ((error as BusinessError).code === 13900015) { continue; }
          throw error as Error;
        }
        staging = '';
        await this.saved(file, name);
        return;
      }
      throw new Error('No available download name');
    } catch (error) {
      const code = (error as BusinessError).code;
      if (this.saveDestination() === JSON.stringify(destination) && (code === 13900001 || code === 13900012 ||
        code === 13900013 || code === 13900018 || directory === '' ||
        !await fs.access(directory).catch((): boolean => false))) {
        this.setSaveFolder('', '', '');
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

  private async copyDownload(source: string, target: string): Promise<void> {
    // Downloads can reject moves. Exclusive creation gives each transfer its own output.
    const output = await fs.createStream(target, 'wx');
    try {
      const input = await fs.open(source, fs.OpenMode.READ_ONLY);
      try {
        const buffer = new ArrayBuffer(1024 * 1024);
        let length = await fs.read(input.fd, buffer);
        while (length > 0) {
          if (await output.write(buffer, { length: length }) !== length) {
            throw new Error('Incomplete download write');
          }
          length = await fs.read(input.fd, buffer);
        }
      } finally {
        await fs.close(input);
      }
      await output.flush();
      await output.close();
    } catch (error) {
      await output.close().catch((): void => {});
      await fs.unlink(target).catch((): void => {});
      throw error as Error;
    }
  }

  async exportFile(file: ReceivedFile): Promise<void> {
    if (this.saving.size !== 0 || !this.isPending(file)) { this.stillSaving(file); return; }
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
    if (this.saving.size !== 0 || !this.isPending(file)) { this.stillSaving(file); return; }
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

  /** One file is saved at a time; a large one takes a while, so say why another does not start. */
  private stillSaving(file: ReceivedFile): void {
    if (this.saving.size !== 0 && !this.saving.has(file.id)) { this.notice('transfer_busy'); }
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

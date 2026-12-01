import { commonEventManager } from '@kit.BasicServicesKit';

export enum DesktopCommand {
  Refresh,
  EnableReceive,
  DisableReceive,
  OpenMain = 6
}

export interface DesktopPanelState {
  receiving: boolean;
  keepReceiving: boolean;
  paused: boolean;
  darkMode: boolean;
  locale: string;
  unreadCount: number;
  receivedCount: number;
  lastSaved: string;
}

export const DESKTOP_BUNDLE = 'app.arcus.transfer';
export const DESKTOP_COMMAND_EVENT = DESKTOP_BUNDLE + '.desktop.command';
export const DESKTOP_STATE_EVENT = DESKTOP_BUNDLE + '.desktop.state';

export function listenDesktop(event: string, callback: (code: number, data: string) => void):
  commonEventManager.CommonEventSubscriber {
  const subscriber = commonEventManager.createSubscriberSync({ events: [event], publisherBundleName: DESKTOP_BUNDLE });
  commonEventManager.subscribe(subscriber, (error, payload): void => {
    if (!error) { callback(payload.code ?? 0, payload.data ?? ''); }
  });
  return subscriber;
}

export function stopListeningDesktop(subscriber: commonEventManager.CommonEventSubscriber): void {
  commonEventManager.unsubscribe(subscriber, (): void => {});
}

export function sendDesktop(event: string, code: number, data: string = ''): void {
  commonEventManager.publish(event, { bundleName: DESKTOP_BUNDLE, code: code, data: data }, (): void => {});
}

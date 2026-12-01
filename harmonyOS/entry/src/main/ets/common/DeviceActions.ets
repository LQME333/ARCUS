import { UIContext } from '@kit.ArkUI';
import { runtime } from './Runtime';

const DANGER: string = '#C43652';

function label(key: string): string { return runtime()?.string(key) ?? ''; }

/** Asks twice before a device and its local data are deleted. */
export function confirmDeviceDeletion(ui: UIContext, web: boolean, perform: () => void): void {
  ui.showAlertDialog({
    title: label('device_delete_title'),
    message: label(web ? 'device_delete_help_web' : 'device_delete_help_local'),
    primaryButton: { value: label('transfer_cancel'), action: (): void => {} },
    secondaryButton: {
      value: label('device_delete'),
      fontColor: DANGER,
      action: (): void => {
        setTimeout((): void => {
          ui.showAlertDialog({
            title: label('device_delete_confirm'),
            message: label('device_delete_confirm_help'),
            primaryButton: { value: label('transfer_cancel'), action: (): void => {} },
            secondaryButton: { value: label('device_delete'), fontColor: DANGER, action: perform }
          });
        }, 0);
      }
    }
  });
}

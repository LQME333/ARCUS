import { deviceInfo } from '@kit.BasicServicesKit';
import { uiMaterial } from '@kit.ArkUI';

export function immersiveTitleOptions(): NavigationTitleOptions {
  if (deviceInfo.sdkApiVersion >= 26 && uiMaterial.isImmersiveMaterialSupported()) {
    return {
      systemMaterial: new uiMaterial.ImmersiveMaterial({
        style: uiMaterial.ImmersiveStyle.ULTRA_THIN,
        applyShadow: false,
        lightEffect: { color: $r('app.color.accent') }
      })
    };
  }
  return { backgroundColor: Color.Transparent };
}

export class CardMaterial implements AttributeModifier<ColumnAttribute> {
  private readonly respondsToTouch: boolean;

  constructor(respondsToTouch: boolean = false) {
    this.respondsToTouch = respondsToTouch;
  }

  applyNormalAttribute(instance: ColumnAttribute): void {
    instance.borderRadius(22);
    instance.border({ width: 0.6, color: $r('app.color.surface_edge') });
    if (deviceInfo.sdkApiVersion >= 26 && uiMaterial.isImmersiveMaterialSupported()) {
      instance.systemMaterial(new uiMaterial.ImmersiveMaterial({
        style: uiMaterial.ImmersiveStyle.THIN,
        applyShadow: false,
        interactive: this.respondsToTouch,
        lightEffect: this.respondsToTouch ? { color: $r('app.color.accent') } : undefined
      }));
    } else {
      instance.backgroundColor($r('app.color.card_background'));
      instance.backgroundBlurStyle(BlurStyle.Thin);
    }
  }
}

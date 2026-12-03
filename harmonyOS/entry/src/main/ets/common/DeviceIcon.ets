import { DeviceInfo } from '../model/Protocol';

export function deviceIcon(info: DeviceInfo): Resource {
  if (info.deviceType === 'web') { return $r('app.media.arcus_web'); }
  switch (info.arcusFormFactor) {
    case 'widephone': return $r('app.media.arcus_widephone');
    case 'tablet': return $r('app.media.arcus_tablet');
    case 'laptop': return $r('app.media.arcus_laptop');
    case 'desktop': return $r('app.media.arcus_desktop');
    case 'phone': return $r('app.media.arcus_phone');
  }
  const model = typeof info.deviceModel === 'string' ? info.deviceModel.toLowerCase() : '';
  const name = model === '' || model === 'mac' ? info.alias.toLowerCase() : model;
  const type = info.deviceType.toLowerCase();
  if (/wide[ _-]?(phone|slab)|阔直板|闊直板/.test(name + ' ' + type)) { return $r('app.media.arcus_widephone'); }
  if (/tablet|ipad|matepad|平板|galaxy tab|xiaomi pad|oneplus pad|honor pad/.test(name + ' ' + type)) { return $r('app.media.arcus_tablet'); }
  if (/laptop|notebook|macbook|matebook|thinkpad|笔记本|筆電/.test(name + ' ' + type)) { return $r('app.media.arcus_laptop'); }
  if (/desktop|imac|mac mini|mac studio|mac pro|台式|桌上型/.test(name + ' ' + type)) { return $r('app.media.arcus_desktop'); }
  return type === 'pc' ? $r('app.media.arcus_desktop') : $r('app.media.arcus_phone');
}

import { resourceManager } from '@kit.LocalizationKit';

export class LocalizedStrings {
  private source?: resourceManager.ResourceManager;
  private localized?: resourceManager.ResourceManager;
  private locale: string = '';

  get(source: resourceManager.ResourceManager, locale: string, key: string, ...args: string[]): string {
    if (locale === '') { return source.getStringByNameSync(key, ...args); }
    if (this.source !== source || this.locale !== locale) {
      this.source = source;
      this.locale = locale;
      this.localized = undefined;
      try {
        const configuration = source.getOverrideConfiguration();
        configuration.locale = locale.replace(/-/g, '_');
        this.localized = source.getOverrideResourceManager(configuration);
      } catch (_) {}
    }
    return (this.localized ?? source).getStringByNameSync(key, ...args);
  }
}

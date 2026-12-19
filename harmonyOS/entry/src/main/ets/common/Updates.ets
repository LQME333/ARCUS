import { http } from '@kit.NetworkKit';

/** The newest Arcus on GitHub: its version and its release page. */
export interface Release {
  version: string;
  page: string;
}

/** What a check found: a release to offer, or a message key (update_none, update_failed) for a manual check. */
export interface UpdateCheck {
  release?: Release;
  message?: string;
}

interface GitHubRelease {
  tag_name?: string;
  html_url?: string;
}

const LATEST = 'https://api.github.com/repos/LQME333/ARCUS/releases/latest';
export const UPDATE_INTERVAL = 24 * 60 * 60 * 1000;

/** True when version a is newer than version b (1.0.10 > 1.0.9). */
export function newer(a: string, b: string): boolean {
  const x = a.split('.').map((part: string): number => parseInt(part, 10) || 0);
  const y = b.split('.').map((part: string): number => parseInt(part, 10) || 0);
  for (let i = 0; i < Math.max(x.length, y.length); i++) {
    const difference = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (difference !== 0) { return difference > 0; }
  }
  return false;
}

/** Asks GitHub for the latest release. Only release pages on github.com are trusted. */
export async function latestRelease(): Promise<Release> {
  const client = http.createHttp();
  try {
    const response = await client.request(LATEST, {
      method: http.RequestMethod.GET,
      header: { 'User-Agent': 'Arcus', 'Accept': 'application/vnd.github+json' },
      expectDataType: http.HttpDataType.STRING, connectTimeout: 15000, readTimeout: 15000
    });
    if (response.responseCode !== 200) { throw new Error('update_failed'); }
    const release = JSON.parse(response.result as string) as GitHubRelease;
    const version = (release.tag_name ?? '').replace(/^v/, '');
    const page = release.html_url ?? '';
    if (!/^\d+(\.\d+)*$/.test(version) || !page.startsWith('https://github.com/')) { throw new Error('update_failed'); }
    return { version: version, page: page };
  } finally {
    client.destroy();
  }
}

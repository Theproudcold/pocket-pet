/**
 * 桌面连接器内置 GitHub Releases 检查更新模块（零三方依赖，仅校验官方仓库域名）。
 */
export const BRIDGE_APP_VERSION = process.env.POCKET_PET_VERSION?.trim() || '0.3.0';
export const GITHUB_OWNER = 'Theproudcold';
export const GITHUB_REPO = 'pocket-pet';
export const GITHUB_REPO_URL = `https://github.com/${GITHUB_OWNER}/${GITHUB_REPO}`;
export const GITHUB_RELEASES_URL = `${GITHUB_REPO_URL}/releases`;
export const GITHUB_LATEST_RELEASE_API_URL = `https://api.github.com/repos/${GITHUB_OWNER}/${GITHUB_REPO}/releases/latest`;

export interface SemVerParts {
  major: number;
  minor: number;
  patch: number;
  preRelease: string;
}

export interface BridgeUpdateCheckResult {
  ok: boolean;
  hasUpdate: boolean;
  currentVersion: string;
  latestVersion?: string;
  releaseTitle?: string;
  releaseNotes?: string;
  releaseUrl: string;
  publishedAt?: string;
  message: string;
  checkedAtMs: number;
}

const SEMVER_RE = /^[vV]?(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?(?:\+[0-9A-Za-z.-]+)?$/;

/** 解析语义化版本字符串 */
export function parseSemVer(raw: string): SemVerParts | null {
  const match = SEMVER_RE.exec(raw.trim());
  if (!match) return null;
  return {
    major: Number.parseInt(match[1] ?? '0', 10),
    minor: Number.parseInt(match[2] ?? '0', 10),
    patch: Number.parseInt(match[3] ?? '0', 10),
    preRelease: match[4] ?? '',
  };
}

/** 对比两个语义化版本：a > b 返回正数，相等返回 0，a < b 返回负数 */
export function compareSemVer(a: SemVerParts, b: SemVerParts): number {
  if (a.major !== b.major) return a.major - b.major;
  if (a.minor !== b.minor) return a.minor - b.minor;
  if (a.patch !== b.patch) return a.patch - b.patch;
  if (!a.preRelease && b.preRelease) return 1;
  if (a.preRelease && !b.preRelease) return -1;
  return a.preRelease.localeCompare(b.preRelease);
}

/** 校验链接仅指向官方 GitHub 仓库或 Releases 附件域 */
export function isTrustedGithubReleaseUrl(rawUrl: string): boolean {
  try {
    const parsed = new URL(rawUrl.trim());
    if (parsed.protocol !== 'https:') return false;
    const host = parsed.hostname.toLowerCase();
    if (host === 'github.com') {
      const prefix = `/${GITHUB_OWNER}/${GITHUB_REPO}`.toLowerCase();
      const lowerPath = parsed.pathname.toLowerCase();
      return lowerPath === prefix || lowerPath.startsWith(`${prefix}/`);
    }
    return (
      host === 'objects.githubusercontent.com' ||
      host === 'release-assets.githubusercontent.com'
    );
  } catch {
    return false;
  }
}

/** 查询 GitHub Releases 最新版本并与当前连接器版本对比 */
export async function checkBridgeUpdate(options: {
  currentVersion?: string;
  fetchImpl?: typeof fetch;
  nowMs?: number;
} = {}): Promise<BridgeUpdateCheckResult> {
  const currentVersion = options.currentVersion ?? BRIDGE_APP_VERSION;
  const fetchImpl = options.fetchImpl ?? fetch;
  const checkedAtMs = options.nowMs ?? Date.now();
  const currentSemVer = parseSemVer(currentVersion);

  try {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), 10_000);
    let resp: Response;
    try {
      resp = await fetchImpl(GITHUB_LATEST_RELEASE_API_URL, {
        method: 'GET',
        headers: {
          Accept: 'application/vnd.github+json',
          'X-GitHub-Api-Version': '2022-11-28',
          'User-Agent': `PocketPet-Bridge/${currentVersion}`,
        },
        signal: controller.signal,
      });
    } finally {
      clearTimeout(timer);
    }

    if (resp.status === 404) {
      return {
        ok: true,
        hasUpdate: false,
        currentVersion,
        releaseUrl: GITHUB_RELEASES_URL,
        message: 'GitHub 仓库暂未发布正式版本，可前往 Releases 页面查看',
        checkedAtMs,
      };
    }

    if (resp.status === 403 || resp.status === 429) {
      return {
        ok: false,
        hasUpdate: false,
        currentVersion,
        releaseUrl: GITHUB_RELEASES_URL,
        message: 'GitHub API 访问频次受限，请稍后再试或直接访问 Releases 页面',
        checkedAtMs,
      };
    }

    if (!resp.ok) {
      return {
        ok: false,
        hasUpdate: false,
        currentVersion,
        releaseUrl: GITHUB_RELEASES_URL,
        message: `检查更新失败（HTTP ${resp.status}），请前往 GitHub Releases 查看`,
        checkedAtMs,
      };
    }

    const payload = (await resp.json()) as {
      tag_name?: string;
      name?: string;
      body?: string;
      html_url?: string;
      published_at?: string;
    };
    const latestSemVer = parseSemVer(payload.tag_name ?? '');
    if (!latestSemVer || !currentSemVer) {
      return {
        ok: false,
        hasUpdate: false,
        currentVersion,
        releaseUrl: GITHUB_RELEASES_URL,
        message: `无法解析版本号（远端：${payload.tag_name ?? '未知'}）`,
        checkedAtMs,
      };
    }

    const normalizedLatest = latestSemVer.preRelease
      ? `${latestSemVer.major}.${latestSemVer.minor}.${latestSemVer.patch}-${latestSemVer.preRelease}`
      : `${latestSemVer.major}.${latestSemVer.minor}.${latestSemVer.patch}`;
    const hasUpdate = compareSemVer(latestSemVer, currentSemVer) > 0;
    const releaseUrl =
      payload.html_url && isTrustedGithubReleaseUrl(payload.html_url)
        ? payload.html_url
        : GITHUB_RELEASES_URL;
    const rawBody = (payload.body ?? '').trim();

    return {
      ok: true,
      hasUpdate,
      currentVersion,
      latestVersion: normalizedLatest,
      releaseTitle: payload.name?.trim() || `v${normalizedLatest}`,
      releaseNotes: rawBody.length > 600 ? `${rawBody.slice(0, 600)}…` : rawBody,
      releaseUrl,
      publishedAt: payload.published_at,
      message: hasUpdate
        ? `发现新版本 v${normalizedLatest}，可前往 GitHub Releases 下载更新`
        : `当前已是最新版本（v${currentVersion}）`,
      checkedAtMs,
    };
  } catch {
    return {
      ok: false,
      hasUpdate: false,
      currentVersion,
      releaseUrl: GITHUB_RELEASES_URL,
      message: '无法连接 GitHub Releases，请检查网络或代理设置',
      checkedAtMs,
    };
  }
}

import { BRIDGE_APP_VERSION, GITHUB_RELEASES_URL } from '../updateCheck.js';
import {
  CONSOLE_CLIENT_JS,
  CONSOLE_STYLES_CSS,
  CONSOLE_TEMPLATE_HTML,
} from './consoleAssets.generated.js';

/**
 * Pocket Pet 桌面连接器内置 Web 控制中心（方向 A · 温润极简）
 * 零外部 CDN / 框架依赖，纯静态内联 HTML，严禁在 HTML 源码中嵌入任何 Bearer Token 或 API Key。
 * 本机回环访问可通过受 127.0.0.1/::1 限制的 /v1/local-session 一键解锁；局域网访问需手动输入 Token 或配对链接。
 */
export function renderConnectorConsoleHtml(options: { bridgeId: string }): string {
  const safeBridgeId = escapeHtml(options.bridgeId);
  // 必须使用函数回调 replacer，避免 JS/CSS 中的 `$&`/`$$` 等字符被 String.replace 误解析
  return CONSOLE_TEMPLATE_HTML
    .replace('{{CONSOLE_CSS}}', () => CONSOLE_STYLES_CSS)
    .replace('{{BRIDGE_ID}}', () => safeBridgeId)
    .replace('{{GITHUB_RELEASES_URL}}', () => GITHUB_RELEASES_URL)
    .replace('{{APP_VERSION}}', () => BRIDGE_APP_VERSION)
    .replace('{{CONSOLE_JS}}', () => CONSOLE_CLIENT_JS);
}

function escapeHtml(value: string): string {
  return value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');
}

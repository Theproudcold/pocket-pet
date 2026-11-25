import { defineConfig, type Plugin } from 'vite';
import { viteSingleFile } from 'vite-plugin-singlefile';

/**
 * 构建期入口切换插件：
 * - `vite dev`（桌面 1:1 模拟器与真机热重载）使用 `/src/entry-sim.ts`；
 * - `vite build`（真机离线单文件产物）切换为 `/src/entry-prod.ts`，彻底剥离模拟器 JS/CSS。
 */
function rearScreenProdEntryPlugin(isBuild: boolean): Plugin {
  return {
    name: 'rearscreen-prod-entry',
    transformIndexHtml: {
      order: 'pre',
      handler(html) {
        if (!isBuild) return html;
        return html.replace('/src/entry-sim.ts', '/src/entry-prod.ts');
      },
    },
  };
}

/**
 * 生产模式使用 vite-plugin-singlefile 打包为单 HTML 内联产物，
 * 避免小米 17 Pro 背屏 MAML WebView 本地路径跨域与多次 I/O 延迟。
 */
export default defineConfig(({ command }) => ({
  plugins: [rearScreenProdEntryPlugin(command === 'build'), viteSingleFile()],
  build: {
    target: 'es2022',
    outDir: 'dist',
    assetsInlineLimit: 100_000_000,
    cssCodeSplit: false,
  },
  server: {
    port: 5178,
  },
}));

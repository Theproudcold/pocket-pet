import { defineConfig } from 'vite';
import { viteSingleFile } from 'vite-plugin-singlefile';

/**
 * 小米手环 9 / 9 Pro / 10 桌面 1:1 模拟器构建配置。
 * 端口 5179 与背屏模拟器（5178）隔离，便于双端同时打开联调。
 */
export default defineConfig({
  plugins: [viteSingleFile()],
  build: {
    target: 'es2022',
    outDir: 'dist',
    assetsInlineLimit: 100_000_000,
    cssCodeSplit: false,
  },
  server: {
    port: 5179,
  },
});

import { defineConfig } from 'vite';
import { viteSingleFile } from 'vite-plugin-singlefile';

/**
 * 生产模式使用 vite-plugin-singlefile 打包为单 HTML 内联产物，
 * 避免小米 17 Pro 背屏 MAML WebView 本地路径跨域与多次 I/O 延迟。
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
    port: 5178,
  },
});

import './styles.css';
import { MamlBridge } from './mamlBridge.js';
import { mountRearScreen } from './main.js';

/**
 * 小米 17 Pro 妙享背屏生产单文件入口（vite build 专用）：
 * 仅引入真机 MamlBridge 与舞台核心，彻底剔除桌面模拟器侧栏、LiveBridge WS 客户端与调试 CSS。
 */
mountRearScreen({
  bridge: new MamlBridge(),
});

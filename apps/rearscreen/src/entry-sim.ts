import './styles.css';
import './simulator/simulator.css';
import { createRearScreenBridge, SimulatorBridge } from './bridge.js';
import { mountRearScreen } from './main.js';
import { createSimulatorSidebarController } from './simulator/panel.js';

/**
 * 开发与桌面 1:1 模拟器入口（pnpm dev:rearscreen / dev-hot 专用）：
 * 在真机 MAML WebView 中自动切换为 MamlBridge；在桌面浏览器中加载完整调试侧栏与 LiveBridge。
 */
const bridge = createRearScreenBridge();

mountRearScreen({
  bridge,
  createSimulator:
    bridge instanceof SimulatorBridge
      ? (hooks) => createSimulatorSidebarController(bridge, hooks)
      : undefined,
  onDismissVoice:
    bridge instanceof SimulatorBridge
      ? () => {
          bridge.setVoicePreview({
            status: 'idle',
            transcript: undefined,
            replyText: undefined,
          });
        }
      : undefined,
});

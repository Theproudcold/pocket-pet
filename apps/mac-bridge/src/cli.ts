import {
  isT3AcpMcpAvailable,
  T3CodeBridgeAdapter,
} from './adapters/t3CodeAdapter.js';
import { buildPairingInfo, loadOrCreateBridgeConfig, renderPairingQrTerminal } from './config.js';
import { createBridgeServer } from './server.js';

async function main(): Promise<void> {
  const config = loadOrCreateBridgeConfig({ persistToDisk: true });
  const handle = createBridgeServer({ config });
  const { port } = await handle.start();
  const { payload, pairingUri } = buildPairingInfo(config, port);
  const qrText = await renderPairingQrTerminal(pairingUri);

  // 若运行于 T3 Code 环境，自动挂载 T3 Code 双向同步适配器（伴工态 + 待决问题）
  let t3Adapter: T3CodeBridgeAdapter | null = null;
  if (isT3AcpMcpAvailable() && process.env.POCKET_PET_DISABLE_T3_SYNC !== 'true') {
    t3Adapter = new T3CodeBridgeAdapter(handle.store);
    t3Adapter.start();
  }

  console.log('\nPocket Pet · Mac 协同桥接守护进程已启动');
  console.log(`- Bridge ID:     ${payload.bridgeId}`);
  console.log(`- 局域网地址:    ${payload.lanUrl}`);
  if (payload.tailscaleUrl) {
    console.log(`- Tailscale:     ${payload.tailscaleUrl}`);
  }
  console.log(`- 配置文件:      ${config.configFilePath}`);
  console.log(`- STT 引擎:      ${config.stt.provider}（静音仅字幕: ${config.voice.silentSubtitleOnly}）`);
  console.log(`- T3 Code 同步:  ${t3Adapter ? '已启用（自动同步伴工线程与待决问题）' : '未检测到 T3_ACP_MCP_NODE（仅 Webhook/MCP 模式）'}`);
  console.log('- 安全策略:      仅限私网 + Bearer Token 鉴权 + 一次性 decisionId 防重放');
  console.log('\n在手机主屏 App「设置 -> Mac 协同与语音 AI」扫码或粘贴以下配对码：\n');
  console.log(qrText);
  console.log(`配对链接: ${pairingUri}\n`);

  const shutdown = async () => {
    t3Adapter?.stop();
    await handle.stop();
    process.exit(0);
  };
  process.once('SIGINT', () => void shutdown());
  process.once('SIGTERM', () => void shutdown());
}

void main();

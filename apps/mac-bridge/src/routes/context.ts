import type { FastifyInstance } from 'fastify';
import type { WebSocket } from 'ws';
import type { ServiceCommandRunner } from '../serviceManager.js';
import type { BridgeStore } from '../store.js';
import type { BridgeConfig, SttProviderKind } from '../types.js';
import type { VoicePipeline } from '../voice/pipeline.js';

export interface VoiceRuntimeView {
  recorderBackend: string;
  canCaptureMacMic: boolean;
  sttProvider: SttProviderKind;
  silentSubtitleOnly: boolean;
  ttsEnabled: boolean;
  llmConfigured: boolean;
  llmBaseUrl: string;
  llmModel: string;
  cloudSttConfigured: boolean;
  cloudBaseUrl?: string;
  cloudModel?: string;
  language?: string;
  mlxWhisperAvailable: boolean;
}

/** 各路由模块共享的连接器运行时上下文 */
export interface BridgeRouteContext {
  app: FastifyInstance;
  config: BridgeConfig;
  store: BridgeStore;
  voicePipeline: VoicePipeline;
  authenticatedSockets: Set<WebSocket>;
  startedAtMs: number;
  homeDir: string;
  bridgeRootDir: string;
  platform: NodeJS.Platform;
  env: NodeJS.ProcessEnv;
  serviceRunner?: ServiceCommandRunner;
  t3SyncActive: boolean;
  persistConfigToDisk: boolean;
  resolveBoundPort: () => number;
  buildVoiceRuntimeView: () => Promise<VoiceRuntimeView>;
  aiTestFetch?: typeof fetch;
  aiDiscoverFetch?: typeof fetch;
  sttTestFetch?: typeof fetch;
  updateFetch?: typeof fetch;
}

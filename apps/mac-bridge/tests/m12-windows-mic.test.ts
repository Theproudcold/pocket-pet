import fs from 'node:fs';
import { describe, expect, it } from 'vitest';
import {
  MacMicRecorder,
  parseDirectShowAudioDevices,
} from '../src/voice/micRecorder.js';

describe('M12-2 Windows DirectShow 麦克风自动枚举', () => {
  it('parseDirectShowAudioDevices 兼容新旧 FFmpeg 输出格式并精确过滤视频与替代名', () => {

    // 1. 新版 FFmpeg（每行末尾带 (video) / (audio) / (none) 标签，含嵌套括号、中文设备名与重复项）
    const modernOutput = [
      '[dshow @ 000001e3b2f0b040] "Integrated Camera" (video)',
      '[dshow @ 000001e3b2f0b040]   Alternative name "@device_pnp_\\\\?\\usb#vid_04f2"',
      '[dshow @ 000001e3b2f0b040] "Microphone Array (Realtek(R) Audio)" (audio)',
      '[dshow @ 000001e3b2f0b040]   Alternative name "@device_cm_{33D9A762-90C8}"',
      '[dshow @ 000001e3b2f0b040] "麦克风 (USB Audio Device)" (audio)',
      '[dshow @ 000001e3b2f0b040]   Alternative name "@device_cm_{99999999-1111}"',
      '[dshow @ 000001e3b2f0b040] "Microphone Array (Realtek(R) Audio)" (audio)',
      '[dshow @ 000001e3b2f0b040] "Virtual Unused" (none)',
      'Error opening input file dummy.',
      'Error opening input: Immediate exit requested',
    ].join('\r\n');

    expect(parseDirectShowAudioDevices(modernOutput)).toEqual([
      'Microphone Array (Realtek(R) Audio)',
      '麦克风 (USB Audio Device)',
    ]);

    // 2. 旧版 FFmpeg（DirectShow video devices / DirectShow audio devices 分区头）
    const legacyOutput = [
      '[dshow @ 00000234] DirectShow video devices (some may be both video and audio devices)',
      '[dshow @ 00000234]  "OBS Virtual Camera"',
      '[dshow @ 00000234]     Alternative name "@device_sw_cam"',
      '[dshow @ 00000234] DirectShow audio devices',
      '[dshow @ 00000234]  "立体声混音 (Realtek High Definition Audio)"',
      '[dshow @ 00000234]     Alternative name "@device_cm_1"',
      '[dshow @ 00000234]  "Microphone (USB Condenser)"',
      '[dshow @ 00000234]     Alternative name "@device_cm_2"',
      'dummy: Immediate exit requested',
    ].join('\n');

    expect(parseDirectShowAudioDevices(legacyOutput)).toEqual([
      '立体声混音 (Realtek High Definition Audio)',
      'Microphone (USB Condenser)',
    ]);

    // 3. 空输出或仅有视频设备时返回空数组
    expect(parseDirectShowAudioDevices('')).toEqual([]);
    expect(parseDirectShowAudioDevices('[dshow @ 000001] "HD Webcam" (video)\n')).toEqual([]);
  });

  it('Win32 录制时自动枚举真实设备（含非零退出码 stderr）、命中缓存并在失败后清缓存', async () => {
    let listCalls = 0;
    let captureAttempt = 0;
    const recordedInputs: string[] = [];

    const recorder = new MacMicRecorder(
      async (cmd, args) => {
        if (cmd === 'where' && args[0] === 'ffmpeg') {
          return { stdout: 'C:\\ffmpeg\\bin\\ffmpeg.exe\r\n', stderr: '' };
        }
        if (cmd === 'ffmpeg' && args.includes('-list_devices')) {
          listCalls += 1;
          // 模拟真实 FFmpeg -i dummy 退出码非零但 stderr 包含完整设备清单
          const err = new Error('Command failed: ffmpeg -i dummy') as Error & {
            stdout?: string;
            stderr?: string;
          };
          err.stdout = '';
          err.stderr = [
            '[dshow @ 000001] "Integrated Camera" (video)',
            '[dshow @ 000001] "Microphone Array (Realtek(R) Audio)" (audio)',
            '[dshow @ 000001]   Alternative name "@device_cm_{1}"',
          ].join('\r\n');
          throw err;
        }
        if (cmd === 'ffmpeg') {
          captureAttempt += 1;
          const inputIdx = args.indexOf('-i');
          recordedInputs.push(inputIdx >= 0 ? (args[inputIdx + 1] ?? '') : '');
          if (captureAttempt === 3) {
            throw new Error('device unplugged');
          }
          const outPath = args[args.length - 1];
          if (!outPath) throw new Error('missing outputPath');
          fs.writeFileSync(outPath, Buffer.from('RIFF0000WAVEfmt ', 'ascii'));
          return { stdout: '', stderr: '' };
        }
        throw new Error(`unexpected cmd: ${cmd} ${args.join(' ')}`);
      },
      'win32',
      {},
    );

    // 首次录制：触发一次设备枚举，使用真实设备名而不是 audio=default
    const first = await recorder.captureWav(3);
    expect(first.backend).toBe('ffmpeg_dshow');
    expect(first.durationSec).toBe(3);
    expect(recordedInputs[0]).toBe('audio=Microphone Array (Realtek(R) Audio)');
    expect(listCalls).toBe(1);

    // 第二次录制：直接命中缓存，不再触发 -list_devices
    await recorder.captureWav(2);
    expect(listCalls).toBe(1);
    expect(recordedInputs[1]).toBe('audio=Microphone Array (Realtek(R) Audio)');

    // 第三次录制失败：自动清空设备缓存，第四次将重新探测
    await expect(recorder.captureWav(2)).rejects.toThrow('device unplugged');
    await recorder.captureWav(2);
    expect(listCalls).toBe(2);
  });

  it('支持 POCKET_PET_WIN_AUDIO_DEVICE 环境变量覆盖，无设备时给出中文排障错误而非 audio=default', async () => {
    let listCalled = false;
    const capturedArgs: string[][] = [];

    const envRecorder = new MacMicRecorder(
      async (cmd, args) => {
        if (cmd === 'where' && args[0] === 'ffmpeg') {
          return { stdout: 'C:\\ffmpeg\\bin\\ffmpeg.exe\r\n', stderr: '' };
        }
        if (cmd === 'ffmpeg' && args.includes('-list_devices')) {
          listCalled = true;
          return { stdout: '', stderr: '' };
        }
        if (cmd === 'ffmpeg') {
          capturedArgs.push(args);
          const outPath = args[args.length - 1];
          if (!outPath) throw new Error('missing outputPath');
          fs.writeFileSync(outPath, Buffer.from('RIFF0000WAVEfmt ', 'ascii'));
          return { stdout: '', stderr: '' };
        }
        throw new Error(`unexpected cmd: ${cmd}`);
      },
      'win32',
      { POCKET_PET_WIN_AUDIO_DEVICE: 'audio=Focusrite USB Mic' },
    );

    await envRecorder.captureWav(4);
    expect(listCalled).toBe(false);
    expect(capturedArgs[0]).toContain('audio=Focusrite USB Mic');

    // 无设备且无环境变量时禁止回落 audio=default，必须明确报错提示
    let usedFallbackDefault = false;
    const noMicRecorder = new MacMicRecorder(
      async (cmd, args) => {
        if (cmd === 'where' && args[0] === 'ffmpeg') {
          return { stdout: 'C:\\ffmpeg\\bin\\ffmpeg.exe\r\n', stderr: '' };
        }
        if (cmd === 'ffmpeg' && args.includes('-list_devices')) {
          return { stdout: '', stderr: '[dshow @ 000001] "Webcam" (video)\n' };
        }
        if (cmd === 'ffmpeg') {
          if (args.includes('audio=default')) {
            usedFallbackDefault = true;
          }
          throw new Error('should not invoke ffmpeg capture without device');
        }
        throw new Error(`unexpected cmd: ${cmd}`);
      },
      'win32',
      {},
    );

    await expect(noMicRecorder.captureWav(3)).rejects.toThrow(/音频输入设备|POCKET_PET_WIN_AUDIO_DEVICE/);
    expect(usedFallbackDefault).toBe(false);
  });
});

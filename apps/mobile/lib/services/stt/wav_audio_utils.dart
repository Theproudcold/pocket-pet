import 'dart:math' as math;
import 'dart:typed_data';

/// WAV PCM16 解析结果
class ParsedWavAudio {
  const ParsedWavAudio({
    required this.sampleRate,
    required this.channels,
    required this.samplesFloat32,
    required this.durationMs,
  });

  final int sampleRate;
  final int channels;
  final Float32List samplesFloat32;
  final int durationMs;
}

/// 波形有效语音检测与首尾静音裁剪结果
class WaveformInspectResult {
  const WaveformInspectResult({
    required this.samples,
    required this.rms,
    required this.peak,
    required this.isSilent,
  });

  final Float32List samples;
  final double rms;
  final double peak;
  final bool isSilent;
}

/// 16-bit PCM WAV 编解码、静音裁剪与 SenseVoice 文本清洗工具
abstract final class WavAudioUtils {
  static final RegExp _senseVoiceTagPattern = RegExp(r'<\|[^|>]*\|>');
  static final RegExp _multiSpacePattern = RegExp(r'\s+');

  /// 解析标准 RIFF/WAVE 16-bit PCM 字节流（兼容 fmt 与 data 之间的附加 chunk）
  static ParsedWavAudio parseWavPcm16(Uint8List wavBytes) {
    if (wavBytes.length < 44) {
      throw const FormatException('WAV 数据长度不足 44 字节');
    }
    final data = ByteData.sublistView(wavBytes);
    if (!_asciiEquals(wavBytes, 0, 'RIFF') ||
        !_asciiEquals(wavBytes, 8, 'WAVE')) {
      throw const FormatException('非法的 RIFF/WAVE 文件头');
    }

    int? audioFormat;
    int? channels;
    int? sampleRate;
    int? bitsPerSample;
    int? dataOffset;
    int? dataLength;

    var offset = 12;
    while (offset + 8 <= wavBytes.length) {
      final chunkId = String.fromCharCodes(wavBytes, offset, offset + 4);
      final chunkSize = data.getUint32(offset + 4, Endian.little);
      final payloadStart = offset + 8;
      if (payloadStart > wavBytes.length) break;

      if (chunkId == 'fmt ' && payloadStart + 16 <= wavBytes.length) {
        audioFormat = data.getUint16(payloadStart, Endian.little);
        channels = data.getUint16(payloadStart + 2, Endian.little);
        sampleRate = data.getUint32(payloadStart + 4, Endian.little);
        bitsPerSample = data.getUint16(payloadStart + 14, Endian.little);
      } else if (chunkId == 'data') {
        dataOffset = payloadStart;
        dataLength = math.min(chunkSize, wavBytes.length - payloadStart);
        break;
      }

      // RIFF 块长度按偶数字节对齐
      final paddedSize = chunkSize + (chunkSize.isOdd ? 1 : 0);
      final nextOffset = payloadStart + paddedSize;
      if (nextOffset <= offset) break;
      offset = nextOffset;
    }

    if (audioFormat != 1) {
      throw FormatException('仅支持 PCM WAV（当前格式码=$audioFormat）');
    }
    if (bitsPerSample != 16 ||
        channels == null ||
        channels <= 0 ||
        sampleRate == null ||
        sampleRate <= 0) {
      throw const FormatException('WAV fmt 参数非法或非 16-bit PCM');
    }
    if (dataOffset == null || dataLength == null || dataLength <= 0) {
      throw const FormatException('WAV 缺少有效 data 音频段');
    }

    final bytesPerFrame = channels * 2;
    final frameCount = dataLength ~/ bytesPerFrame;
    final samples = Float32List(frameCount);
    for (var i = 0; i < frameCount; i++) {
      final frameStart = dataOffset + i * bytesPerFrame;
      if (channels == 1) {
        final sample = data.getInt16(frameStart, Endian.little);
        samples[i] = (sample / 32768.0).clamp(-1.0, 1.0);
      } else {
        var sum = 0.0;
        for (var ch = 0; ch < channels; ch++) {
          sum += data.getInt16(frameStart + ch * 2, Endian.little) / 32768.0;
        }
        samples[i] = (sum / channels).clamp(-1.0, 1.0);
      }
    }

    final durationMs = ((frameCount * 1000) / sampleRate).round();
    return ParsedWavAudio(
      sampleRate: sampleRate,
      channels: channels,
      samplesFloat32: samples,
      durationMs: durationMs,
    );
  }

  /// 将单声道 16-bit PCM 样本编码为标准 44 字节头 WAV
  static Uint8List encodePcm16ToWav(
    Int16List pcm, {
    int sampleRate = 16000,
  }) {
    final dataSize = pcm.length * 2;
    final out = Uint8List(44 + dataSize);
    final bd = ByteData.view(out.buffer);
    _writeAscii(out, 0, 'RIFF');
    bd.setUint32(4, 36 + dataSize, Endian.little);
    _writeAscii(out, 8, 'WAVE');
    _writeAscii(out, 12, 'fmt ');
    bd.setUint32(16, 16, Endian.little);
    bd.setUint16(20, 1, Endian.little);
    bd.setUint16(22, 1, Endian.little);
    bd.setUint32(24, sampleRate, Endian.little);
    bd.setUint32(28, sampleRate * 2, Endian.little);
    bd.setUint16(32, 2, Endian.little);
    bd.setUint16(34, 16, Endian.little);
    _writeAscii(out, 36, 'data');
    bd.setUint32(40, dataSize, Endian.little);
    for (var i = 0; i < pcm.length; i++) {
      bd.setInt16(44 + i * 2, pcm[i], Endian.little);
    }
    return out;
  }

  /// 构造标准 16kHz 单声道 16-bit 静音 WAV（供自定义 STT 接口连通测试使用）
  static Uint8List buildSilentWavBytes({
    int durationMs = 500,
    int sampleRate = 16000,
  }) {
    final count = math.max(1, (sampleRate * durationMs) ~/ 1000);
    return encodePcm16ToWav(Int16List(count), sampleRate: sampleRate);
  }

  /// 评估音量能量并裁剪首尾静音（保留 200ms 缓冲，避免过度截断首尾音素）
  static WaveformInspectResult trimAndInspectWaveform(
    Float32List samples, {
    int sampleRate = 16000,
    double silenceRmsThreshold = 0.0015,
    double silencePeakThreshold = 0.005,
    double trimSampleThreshold = 0.012,
  }) {
    if (samples.isEmpty) {
      return WaveformInspectResult(
        samples: samples,
        rms: 0,
        peak: 0,
        isSilent: true,
      );
    }

    var sumSq = 0.0;
    var peak = 0.0;
    var firstVoice = -1;
    var lastVoice = -1;

    for (var i = 0; i < samples.length; i++) {
      final v = samples[i];
      final absV = v.abs();
      sumSq += v * v;
      if (absV > peak) peak = absV;
      if (absV >= trimSampleThreshold) {
        if (firstVoice == -1) firstVoice = i;
        lastVoice = i;
      }
    }

    final rms = math.sqrt(sumSq / samples.length);
    final isSilent = rms < silenceRmsThreshold && peak < silencePeakThreshold;
    if (isSilent || firstVoice == -1 || lastVoice < firstVoice) {
      return WaveformInspectResult(
        samples: samples,
        rms: rms,
        peak: peak,
        isSilent: true,
      );
    }

    final padSamples = (sampleRate * 200) ~/ 1000;
    final start = math.max(0, firstVoice - padSamples);
    final end = math.min(samples.length, lastVoice + padSamples + 1);
    final trimmed = (start == 0 && end == samples.length)
        ? samples
        : Float32List.sublistView(samples, start, end);

    return WaveformInspectResult(
      samples: trimmed,
      rms: rms,
      peak: peak,
      isSilent: false,
    );
  }

  /// 清理 SenseVoice 输出中的语言/情绪/事件控制标记（如 `<|zh|><|NEUTRAL|><|Speech|>`）
  static String cleanSenseVoiceTranscript(String raw) {
    if (raw.isEmpty) return '';
    return raw
        .replaceAll(_senseVoiceTagPattern, ' ')
        .replaceAll(_multiSpacePattern, ' ')
        .trim();
  }

  static bool _asciiEquals(Uint8List bytes, int offset, String target) {
    if (offset + target.length > bytes.length) return false;
    for (var i = 0; i < target.length; i++) {
      if (bytes[offset + i] != target.codeUnitAt(i)) return false;
    }
    return true;
  }

  static void _writeAscii(Uint8List bytes, int offset, String value) {
    for (var i = 0; i < value.length; i++) {
      bytes[offset + i] = value.codeUnitAt(i);
    }
  }
}

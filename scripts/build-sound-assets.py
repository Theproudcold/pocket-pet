#!/usr/bin/env python3
"""
Pocket Pet · 方向 A「温润窑瓷微声」确定性音频资产合成器

纯 Python 标准库实现（零外部 DSP 依赖），基于物理建模多模态阻尼正弦合成：
- 瓷釉叩击模态比（[1.0, 2.756, 5.404]）呈现温润白瓷微鸣
- 暖琥珀陶铃泛音（[1.0, 2.0, 3.01, 4.18]）呈现克制清透提示音
- 五声音阶（C5-D5-E5-G5-A5-C6-D6-E6）确保连击与庆贺零刺耳、零不协和
- 软包络起音（>=2ms）与 120Hz 高通清洗，避免手机微扬声器破音或爆音

输出目录：apps/mobile/assets/sounds/sfx_<wire_key>.wav + manifest.json
"""

from __future__ import annotations

import hashlib
import json
import math
import struct
import wave
from pathlib import Path
from typing import Callable

SAMPLE_RATE = 44100
MAX_INT16 = 32767
# 方向 A 峰值响度上限（-6 dBFS ≈ 0.501），克制温润不突兀
CEILING_LINEAR = 0.50


def _lcg_noise(seed: int, length: int) -> list[float]:
    """确定性白噪声序列（[-1.0, 1.0]），确保跨机器生成字节级一致的 WAV。"""
    state = seed & 0xFFFFFFFF
    out: list[float] = []
    for _ in range(length):
        state = (1664525 * state + 1013904223) & 0xFFFFFFFF
        out.append(((state / 0xFFFFFFFF) * 2.0) - 1.0)
    return out


def _one_pole_highpass(samples: list[float], cutoff_hz: float) -> list[float]:
    if not samples or cutoff_hz <= 0:
        return samples
    rc = 1.0 / (2.0 * math.pi * cutoff_hz)
    dt = 1.0 / SAMPLE_RATE
    alpha = rc / (rc + dt)
    out = [0.0] * len(samples)
    prev_y = 0.0
    prev_x = samples[0]
    for i, x in enumerate(samples):
        y = alpha * (prev_y + x - prev_x)
        out[i] = y
        prev_y = y
        prev_x = x
    return out


def _one_pole_lowpass(samples: list[float], cutoff_hz: float) -> list[float]:
    if not samples or cutoff_hz <= 0:
        return samples
    rc = 1.0 / (2.0 * math.pi * cutoff_hz)
    dt = 1.0 / SAMPLE_RATE
    alpha = dt / (rc + dt)
    out = [0.0] * len(samples)
    y = samples[0]
    for i, x in enumerate(samples):
        y = y + alpha * (x - y)
        out[i] = y
    return out


def _fade_edges(samples: list[float], fade_in_ms: float = 3.0, fade_out_ms: float = 12.0) -> None:
    n = len(samples)
    fin = min(n, max(1, int(SAMPLE_RATE * fade_in_ms / 1000.0)))
    fout = min(n, max(1, int(SAMPLE_RATE * fade_out_ms / 1000.0)))
    for i in range(fin):
        samples[i] *= 0.5 * (1.0 - math.cos(math.pi * i / fin))
    for i in range(fout):
        idx = n - 1 - i
        samples[idx] *= 0.5 * (1.0 - math.cos(math.pi * i / fout))


def _add_modal_strike(
    buf: list[float],
    start_s: float,
    base_hz: float,
    amp: float,
    decay_s: float,
    ratios: list[tuple[float, float, float]],
    pitch_glide: float = 0.0,
    attack_ms: float = 2.5,
    noise_amp: float = 0.0,
    noise_seed: int = 1,
) -> None:
    """
    叠加一次物理建模打击音：
    - ratios: [(倍频比, 相对振幅, 相对衰减倍率), ...]
    - pitch_glide: 起音瞬态轻微滑音比例（如 +0.025 模拟瓷釉弹性上扬）
    """
    start_idx = int(start_s * SAMPLE_RATE)
    dur_s = min(decay_s * 5.8 + 0.04, 1.4)
    count = int(dur_s * SAMPLE_RATE)
    if start_idx >= len(buf):
        return
    end_idx = min(len(buf), start_idx + count)
    n = end_idx - start_idx
    if n <= 0:
        return

    attack_s = max(0.001, attack_ms / 1000.0)
    noise = _lcg_noise(noise_seed, min(n, int(0.022 * SAMPLE_RATE))) if noise_amp > 0 else []
    if noise:
        noise = _one_pole_lowpass(noise, min(4200.0, base_hz * 3.8))

    for i in range(n):
        t = i / SAMPLE_RATE
        env_attack = 1.0 - math.exp(-t / attack_s)
        sample = 0.0
        for ratio, rel_amp, decay_mul in ratios:
            d = max(0.008, decay_s * decay_mul)
            env = math.exp(-t / d)
            if env < 1e-4:
                continue
            freq = base_hz * ratio
            # 积分相位以支持平滑瞬态微滑音
            if pitch_glide != 0.0:
                glide_tau = 0.028
                phase = 2.0 * math.pi * freq * (t + pitch_glide * glide_tau * (1.0 - math.exp(-t / glide_tau)))
            else:
                phase = 2.0 * math.pi * freq * t
            sample += rel_amp * env * math.sin(phase)

        if i < len(noise):
            n_env = math.exp(-t / 0.0045)
            sample += noise_amp * n_env * noise[i]

        buf[start_idx + i] += amp * env_attack * sample


# 常用陶瓷 / 木石 / 陶铃模态配比
CERAMIC_MODES = [
    (1.000, 1.00, 1.00),
    (2.756, 0.28, 0.48),
    (5.404, 0.08, 0.22),
]

KILN_BELL_MODES = [
    (1.000, 1.00, 1.00),
    (2.000, 0.36, 0.68),
    (3.012, 0.14, 0.42),
    (4.180, 0.05, 0.24),
]

WARM_WOOD_MODES = [
    (1.000, 1.00, 1.00),
    (1.585, 0.32, 0.42),
    (2.910, 0.09, 0.20),
]

WATER_GLAZE_MODES = [
    (1.000, 1.00, 1.00),
    (2.004, 0.24, 0.60),
    (3.480, 0.09, 0.32),
]


def _make_buf(duration_ms: int) -> list[float]:
    return [0.0] * int(SAMPLE_RATE * duration_ms / 1000.0)


def _synth_pet_tap() -> list[float]:
    """轻触抚摸：指腹轻叩哑光白瓷的温润清音（C5 523.25 Hz）。"""
    buf = _make_buf(130)
    _add_modal_strike(
        buf, 0.004, 523.25, 0.90, 0.028, CERAMIC_MODES,
        pitch_glide=0.025, attack_ms=2.2, noise_amp=0.14, noise_seed=11,
    )
    return buf


def _synth_combo_tick(hz: float, duration_ms: int, seed: int, double_hit: bool = False, sparkle: bool = False) -> list[float]:
    buf = _make_buf(duration_ms)
    _add_modal_strike(
        buf, 0.003, hz, 0.88, 0.032, CERAMIC_MODES,
        pitch_glide=0.03, attack_ms=2.0, noise_amp=0.12, noise_seed=seed,
    )
    if double_hit:
        _add_modal_strike(
            buf, 0.044, hz * 1.122, 0.72, 0.036, KILN_BELL_MODES,
            pitch_glide=0.02, attack_ms=2.2, noise_amp=0.08, noise_seed=seed + 3,
        )
    if sparkle:
        _add_modal_strike(
            buf, 0.056, hz * 1.5, 0.52, 0.055, KILN_BELL_MODES,
            pitch_glide=0.01, attack_ms=3.0, noise_amp=0.0, noise_seed=seed + 7,
        )
    return buf


def _synth_pet_combo() -> list[float]:
    """连戳撒娇：双音雀鸣瓷铃（E5 -> A5）。"""
    buf = _make_buf(250)
    _add_modal_strike(buf, 0.004, 659.25, 0.78, 0.042, CERAMIC_MODES, pitch_glide=0.045, noise_amp=0.10, noise_seed=21)
    _add_modal_strike(buf, 0.068, 880.00, 0.92, 0.058, KILN_BELL_MODES, pitch_glide=0.035, noise_amp=0.08, noise_seed=22)
    return buf


def _synth_care_feed() -> list[float]:
    """喂食照料：瓷碗轻碰 + 两拍温润咀嚼满足音。"""
    buf = _make_buf(290)
    _add_modal_strike(buf, 0.005, 440.00, 0.75, 0.030, WARM_WOOD_MODES, pitch_glide=0.02, noise_amp=0.14, noise_seed=31)
    _add_modal_strike(buf, 0.095, 587.33, 0.84, 0.036, CERAMIC_MODES, pitch_glide=0.04, noise_amp=0.10, noise_seed=32)
    _add_modal_strike(buf, 0.165, 659.25, 0.62, 0.045, KILN_BELL_MODES, pitch_glide=0.02, noise_amp=0.04, noise_seed=33)
    return buf


def _synth_care_clean() -> list[float]:
    """深度清洁：水釉轻滴 + 清澈泛音上滑（G5 -> C6 -> E6）。"""
    buf = _make_buf(320)
    _add_modal_strike(buf, 0.004, 783.99, 0.65, 0.035, WATER_GLAZE_MODES, pitch_glide=0.09, attack_ms=3.0, noise_amp=0.06, noise_seed=41)
    _add_modal_strike(buf, 0.058, 1046.50, 0.76, 0.048, WATER_GLAZE_MODES, pitch_glide=0.07, attack_ms=3.0, noise_amp=0.04, noise_seed=42)
    _add_modal_strike(buf, 0.125, 1318.51, 0.56, 0.065, KILN_BELL_MODES, pitch_glide=0.03, attack_ms=3.5, noise_amp=0.0, noise_seed=43)
    return buf


def _synth_coin_drop() -> list[float]:
    """金币入袋：釉瓷三连清脆落袋（G5 -> B5 -> D6）。"""
    buf = _make_buf(340)
    _add_modal_strike(buf, 0.004, 783.99, 0.74, 0.036, KILN_BELL_MODES, pitch_glide=0.015, noise_amp=0.08, noise_seed=51)
    _add_modal_strike(buf, 0.054, 987.77, 0.80, 0.044, KILN_BELL_MODES, pitch_glide=0.015, noise_amp=0.07, noise_seed=52)
    _add_modal_strike(buf, 0.108, 1174.66, 0.92, 0.072, KILN_BELL_MODES, pitch_glide=0.010, noise_amp=0.06, noise_seed=53)
    return buf


def _synth_hold_tick(hz: float, decay_s: float, seed: int) -> list[float]:
    buf = _make_buf(95)
    _add_modal_strike(
        buf, 0.003, hz, 0.85, decay_s, WARM_WOOD_MODES,
        pitch_glide=0.015, attack_ms=1.8, noise_amp=0.16, noise_seed=seed,
    )
    return buf


def _synth_hold_confirm() -> list[float]:
    """高危确认锁定：低沉木石锚点 + 笃定窑瓷五度合鸣（C4 + C5/G5）。"""
    buf = _make_buf(340)
    _add_modal_strike(buf, 0.004, 261.63, 0.82, 0.042, WARM_WOOD_MODES, attack_ms=2.0, noise_amp=0.16, noise_seed=61)
    _add_modal_strike(buf, 0.078, 523.25, 0.86, 0.078, KILN_BELL_MODES, attack_ms=3.0, noise_amp=0.06, noise_seed=62)
    _add_modal_strike(buf, 0.084, 783.99, 0.56, 0.088, KILN_BELL_MODES, attack_ms=3.5, noise_amp=0.0, noise_seed=63)
    return buf


def _synth_decision_arrive() -> list[float]:
    """常规待拍板到达：柔和暖琥珀双音轻唤（C5 -> G5）。"""
    buf = _make_buf(380)
    _add_modal_strike(buf, 0.006, 523.25, 0.74, 0.065, KILN_BELL_MODES, attack_ms=4.0, noise_amp=0.04, noise_seed=71)
    _add_modal_strike(buf, 0.115, 783.99, 0.88, 0.095, KILN_BELL_MODES, attack_ms=4.0, noise_amp=0.03, noise_seed=72)
    return buf


def _synth_decision_high_risk() -> list[float]:
    """高危待拍板提示：克制沉稳的低音双叩（E4 -> B3），庄重不刺耳。"""
    buf = _make_buf(360)
    _add_modal_strike(buf, 0.005, 329.63, 0.86, 0.055, WARM_WOOD_MODES, attack_ms=2.5, noise_amp=0.12, noise_seed=81)
    _add_modal_strike(buf, 0.115, 246.94, 0.92, 0.080, WARM_WOOD_MODES, attack_ms=2.5, noise_amp=0.12, noise_seed=82)
    _add_modal_strike(buf, 0.115, 493.88, 0.28, 0.055, CERAMIC_MODES, attack_ms=3.5, noise_amp=0.0, noise_seed=83)
    return buf


def _synth_decision_deny() -> list[float]:
    """拒绝 / 取消 / 缺货：柔和下沉木石轻顿（D4 -> A3）。"""
    buf = _make_buf(220)
    _add_modal_strike(buf, 0.004, 293.66, 0.78, 0.032, WARM_WOOD_MODES, pitch_glide=-0.03, attack_ms=2.5, noise_amp=0.12, noise_seed=91)
    _add_modal_strike(buf, 0.088, 220.00, 0.72, 0.042, WARM_WOOD_MODES, pitch_glide=-0.02, attack_ms=2.5, noise_amp=0.10, noise_seed=92)
    return buf


def _synth_sick_shiver() -> list[float]:
    """虚弱轻颤：空灵柔和的低频双轻响（A3 轻颤）。"""
    buf = _make_buf(270)
    _add_modal_strike(buf, 0.006, 220.00, 0.62, 0.036, CERAMIC_MODES, pitch_glide=-0.025, attack_ms=4.5, noise_amp=0.04, noise_seed=101)
    _add_modal_strike(buf, 0.105, 207.65, 0.56, 0.048, CERAMIC_MODES, pitch_glide=-0.02, attack_ms=4.5, noise_amp=0.03, noise_seed=102)
    return buf


def _synth_level_up() -> list[float]:
    """成长晋级 / 成就解锁：五声窑瓷清雅琶音（C5-E5-G5-A5-C6）+ 暖尾韵。"""
    buf = _make_buf(820)
    notes = [
        (0.006, 523.25, 0.66, 0.085),
        (0.088, 659.25, 0.72, 0.095),
        (0.172, 783.99, 0.78, 0.110),
        (0.258, 880.00, 0.80, 0.120),
        (0.352, 1046.50, 0.94, 0.175),
    ]
    for idx, (t_s, hz, amp, dec) in enumerate(notes):
        _add_modal_strike(
            buf, t_s, hz, amp, dec, KILN_BELL_MODES,
            pitch_glide=0.01, attack_ms=3.5, noise_amp=0.04, noise_seed=111 + idx,
        )
    # 尾韵补一层极轻的高八度谐音
    _add_modal_strike(buf, 0.360, 1567.98, 0.28, 0.165, KILN_BELL_MODES, attack_ms=6.0, noise_amp=0.0, noise_seed=119)
    return buf


def _synth_sync_pulse() -> list[float]:
    """Mac 连线 / 跨端同步握手：轻透双音晶体脉冲（G5 -> C6）。"""
    buf = _make_buf(250)
    _add_modal_strike(buf, 0.005, 783.99, 0.64, 0.042, KILN_BELL_MODES, attack_ms=3.5, noise_amp=0.03, noise_seed=121)
    _add_modal_strike(buf, 0.072, 1046.50, 0.76, 0.064, KILN_BELL_MODES, attack_ms=3.5, noise_amp=0.02, noise_seed=122)
    return buf


SOUND_SPECS: list[tuple[str, str, str, Callable[[], list[float]]]] = [
    ("pet_tap", "轻触瓷音", "interaction", _synth_pet_tap),
    ("combo_tick_t2", "连击升温", "interaction", lambda: _synth_combo_tick(587.33, 130, 12)),
    ("combo_tick_t3", "琥珀连击", "interaction", lambda: _synth_combo_tick(659.25, 140, 13)),
    ("combo_tick_t4", "窑火连击", "interaction", lambda: _synth_combo_tick(783.99, 160, 14, double_hit=True)),
    ("combo_tick_t5", "满格清响", "interaction", lambda: _synth_combo_tick(880.00, 190, 15, double_hit=True, sparkle=True)),
    ("pet_combo", "连戳撒娇", "interaction", _synth_pet_combo),
    ("care_feed", "喂食满足", "interaction", _synth_care_feed),
    ("care_clean", "水釉清洁", "interaction", _synth_care_clean),
    ("coin_drop", "金币落袋", "celebration", _synth_coin_drop),
    ("hold_tick_light", "蓄力刻度·轻", "decision", lambda: _synth_hold_tick(349.23, 0.018, 64)),
    ("hold_tick_medium", "蓄力刻度·中", "decision", lambda: _synth_hold_tick(440.00, 0.020, 65)),
    ("hold_tick_strong", "蓄力刻度·强", "decision", lambda: _synth_hold_tick(523.25, 0.022, 66)),
    ("hold_confirm", "高危确认锁定", "decision", _synth_hold_confirm),
    ("decision_arrive", "待拍板轻唤", "decision", _synth_decision_arrive),
    ("decision_high_risk", "高危双叩警示", "decision", _synth_decision_high_risk),
    ("decision_deny", "拒绝与取消", "decision", _synth_decision_deny),
    ("sick_shiver", "虚弱轻颤", "interaction", _synth_sick_shiver),
    ("level_up", "成长晋级清响", "celebration", _synth_level_up),
    ("sync_pulse", "跨端连线握手", "decision", _synth_sync_pulse),
]


def _finalize_pcm(raw: list[float]) -> tuple[bytes, float]:
    # 120Hz 高通滤除直流偏置与浑浊低频，保护手机微扬声器清晰度
    filtered = _one_pole_highpass(raw, 120.0)
    _fade_edges(filtered, fade_in_ms=2.5, fade_out_ms=14.0)
    peak = max((abs(v) for v in filtered), default=0.0)
    scale = (CEILING_LINEAR / peak) if peak > 1e-6 else 1.0
    pcm_values = [
        max(-MAX_INT16, min(MAX_INT16, int(round(v * scale * MAX_INT16))))
        for v in filtered
    ]
    actual_peak = max((abs(v) / MAX_INT16 for v in pcm_values), default=0.0)
    peak_dbfs = 20.0 * math.log10(max(actual_peak, 1e-6))
    return struct.pack(f"<{len(pcm_values)}h", *pcm_values), round(peak_dbfs, 2)


def main() -> None:
    repo_root = Path(__file__).resolve().parent.parent
    out_dir = repo_root / "apps" / "mobile" / "assets" / "sounds"
    out_dir.mkdir(parents=True, exist_ok=True)

    manifest_entries: list[dict[str, object]] = []
    total_bytes = 0

    for wire_key, label, category, synth_fn in SOUND_SPECS:
        samples = synth_fn()
        pcm_bytes, peak_dbfs = _finalize_pcm(samples)
        filename = f"sfx_{wire_key}.wav"
        target_path = out_dir / filename
        with wave.open(str(target_path), "wb") as wf:
            wf.setnchannels(1)
            wf.setsampwidth(2)
            wf.setframerate(SAMPLE_RATE)
            wf.writeframes(pcm_bytes)

        raw_bytes = target_path.read_bytes()
        total_bytes += len(raw_bytes)
        manifest_entries.append(
            {
                "key": wire_key,
                "label": label,
                "category": category,
                "file": filename,
                "durationMs": round(len(samples) * 1000.0 / SAMPLE_RATE),
                "bytes": len(raw_bytes),
                "peakDbfs": peak_dbfs,
                "sha256": hashlib.sha256(raw_bytes).hexdigest()[:16],
            }
        )

    manifest = {
        "schemaVersion": 1,
        "aesthetic": "direction-a-warm-ceramic",
        "sampleRate": SAMPLE_RATE,
        "channels": 1,
        "bitDepth": 16,
        "ceilingDbfs": -6.0,
        "totalBytes": total_bytes,
        "cues": manifest_entries,
    }
    (out_dir / "manifest.json").write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    print(
        f"[build-sound-assets] Generated {len(manifest_entries)} cues "
        f"({total_bytes / 1024:.1f} KB total) -> {out_dir}"
    )


if __name__ == "__main__":
    main()

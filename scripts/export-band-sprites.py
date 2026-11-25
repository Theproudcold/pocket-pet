#!/usr/bin/env python3
"""
从主屏 3D 磨砂陶瓷主体底图（apps/mobile/assets/pet/body_*.png）合成导出
小米手环 9 / 9 Pro / 10（Xiaomi Vela OS）所需的 10 张 144×144 轻量化表情静帧 + 96×96 应用图标。

红线约束（docs/XIAOMI_BAND_DESIGN.md §5.3）：
- 单张表情静帧 <= 12 KB，10 张总体积 <= 150 KB，严控最终 .rpk <= 500 KB；
- 透明背景 + 纯黑 OLED 清晰轮廓，零 Rive WASM 依赖。
"""

from __future__ import annotations

import argparse
from pathlib import Path
from PIL import Image, ImageDraw

REPO_ROOT = Path(__file__).resolve().parent.parent
PET_ASSETS_DIR = REPO_ROOT / "apps/mobile/assets/pet"
DEFAULT_SPRITES_DIR = REPO_ROOT / "apps/band/vela/src/common/sprites"
DEFAULT_ICON_PATH = REPO_ROOT / "apps/band/vela/src/common/icon.png"

SPRITE_SIZE = 144
ICON_SIZE = 96
MAX_SINGLE_BYTES = 12 * 1024
MAX_TOTAL_BYTES = 150 * 1024

INK_EYE = (28, 27, 26, 255)
WHITE_SPEC = (255, 255, 255, 235)
AMBER = (217, 119, 54, 255)
AMBER_SOFT = (217, 119, 54, 88)
DANGER = (214, 69, 69, 255)
WARM_TEAR = (165, 195, 212, 220)


def fit_body(path: Path, size: int, scale: float = 0.84, y_offset: int = 4) -> Image.Image:
    src = Image.open(path).convert("RGBA")
    bbox = src.getbbox()
    if bbox:
        src = src.crop(bbox)
    target = int(round(size * scale))
    src.thumbnail((target, target), Image.Resampling.LANCZOS)
    canvas = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    px = (size - src.width) // 2
    py = (size - src.height) // 2 + y_offset
    canvas.alpha_composite(src, (px, py))
    return canvas


def draw_face(img: Image.Image, mood: str) -> Image.Image:
    """在 144×144 陶瓷主体上以超采样绘制清晰克制的方向 A 动态表情五官。"""
    s = 2
    overlay = Image.new("RGBA", (SPRITE_SIZE * s, SPRITE_SIZE * s), (0, 0, 0, 0))
    d = ImageDraw.Draw(overlay)

    cx = 72 * s
    ey = 72 * s
    lx = 56 * s
    rx = 88 * s

    # 淡淡暖琥珀腮红（非 sick 态）
    if mood != "sick":
        d.ellipse((lx - 15, ey + 10, lx - 1, ey + 21), fill=AMBER_SOFT)
        d.ellipse((rx + 1, ey + 10, rx + 15, ey + 21), fill=AMBER_SOFT)

    if mood == "happy":
        d.arc((lx - 10, ey - 8, lx + 10, ey + 10), 195, 345, fill=INK_EYE, width=6)
        d.arc((rx - 10, ey - 8, rx + 10, ey + 10), 195, 345, fill=INK_EYE, width=6)
        d.polygon([(cx - 8, ey + 12), (cx + 8, ey + 12), (cx, ey + 22)], fill=AMBER)
    elif mood == "sleepy":
        d.line((lx - 10, ey + 1, lx + 10, ey + 1), fill=INK_EYE, width=5)
        d.line((rx - 10, ey + 1, rx + 10, ey + 1), fill=INK_EYE, width=5)
        d.ellipse((cx - 6, ey + 13, cx + 6, ey + 19), fill=AMBER)
        # 右上角柔和休眠点
        d.ellipse((106 * s, 26 * s, 114 * s, 34 * s), fill=(247, 246, 242, 180))
        d.ellipse((118 * s, 18 * s, 124 * s, 24 * s), fill=(247, 246, 242, 120))
    elif mood == "sick":
        for x in (lx, rx):
            d.line((x - 8, ey - 7, x + 8, ey + 7), fill=INK_EYE, width=5)
            d.line((x + 8, ey - 7, x - 8, ey + 7), fill=INK_EYE, width=5)
        d.arc((cx - 8, ey + 14, cx + 8, ey + 24), 200, 340, fill=DANGER, width=4)
        # 顶角极克制朱红提醒点
        d.ellipse((106 * s, 22 * s, 120 * s, 36 * s), fill=DANGER)
    elif mood == "hungry":
        for x in (lx, rx):
            d.ellipse((x - 9, ey - 9, x + 9, ey + 9), fill=INK_EYE)
            d.ellipse((x - 4, ey - 6, x + 2, ey), fill=WHITE_SPEC)
        d.ellipse((cx - 8, ey + 11, cx + 8, ey + 25), fill=AMBER)
        d.ellipse((rx + 12, ey - 10, rx + 19, ey - 1), fill=WARM_TEAR)
    elif mood == "working":
        for x in (lx, rx):
            d.ellipse((x - 8, ey - 7, x + 8, ey + 8), fill=INK_EYE)
            d.ellipse((x - 3, ey - 5, x + 2, ey), fill=WHITE_SPEC)
            # 轻巧专注圆框镜感
            d.ellipse((x - 13, ey - 12, x + 13, ey + 13), outline=AMBER, width=3)
        d.line((lx + 13, ey, rx - 13, ey), fill=AMBER, width=3)
        d.ellipse((cx - 6, ey + 13, cx + 6, ey + 20), fill=AMBER)
    elif mood == "waiting":
        for x in (lx, rx):
            d.ellipse((x - 9, ey - 10, x + 9, ey + 8), fill=INK_EYE)
            d.ellipse((x - 3, ey - 7, x + 3, ey - 1), fill=WHITE_SPEC)
        d.polygon([(cx - 8, ey + 12), (cx + 8, ey + 12), (cx, ey + 24)], fill=AMBER)
        # 顶部暖琥珀待拍板微光点
        d.ellipse((cx - 10, 14 * s, cx + 10, 34 * s), fill=AMBER)
    elif mood == "listening":
        for x in (lx, rx):
            d.ellipse((x - 8, ey - 9, x + 8, ey + 8), fill=INK_EYE)
            d.ellipse((x - 3, ey - 6, x + 2, ey - 1), fill=WHITE_SPEC)
        d.ellipse((cx - 6, ey + 13, cx + 6, ey + 20), fill=AMBER)
        # 两侧极简声波弧线
        d.arc((18 * s, 50 * s, 40 * s, 92 * s), 135, 225, fill=AMBER, width=5)
        d.arc((104 * s, 50 * s, 126 * s, 92 * s), 315, 45, fill=AMBER, width=5)
    elif mood == "speaking":
        for x in (lx, rx):
            d.ellipse((x - 8, ey - 8, x + 8, ey + 8), fill=INK_EYE)
            d.ellipse((x - 3, ey - 5, x + 2, ey), fill=WHITE_SPEC)
        d.ellipse((cx - 10, ey + 11, cx + 10, ey + 26), fill=AMBER)
        d.arc((104 * s, 44 * s, 130 * s, 84 * s), 310, 50, fill=AMBER, width=5)
    else:
        # idle
        for x in (lx, rx):
            d.ellipse((x - 8, ey - 8, x + 8, ey + 8), fill=INK_EYE)
            d.ellipse((x - 3, ey - 5, x + 2, ey), fill=WHITE_SPEC)
        d.ellipse((cx - 7, ey + 12, cx + 7, ey + 20), fill=AMBER)

    down = overlay.resize((SPRITE_SIZE, SPRITE_SIZE), Image.Resampling.LANCZOS)
    result = img.copy()
    result.alpha_composite(down)
    return result


def save_quantized_png(img: Image.Image, target_path: Path, colors: int = 96) -> int:
    """量化为带透明通道的索引色 PNG，在保证磨砂陶瓷平滑过渡的前提下将单张压至 <= 12 KB。"""
    quantized = img.quantize(colors=colors, method=Image.Quantize.FASTOCTREE, dither=Image.Dither.NONE)
    target_path.parent.mkdir(parents=True, exist_ok=True)
    quantized.save(target_path, format="PNG", optimize=True)
    size = target_path.stat().st_size
    if size > MAX_SINGLE_BYTES and colors > 48:
        return save_quantized_png(img, target_path, colors=colors - 24)
    return size


def export_all(sprites_dir: Path, icon_path: Path) -> None:
    adult_path = PET_ASSETS_DIR / "body_adult_plain.png"
    egg_path = PET_ASSETS_DIR / "body_egg.png"
    if not adult_path.exists() or not egg_path.exists():
        raise FileNotFoundError(
            f"缺少主屏 3D 陶瓷底图：{adult_path} 或 {egg_path}"
        )

    adult_base = fit_body(adult_path, SPRITE_SIZE, scale=0.86, y_offset=4)
    egg_base = fit_body(egg_path, SPRITE_SIZE, scale=0.80, y_offset=4)

    moods = (
        "idle",
        "happy",
        "hungry",
        "sleepy",
        "sick",
        "working",
        "waiting",
        "listening",
        "speaking",
    )

    total_bytes = 0
    for mood in moods:
        frame = draw_face(adult_base, mood)
        size = save_quantized_png(frame, sprites_dir / f"{mood}.png", colors=96)
        total_bytes += size
        if size > MAX_SINGLE_BYTES:
            raise RuntimeError(f"{mood}.png 超出单张 12 KB 红线: {size} B")

    # 雏蛋静帧：加一点暖琥珀微光标记
    egg_frame = egg_base.copy()
    egg_size = save_quantized_png(egg_frame, sprites_dir / "egg.png", colors=80)
    total_bytes += egg_size
    if egg_size > MAX_SINGLE_BYTES:
        raise RuntimeError(f"egg.png 超出单张 12 KB 红线: {egg_size} B")

    if total_bytes > MAX_TOTAL_BYTES:
        raise RuntimeError(f"手环表情静帧总体积超限: {total_bytes} B > {MAX_TOTAL_BYTES} B")

    # 同步导出 96×96 应用图标（纯黑圆底 + 居中釉丸 idle 帧）
    icon_canvas = Image.new("RGBA", (ICON_SIZE, ICON_SIZE), (0, 0, 0, 255))
    idle_small = draw_face(adult_base, "idle").resize(
        (ICON_SIZE - 12, ICON_SIZE - 12), Image.Resampling.LANCZOS
    )
    icon_canvas.alpha_composite(idle_small, (6, 6))
    icon_size = save_quantized_png(icon_canvas, icon_path, colors=80)

    print(
        f"[ok] 已导出 10 张 144×144 手环静帧至 {sprites_dir}（总计 {total_bytes / 1024:.1f} KB / 150 KB），"
        f"图标 {icon_path.name} ({icon_size / 1024:.1f} KB)"
    )


def main() -> None:
    parser = argparse.ArgumentParser(description="导出小米手环 Vela 144×144 轻量化静帧资产")
    parser.add_argument("--sprites-dir", type=Path, default=DEFAULT_SPRITES_DIR)
    parser.add_argument("--icon-path", type=Path, default=DEFAULT_ICON_PATH)
    args = parser.parse_args()
    export_all(args.sprites_dir, args.icon_path)


if __name__ == "__main__":
    main()

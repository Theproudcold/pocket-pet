#!/usr/bin/env python3
"""
将 7 组釉丸 3D 磨砂陶瓷主体棚拍原图裁切为 512×512 透明底 PNG，
用于 Flutter 主屏高定分层主体渲染（与动态五官与 3D 配饰共用 172 单位坐标系）。
"""

from __future__ import annotations

import argparse
import json
import math
import shutil
from collections import deque
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter

REPO_ROOT = Path(__file__).resolve().parent.parent
DEFAULT_RAW_ARCHIVE_DIR = REPO_ROOT / "design/pet-concepts/generated"
DEFAULT_OUT_DIR = REPO_ROOT / "apps/mobile/assets/pet"
DEFAULT_QA_PATH = REPO_ROOT / ".cache/pet_3d_bodies_qa.png"

SPRITE_NAMES: tuple[str, ...] = (
    "body_egg",
    "body_baby",
    "body_teen",
    "body_adult_plain",
    "body_adult_ink",
    "body_adult_kintsugi",
    "body_adult_cloud",
)


def extract_foreground_rgba(img: Image.Image, bg_dist_threshold: float = 11.0) -> Image.Image:
    """从四条画布边界执行白底泛洪分割，并做边缘羽化与去白边净色。"""
    rgb = img.convert("RGB")
    w, h = rgb.size
    px = rgb.load()

    # 采样四个角落作为背景基准白（应对轻微 JPEG 量化偏差）
    corners = [px[0, 0], px[w - 1, 0], px[0, h - 1], px[w - 1, h - 1]]
    bg_r = sum(c[0] for c in corners) / 4.0
    bg_g = sum(c[1] for c in corners) / 4.0
    bg_b = sum(c[2] for c in corners) / 4.0

    def is_bg(r: int, g: int, b: int) -> bool:
        dr = r - bg_r
        dg = g - bg_g
        db = b - bg_b
        return math.sqrt(dr * dr + dg * dg + db * db) <= bg_dist_threshold

    bg_mask = bytearray(w * h)
    q: deque[tuple[int, int]] = deque()

    for x in range(w):
        for y in (0, h - 1):
            idx = y * w + x
            if not bg_mask[idx] and is_bg(*px[x, y]):
                bg_mask[idx] = 1
                q.append((x, y))
    for y in range(h):
        for x in (0, w - 1):
            idx = y * w + x
            if not bg_mask[idx] and is_bg(*px[x, y]):
                bg_mask[idx] = 1
                q.append((x, y))

    while q:
        cx, cy = q.popleft()
        for nx, ny in ((cx - 1, cy), (cx + 1, cy), (cx, cy - 1), (cx, cy + 1)):
            if 0 <= nx < w and 0 <= ny < h:
                idx = ny * w + nx
                if not bg_mask[idx] and is_bg(*px[nx, ny]):
                    bg_mask[idx] = 1
                    q.append((nx, ny))

    # 构造初始前景二值掩码（255 = 前景，0 = 背景）
    alpha = Image.new("L", (w, h), 255)
    apx = alpha.load()
    for y in range(h):
        row = y * w
        for x in range(w):
            if bg_mask[row + x]:
                apx[x, y] = 0

    # 1 像素轻微内缩再柔化，消除纯黑背屏底上的白边锯齿
    eroded = alpha.filter(ImageFilter.MinFilter(3))
    soft_alpha = eroded.filter(ImageFilter.GaussianBlur(radius=0.85))
    spx = soft_alpha.load()
    epx = eroded.load()

    rgba = Image.new("RGBA", (w, h))
    out_px = rgba.load()
    for y in range(h):
        row = y * w
        for x in range(w):
            r, g, b = px[x, y]
            if bg_mask[row + x]:
                a = 0
            else:
                a = spx[x, y]
                if epx[x, y] == 255:
                    a = max(a, 250)
                # 边缘半透明像素做轻微白底反混净色，避免黑底泛白晕
                if 0 < a < 245:
                    af = a / 255.0
                    # 反推去白边（限幅防噪点）
                    r = int(max(0, min(255, (r - (1.0 - af) * bg_r) / max(af, 0.35))))
                    g = int(max(0, min(255, (g - (1.0 - af) * bg_g) / max(af, 0.35))))
                    b = int(max(0, min(255, (b - (1.0 - af) * bg_b) / max(af, 0.35))))
            out_px[x, y] = (r, g, b, a)

    return rgba


def normalize_sprite(rgba: Image.Image, target_size: int = 512, pad_ratio: float = 0.04) -> tuple[Image.Image, dict]:
    """按非透明内容包围盒居中缩放到统一 512×512 透明画布。"""
    alpha = rgba.getchannel("A")
    bbox = alpha.getbbox()
    if bbox is None:
        raise RuntimeError("Empty foreground after background removal")
    cropped = rgba.crop(bbox)
    cw, ch = cropped.size
    inner = int(round(target_size * (1.0 - pad_ratio * 2)))
    scale = min(inner / cw, inner / ch)
    nw = max(1, int(round(cw * scale)))
    nh = max(1, int(round(ch * scale)))
    resized = cropped.resize((nw, nh), Image.Resampling.LANCZOS)

    canvas = Image.new("RGBA", (target_size, target_size), (0, 0, 0, 0))
    ox = (target_size - nw) // 2
    oy = (target_size - nh) // 2
    canvas.paste(resized, (ox, oy), resized)

    norm_bbox = {
        "left": round(ox / target_size, 4),
        "top": round(oy / target_size, 4),
        "right": round((ox + nw) / target_size, 4),
        "bottom": round((oy + nh) / target_size, 4),
        "aspect": round(cw / ch, 4),
    }
    return canvas, norm_bbox


def build_qa_sheet(sprites: dict[str, Image.Image], qa_path: Path) -> None:
    """生成瓷白 (#F7F6F2) + 纯黑 (#000000) 双底对照预览图，直观检验抠图与边缘。"""
    qa_path.parent.mkdir(parents=True, exist_ok=True)
    names = list(sprites.keys())
    cell = 220
    margin = 16
    width = len(names) * (cell + margin) + margin
    height = 2 * (cell + margin) + margin + 32
    sheet = Image.new("RGB", (width, height), (235, 232, 226))
    draw = ImageDraw.Draw(sheet)

    for col, name in enumerate(names):
        sprite = sprites[name].resize((cell - 20, cell - 20), Image.Resampling.LANCZOS)
        x = margin + col * (cell + margin)
        # 上排：瓷白主屏底
        draw.rectangle([x, margin, x + cell, margin + cell], fill=(247, 246, 242))
        sheet.paste(sprite, (x + 10, margin + 10), sprite)
        # 下排：纯黑背屏底
        y2 = margin * 2 + cell
        draw.rectangle([x, y2, x + cell, y2 + cell], fill=(0, 0, 0))
        sheet.paste(sprite, (x + 10, y2 + 10), sprite)
        draw.text((x + 6, height - 24), name.replace("body_", ""), fill=(40, 38, 35))

    sheet.save(qa_path)


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="将 7 组釉丸 3D 陶瓷主体原图裁切为 512px 透明 PNG")
    parser.add_argument(
        "--raw-dir",
        type=Path,
        default=DEFAULT_RAW_ARCHIVE_DIR,
        help="原图目录（需含 body_*_raw.jpg，默认 design/pet-concepts/generated）",
    )
    parser.add_argument(
        "--out-dir",
        type=Path,
        default=DEFAULT_OUT_DIR,
        help="输出目录（默认 apps/mobile/assets/pet）",
    )
    parser.add_argument(
        "--qa-path",
        type=Path,
        default=DEFAULT_QA_PATH,
        help="双底 QA 对照图输出路径（默认 .cache/pet_3d_bodies_qa.png）",
    )
    return parser.parse_args()


def main() -> None:
    args = parse_args()
    raw_dir: Path = args.raw_dir
    out_dir: Path = args.out_dir
    qa_path: Path = args.qa_path
    out_dir.mkdir(parents=True, exist_ok=True)

    metadata: dict[str, dict] = {}
    sprites: dict[str, Image.Image] = {}

    for name in SPRITE_NAMES:
        archive_path = raw_dir / f"{name}_raw.jpg"
        if not archive_path.exists():
            raise FileNotFoundError(f"Missing source image: {archive_path}")

        img = Image.open(archive_path)
        # 白瓷亮部较接近纯白，使用 9.0 的精细阈值以完整保留顶部柔光边缘
        threshold = 13.0 if name == "body_adult_ink" else 9.0
        rgba = extract_foreground_rgba(img, bg_dist_threshold=threshold)
        normalized, norm_bbox = normalize_sprite(rgba, target_size=512, pad_ratio=0.04)

        out_path = out_dir / f"{name}.png"
        normalized.save(out_path, optimize=True)
        size_kb = round(out_path.stat().st_size / 1024.0, 1)
        metadata[name] = {
            "asset": f"assets/pet/{name}.png",
            "sizeKb": size_kb,
            "bbox": norm_bbox,
        }
        sprites[name] = normalized
        print(f"[ok] {name}.png -> {size_kb} KB, bbox={norm_bbox}")

    build_qa_sheet(sprites, qa_path)
    print(f"[qa] wrote {qa_path}")
    print(json.dumps(metadata, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()

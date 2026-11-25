#!/usr/bin/env python3
"""
将 2×3 棚拍服饰/微配饰总表切分并抠图为 6 张 512×512 透明底 PNG，
输出至 apps/mobile/assets/accessories/，同时打印每张图的归一化 bbox 供 PetAccessoryLayer 精确贴合。
"""

from __future__ import annotations

import argparse
import json
import math
from collections import deque
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter

REPO_ROOT = Path(__file__).resolve().parent.parent
DEFAULT_SHEET_PATH = REPO_ROOT / "design/pet-concepts/generated/accessories-3d-sheet-v2.jpg"
DEFAULT_OUT_DIR = REPO_ROOT / "apps/mobile/assets/accessories"
DEFAULT_QA_PATH = REPO_ROOT / ".cache/accessories_v2_qa.png"

# (row, col, asset_name, bg_dist_threshold, neutral_shadow_luma_min, erode_px)
GRID_ITEMS: tuple[tuple[int, int, str, float, int, bool], ...] = (
    (0, 0, "head_3_bucket_hat", 18.0, 224, True),
    (0, 1, "head_4_crown", 20.0, 218, True),
    (0, 2, "face_2_monocle", 20.0, 218, False),
    (1, 0, "face_3_shades", 24.0, 212, True),
    (1, 1, "neck_4_cape", 20.0, 222, True),
    (1, 2, "neck_5_bandana", 20.0, 216, True),
)


def extract_foreground_rgba(
    img: Image.Image,
    bg_dist_threshold: float = 18.0,
    neutral_shadow_luma_min: int = 220,
    erode_edge: bool = True,
) -> Image.Image:
    """从四条边界执行白底+浅灰落地影泛洪分割，并做去白边净色。"""
    rgb = img.convert("RGB")
    w, h = rgb.size
    px = rgb.load()

    corners = [px[0, 0], px[w - 1, 0], px[0, h - 1], px[w - 1, h - 1]]
    bg_r = sum(c[0] for c in corners) / 4.0
    bg_g = sum(c[1] for c in corners) / 4.0
    bg_b = sum(c[2] for c in corners) / 4.0

    def is_bg(r: int, g: int, b: int) -> bool:
        dr = r - bg_r
        dg = g - bg_g
        db = b - bg_b
        if math.sqrt(dr * dr + dg * dg + db * db) <= bg_dist_threshold:
            return True
        # 棚拍白底上极淡的中性灰落地接触影：高亮低饱和，一并穿透剔除
        chroma = max(r, g, b) - min(r, g, b)
        luma = (r * 299 + g * 587 + b * 114) // 1000
        return luma >= neutral_shadow_luma_min and chroma <= 12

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

    alpha = Image.new("L", (w, h), 255)
    apx = alpha.load()
    for y in range(h):
        row = y * w
        for x in range(w):
            if bg_mask[row + x]:
                apx[x, y] = 0

    base_alpha = alpha.filter(ImageFilter.MinFilter(3)) if erode_edge else alpha
    soft_alpha = base_alpha.filter(ImageFilter.GaussianBlur(radius=0.75))
    spx = soft_alpha.load()
    bpx = base_alpha.load()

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
                if bpx[x, y] == 255:
                    a = max(a, 248)
                if 0 < a < 245:
                    af = a / 255.0
                    r = int(max(0, min(255, (r - (1.0 - af) * bg_r) / max(af, 0.35))))
                    g = int(max(0, min(255, (g - (1.0 - af) * bg_g) / max(af, 0.35))))
                    b = int(max(0, min(255, (b - (1.0 - af) * bg_b) / max(af, 0.35))))
            out_px[x, y] = (r, g, b, a)

    return rgba


def apply_monocle_glass(rgba: Image.Image) -> Image.Image:
    """将单片镜封闭镜片内部转为极通透玻璃反光（避免白底遮挡宠物眼睛）。"""
    w, h = rgba.size
    px = rgba.load()

    # 单片镜镜框位于中上部；先用低饱和高亮掩码找所有大面积封闭镜片区域
    visited = bytearray(w * h)
    # 采样镜片中心候选：整个上半幅中亮度 >= 190 且近中性灰的像素
    candidates: list[tuple[int, int]] = []
    for y in range(int(h * 0.14), int(h * 0.62)):
        for x in range(int(w * 0.18), int(w * 0.72)):
            r, g, b, a = px[x, y]
            if a < 180:
                continue
            chroma = max(r, g, b) - min(r, g, b)
            luma = (r * 299 + g * 587 + b * 114) // 1000
            if luma >= 200 and chroma <= 24:
                candidates.append((x, y))

    if not candidates:
        return rgba

    # 选最大的一块近白连通域作为镜片内部
    largest_component: list[tuple[int, int]] = []
    cand_set = set(candidates)
    for start in candidates:
        sidx = start[1] * w + start[0]
        if visited[sidx]:
            continue
        q: deque[tuple[int, int]] = deque([start])
        visited[sidx] = 1
        comp: list[tuple[int, int]] = []
        while q:
            cx, cy = q.popleft()
            comp.append((cx, cy))
            for nx, ny in ((cx - 1, cy), (cx + 1, cy), (cx, cy - 1), (cx, cy + 1)):
                if (nx, ny) in cand_set:
                    idx = ny * w + nx
                    if not visited[idx]:
                        visited[idx] = 1
                        q.append((nx, ny))
        if len(comp) > len(largest_component):
            largest_component = comp

    for x, y in largest_component:
        r, g, b, _ = px[x, y]
        luma = (r * 299 + g * 587 + b * 114) // 1000
        sheen = max(0, luma - 235)
        new_a = min(58, 22 + sheen * 2)
        px[x, y] = (255, 250, 244, new_a)

    return rgba


def apply_shades_translucent_tint(rgba: Image.Image) -> Image.Image:
    """将茶雾墨镜的暖琥珀镜片转为 80% 透茶色玻璃，佩戴时仍隐约可见釉丸神采。"""
    w, h = rgba.size
    px = rgba.load()
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a < 180:
                continue
            # 识别暖茶琥珀镜片像素（R 明显高于 B，且不是深黑镜框）
            if r >= 135 and (r - b) >= 48 and g >= 85:
                px[x, y] = (r, g, b, 206)
    return rgba


def normalize_sprite(rgba: Image.Image, target_size: int = 512, pad_ratio: float = 0.035) -> tuple[Image.Image, dict]:
    """按非透明内容包围盒居中缩放到统一 512×512 透明画布。"""
    alpha = rgba.getchannel("A")
    clean_alpha = alpha.point(lambda v: 255 if v >= 20 else 0)
    bbox = clean_alpha.getbbox()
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
        "left": round(ox / target_size, 3),
        "top": round(oy / target_size, 3),
        "right": round((ox + nw) / target_size, 3),
        "bottom": round((oy + nh) / target_size, 3),
        "aspect": round(cw / ch, 3),
    }
    return canvas, norm_bbox


def build_qa_sheet(sprites: dict[str, Image.Image], qa_path: Path) -> None:
    """生成瓷白 (#F7F6F2) + 纯黑 (#000000) 双底对照预览图。"""
    qa_path.parent.mkdir(parents=True, exist_ok=True)
    names = list(sprites.keys())
    cell = 200
    margin = 16
    width = len(names) * (cell + margin) + margin
    height = 2 * (cell + margin) + margin + 30
    sheet = Image.new("RGB", (width, height), (235, 232, 226))
    draw = ImageDraw.Draw(sheet)

    for col, name in enumerate(names):
        sprite = sprites[name].resize((cell - 20, cell - 20), Image.Resampling.LANCZOS)
        x = margin + col * (cell + margin)
        draw.rectangle([x, margin, x + cell, margin + cell], fill=(247, 246, 242))
        sheet.paste(sprite, (x + 10, margin + 10), sprite)
        y2 = margin * 2 + cell
        draw.rectangle([x, y2, x + cell, y2 + cell], fill=(0, 0, 0))
        sheet.paste(sprite, (x + 10, y2 + 10), sprite)
        draw.text((x + 4, height - 24), name, fill=(40, 38, 35))

    sheet.save(qa_path)


def main() -> None:
    parser = argparse.ArgumentParser(description="切分 2×3 棚拍配饰总表并输出 512px 透明 PNG")
    parser.add_argument("--sheet", type=Path, default=DEFAULT_SHEET_PATH)
    parser.add_argument("--out-dir", type=Path, default=DEFAULT_OUT_DIR)
    parser.add_argument("--qa-path", type=Path, default=DEFAULT_QA_PATH)
    args = parser.parse_args()

    sheet = Image.open(args.sheet)
    w, h = sheet.size
    col_w = w / 3.0
    row_h = h / 2.0
    args.out_dir.mkdir(parents=True, exist_ok=True)

    metadata: dict[str, dict] = {}
    sprites: dict[str, Image.Image] = {}

    for row, col, name, threshold, shadow_luma, erode_edge in GRID_ITEMS:
        x0 = int(round(col * col_w))
        y0 = int(round(row * row_h))
        x1 = int(round((col + 1) * col_w))
        y1 = int(round((row + 1) * row_h))
        cell_img = sheet.crop((x0, y0, x1, y1))
        rgba = extract_foreground_rgba(
            cell_img,
            bg_dist_threshold=threshold,
            neutral_shadow_luma_min=shadow_luma,
            erode_edge=erode_edge,
        )
        if name == "face_2_monocle":
            rgba = apply_monocle_glass(rgba)
        elif name == "face_3_shades":
            rgba = apply_shades_translucent_tint(rgba)

        normalized, norm_bbox = normalize_sprite(rgba, target_size=512, pad_ratio=0.035)
        out_path = args.out_dir / f"{name}.png"
        normalized.save(out_path, optimize=True)
        size_kb = round(out_path.stat().st_size / 1024.0, 1)
        metadata[name] = {
            "asset": f"assets/accessories/{name}.png",
            "sizeKb": size_kb,
            "bbox": norm_bbox,
        }
        sprites[name] = normalized
        print(f"[ok] {name}.png -> {size_kb} KB, bbox={norm_bbox}")

    build_qa_sheet(sprites, args.qa_path)
    print(f"[qa] wrote {args.qa_path}")
    print(json.dumps(metadata, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()

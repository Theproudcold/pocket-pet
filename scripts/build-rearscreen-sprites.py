#!/usr/bin/env python3
"""
将主屏 3D 棚拍陶瓷宠物主体（7 组）与高定微配饰（12 件）透明 PNG
等比缩放并无失真转码为高画质 WebP Data URI，生成背屏单文件内联图集模块。

用法:
    python3 scripts/build-rearscreen-sprites.py
"""

from __future__ import annotations

import base64
import io
from pathlib import Path
from PIL import Image

REPO_ROOT = Path(__file__).resolve().parent.parent
OUTPUT_PATH = REPO_ROOT / "apps/rearscreen/src/assets/petSprites3d.generated.ts"

BODY_SPECS: list[tuple[str, str]] = [
    ("egg", "apps/mobile/assets/pet/body_egg.png"),
    ("baby", "apps/mobile/assets/pet/body_baby.png"),
    ("teen", "apps/mobile/assets/pet/body_teen.png"),
    ("adultPlain", "apps/mobile/assets/pet/body_adult_plain.png"),
    ("adultInk", "apps/mobile/assets/pet/body_adult_ink.png"),
    ("adultKintsugi", "apps/mobile/assets/pet/body_adult_kintsugi.png"),
    ("adultCloud", "apps/mobile/assets/pet/body_adult_cloud.png"),
]

ACCESSORY_SPECS: list[tuple[str, str]] = [
    ("head_1", "apps/mobile/assets/accessories/head_1_headphones.png"),
    ("head_2", "apps/mobile/assets/accessories/head_2_beret.png"),
    ("head_3", "apps/mobile/assets/accessories/head_3_bucket_hat.png"),
    ("head_4", "apps/mobile/assets/accessories/head_4_crown.png"),
    ("face_1", "apps/mobile/assets/accessories/face_1_glasses.png"),
    ("face_2", "apps/mobile/assets/accessories/face_2_monocle.png"),
    ("face_3", "apps/mobile/assets/accessories/face_3_shades.png"),
    ("neck_1", "apps/mobile/assets/accessories/neck_1_scarf.png"),
    ("neck_2", "apps/mobile/assets/accessories/neck_2_pendant.png"),
    ("neck_3", "apps/mobile/assets/accessories/neck_3_bowtie.png"),
    ("neck_4", "apps/mobile/assets/accessories/neck_4_cape.png"),
    ("neck_5", "apps/mobile/assets/accessories/neck_5_bandana.png"),
]

BODY_MAX_SIZE = 360
BODY_WEBP_QUALITY = 86
ACCESSORY_MAX_SIZE = 240
ACCESSORY_WEBP_QUALITY = 84


def encode_webp_data_uri(rel_path: str, max_size: int, quality: int) -> tuple[str, int]:
    """将指定透明 PNG 缩放为目标尺寸的 WebP Data URI 并返回字节大小。"""
    src_path = REPO_ROOT / rel_path
    if not src_path.is_file():
        raise FileNotFoundError(f"缺少权威源资产文件: {rel_path}")

    with Image.open(src_path) as raw:
        rgba = raw.convert("RGBA")
        rgba.thumbnail((max_size, max_size), Image.Resampling.LANCZOS)
        buf = io.BytesIO()
        rgba.save(buf, format="WEBP", quality=quality, method=6)
        raw_bytes = buf.getvalue()

    encoded = base64.b64encode(raw_bytes).decode("ascii")
    return f"data:image/webp;base64,{encoded}", len(raw_bytes)


def main() -> None:
    body_entries: list[tuple[str, str]] = []
    accessory_entries: list[tuple[str, str]] = []
    total_webp_bytes = 0

    for key, rel_path in BODY_SPECS:
        uri, size_bytes = encode_webp_data_uri(rel_path, BODY_MAX_SIZE, BODY_WEBP_QUALITY)
        total_webp_bytes += size_bytes
        body_entries.append((key, uri))
        print(f"  [body]      {key:14s} <- {rel_path} ({size_bytes / 1024:.1f} KB)")

    for key, rel_path in ACCESSORY_SPECS:
        uri, size_bytes = encode_webp_data_uri(
            rel_path, ACCESSORY_MAX_SIZE, ACCESSORY_WEBP_QUALITY
        )
        total_webp_bytes += size_bytes
        accessory_entries.append((key, uri))
        print(f"  [accessory] {key:14s} <- {rel_path} ({size_bytes / 1024:.1f} KB)")

    OUTPUT_PATH.parent.mkdir(parents=True, exist_ok=True)
    lines: list[str] = [
        "/** 由 scripts/build-rearscreen-sprites.py 自动生成，请勿手工修改 */",
        "",
        "export type RearPetBodySpriteKey =",
        "  | 'egg'",
        "  | 'baby'",
        "  | 'teen'",
        "  | 'adultPlain'",
        "  | 'adultInk'",
        "  | 'adultKintsugi'",
        "  | 'adultCloud';",
        "",
        "export type RearPetAccessorySpriteKey =",
        "  | 'head_1'",
        "  | 'head_2'",
        "  | 'head_3'",
        "  | 'head_4'",
        "  | 'face_1'",
        "  | 'face_2'",
        "  | 'face_3'",
        "  | 'neck_1'",
        "  | 'neck_2'",
        "  | 'neck_3'",
        "  | 'neck_4'",
        "  | 'neck_5';",
        "",
        "export const REAR_PET_BODY_SPRITES: Record<RearPetBodySpriteKey, string> = {",
    ]
    for key, uri in body_entries:
        lines.append(f"  {key}: '{uri}',")
    lines.extend([
        "};",
        "",
        "export const REAR_PET_ACCESSORY_SPRITES: Record<RearPetAccessorySpriteKey, string> = {",
    ])
    for key, uri in accessory_entries:
        lines.append(f"  {key}: '{uri}',")
    lines.extend([
        "};",
        "",
        "export const REAR_PET_3D_SPRITE_STATS = {",
        f"  bodyCount: {len(body_entries)},",
        f"  accessoryCount: {len(accessory_entries)},",
        f"  totalWebpBytes: {total_webp_bytes},",
        "} as const;",
        "",
    ])

    OUTPUT_PATH.write_text("\n".join(lines), encoding="utf-8")
    print(
        f"[build-rearscreen-sprites] 已生成 {OUTPUT_PATH.relative_to(REPO_ROOT)} "
        f"(主体 {len(body_entries)} + 配饰 {len(accessory_entries)} = {total_webp_bytes / 1024:.1f} KB WebP)"
    )


if __name__ == "__main__":
    main()

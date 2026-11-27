#!/usr/bin/env python3
"""
将两张 2×3 棚拍静物配饰原图重构为 12 张 512×512「正面穿戴态」透明底 PNG：
- 围巾 / 细绳坠 / 羊绒披肩 / 三角方巾：去除静物后颈内圈、顶扣与内壁，保留真实 3D 针织/羊绒材质并塑造自然前包曲面阴影；
- 头戴耳机 / 细框圆镜：按原素材拉丝香槟钛金与暖琥珀色板重绘 4× 超采样正面正交对称穿戴形态，耳机两侧内扣贴合头侧、眼镜对称锁双眸无悬空镜腿；
- 茶雾墨镜：保留黑陶镜框与钛金鼻梁，清除镜片内折叠镜腿暗影并替换为通透暖茶玻璃；
- 贝雷帽 / 渔夫帽 / 冠冕 / 领结 / 单片镜：清理棚拍底影与悬空内底口，输出统一 512×512 透明图与归一化锚点元数据。
"""

from __future__ import annotations

import json
import math
from collections import deque
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

REPO_ROOT = Path(__file__).resolve().parent.parent
SHEET_V1 = REPO_ROOT / "design/pet-concepts/generated/accessories-3d-sheet.jpg"
SHEET_V2 = REPO_ROOT / "design/pet-concepts/generated/accessories-3d-sheet-v2.jpg"
OUT_DIR = REPO_ROOT / "apps/mobile/assets/accessories"
QA_STANDALONE = REPO_ROOT / ".cache/worn_accessories_standalone_qa.png"
QA_COMPOSITE = REPO_ROOT / ".cache/worn_accessories_composite_qa.png"


def extract_foreground_rgba(
    img: Image.Image,
    bg_dist_threshold: float = 18.0,
    neutral_shadow_luma_min: int = 216,
    neutral_shadow_chroma_max: int = 14,
    erode_edge: bool = True,
    clean_internal_bg: bool = False,
) -> Image.Image:
    """从画布四边泛洪剥离白底与中性灰落地影，并对半透明边缘做反混净色。"""
    rgb = img.convert("RGB")
    arr = np.array(rgb, dtype=np.float32)
    h, w, _ = arr.shape

    corners = np.array(
        [arr[0, 0], arr[0, w - 1], arr[h - 1, 0], arr[h - 1, w - 1]],
        dtype=np.float32,
    )
    bg = corners.mean(axis=0)

    diff = arr - bg[None, None, :]
    dist = np.sqrt((diff * diff).sum(axis=2))
    chroma = arr.max(axis=2) - arr.min(axis=2)
    luma = arr[:, :, 0] * 0.299 + arr[:, :, 1] * 0.587 + arr[:, :, 2] * 0.114
    is_bg = (dist <= bg_dist_threshold) | (
        (luma >= neutral_shadow_luma_min) & (chroma <= neutral_shadow_chroma_max)
    )

    if clean_internal_bg:
        bg_mask = is_bg
    else:
        bg_mask = np.zeros((h, w), dtype=bool)
        q: deque[tuple[int, int]] = deque()
        for x in range(w):
            for y in (0, h - 1):
                if is_bg[y, x] and not bg_mask[y, x]:
                    bg_mask[y, x] = True
                    q.append((x, y))
        for y in range(h):
            for x in (0, w - 1):
                if is_bg[y, x] and not bg_mask[y, x]:
                    bg_mask[y, x] = True
                    q.append((x, y))
        while q:
            cx, cy = q.popleft()
            for nx, ny in ((cx - 1, cy), (cx + 1, cy), (cx, cy - 1), (cx, cy + 1)):
                if 0 <= nx < w and 0 <= ny < h and is_bg[ny, nx] and not bg_mask[ny, nx]:
                    bg_mask[ny, nx] = True
                    q.append((nx, ny))

    alpha = Image.fromarray(np.where(bg_mask, 0, 255).astype(np.uint8))
    base_alpha = alpha.filter(ImageFilter.MinFilter(3)) if erode_edge else alpha
    soft_alpha = base_alpha.filter(ImageFilter.GaussianBlur(radius=0.75))

    s_arr = np.array(soft_alpha, dtype=np.float32)
    b_arr = np.array(base_alpha, dtype=np.uint8)
    out_a = np.where(bg_mask, 0.0, s_arr)
    out_a = np.where((~bg_mask) & (b_arr == 255), np.maximum(out_a, 248.0), out_a)

    # 半透明边沿反混去白边
    out_rgb = arr.copy()
    edge = (out_a > 0) & (out_a < 245)
    if np.any(edge):
        af = np.maximum(out_a[edge] / 255.0, 0.35)[:, None]
        out_rgb[edge] = np.clip(
            (arr[edge] - (1.0 - out_a[edge, None] / 255.0) * bg[None, :]) / af,
            0.0,
            255.0,
        )

    rgba = np.dstack([out_rgb.astype(np.uint8), np.clip(out_a, 0, 255).astype(np.uint8)])
    return Image.fromarray(rgba)


def crop_grid_cell(sheet: Image.Image, row: int, col: int) -> Image.Image:
    w, h = sheet.size
    col_w = w / 3.0
    row_h = h / 2.0
    return sheet.crop(
        (
            int(round(col * col_w)),
            int(round(row * row_h)),
            int(round((col + 1) * col_w)),
            int(round((row + 1) * row_h)),
        )
    )


def normalize_sprite(
    rgba: Image.Image,
    target_size: int = 512,
    pad_ratio: float = 0.035,
) -> tuple[Image.Image, dict]:
    """按非透明包围盒居中缩放到 512×512 画布并返回归一化 bbox。"""
    arr = np.array(rgba)
    mask = arr[:, :, 3] >= 20
    ys, xs = np.where(mask)
    if len(xs) == 0:
        raise RuntimeError("Empty foreground after processing")
    x0, y0, x1, y1 = int(xs.min()), int(ys.min()), int(xs.max()) + 1, int(ys.max()) + 1
    cropped = rgba.crop((x0, y0, x1, y1))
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


def smoothstep(edge0: float | np.ndarray, edge1: float | np.ndarray, x: np.ndarray) -> np.ndarray:
    t = np.clip((x - edge0) / np.maximum(edge1 - edge0, 1e-6), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def apply_cylindrical_wrap_shading(
    rgba: Image.Image,
    edge_darken: float = 0.20,
    edge_width: float = 0.16,
) -> Image.Image:
    """在穿戴物左右包边边缘叠加柔和圆柱体包裹暗部，增强绕颈立体贴合感。"""
    arr = np.array(rgba, dtype=np.float32)
    mask = arr[:, :, 3] >= 20
    ys, xs = np.where(mask)
    if len(xs) == 0:
        return rgba
    x0, x1 = float(xs.min()), float(xs.max())
    span = max(x1 - x0, 1.0)
    h, w, _ = arr.shape
    ux = (np.arange(w, dtype=np.float32) - x0) / span  # 0..1
    # 距离左右外轮廓越近，模拟包向背面的曲面阴影越明显
    dist_edge = np.minimum(ux, 1.0 - ux)
    shade = 1.0 - edge_darken * (1.0 - smoothstep(0.0, edge_width, dist_edge))
    arr[:, :, :3] = np.clip(arr[:, :, :3] * shade[None, :, None], 0.0, 255.0)
    return Image.fromarray(arr.astype(np.uint8))


def build_worn_scarf(sheet_v1: Image.Image) -> Image.Image:
    """
    围巾穿戴态重构（neck_1_scarf）：
    1. 从原棚拍图中沿前襟上沿平滑裁除后颈内圈，彻底消除胸前“空心 O 形圈”；
    2. 保留真实 3D 针织斜交前襟、垂尾、香槟金环与暖琥珀铃铛；
    3. 补足左右绕颈对称宽弧与圆柱包裹暗部，使围巾真正绕颈贴合。
    """
    cell = crop_grid_cell(sheet_v1, 1, 0)
    rgba = extract_foreground_rgba(cell, bg_dist_threshold=18.0, neutral_shadow_luma_min=222)
    # 先归一化到 512 方便按实测网格精确定义前襟上缘曲线
    norm, _ = normalize_sprite(rgba, target_size=512, pad_ratio=0.035)
    arr = np.array(norm, dtype=np.float32)
    h, w, _ = arr.shape
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    nx = xx / w
    ny = yy / h

    # 沿前襟真实折线上沿构造平滑样条曲线（以上全为后颈内圈，平滑羽化剔除）
    ctrl_x = np.array([0.00, 0.14, 0.24, 0.36, 0.47, 0.54, 0.585, 0.66, 0.76, 0.85, 1.00], dtype=np.float32)
    ctrl_y = np.array([0.24, 0.245, 0.285, 0.355, 0.405, 0.375, 0.320, 0.300, 0.255, 0.220, 0.210], dtype=np.float32)
    cut_y = np.interp(nx, ctrl_x, ctrl_y)

    # 保留 cut_y 下方的前襟、交叉结、垂尾、金属环与铃铛；柔和抗锯齿羽化
    keep = smoothstep(-0.006, 0.006, ny - cut_y)

    # 柔圆修整左右最外上角，避免斜切形成尖角，使针织围巾自然圆润地绕向颈后
    left_round = np.hypot((nx - 0.215) * 1.15, (ny - 0.345) * 1.05)
    right_round = np.hypot((nx - 0.775) * 1.15, (ny - 0.335) * 1.05)
    keep = np.where((nx < 0.21) & (ny < 0.34), keep * (1.0 - smoothstep(0.105, 0.135, left_round)), keep)
    keep = np.where((nx > 0.78) & (ny < 0.33), keep * (1.0 - smoothstep(0.105, 0.135, right_round)), keep)

    # 保护金属环顶部弧段（x in [0.555, 0.625], y in [0.315, 0.39]）避免被过渡羽化削薄
    ring_guard = (
        (nx >= 0.55) & (nx <= 0.635) & (ny >= 0.312) & (ny <= 0.42)
        & ((arr[:, :, 0] - arr[:, :, 2]) > 14)  # 暖金/燕麦像素
    )
    keep = np.where(ring_guard, np.maximum(keep, smoothstep(0.310, 0.322, ny)), keep)

    arr[:, :, 3] = arr[:, :, 3] * keep

    # 在前襟新暴露的上沿（cut_y 附近向下 10px）添加微妙的向内翻卷柔光高光，
    # 避免切口显得生硬，使其呈现厚实针织卷边的自然立体感
    lip_dist = ny - cut_y
    lip_highlight = np.exp(-((lip_dist - 0.012) / 0.010) ** 2) * 0.08
    lip_edge_ao = np.exp(-((lip_dist - 0.002) / 0.005) ** 2) * 0.09
    arr[:, :, :3] = np.clip(arr[:, :, :3] * (1.0 + lip_highlight - lip_edge_ao)[:, :, None], 0.0, 255.0)

    # 边缘微柔羽化，彻底消除黑底下的细微锯齿白边
    cleaned = Image.fromarray(arr.astype(np.uint8))
    a_ch = cleaned.getchannel("A").filter(ImageFilter.GaussianBlur(radius=0.55))
    cleaned.putalpha(a_ch)
    cleaned = apply_cylindrical_wrap_shading(cleaned, edge_darken=0.22, edge_width=0.16)

    # 局部精细收短过长垂尾（仅在 y > 0.72 区域将尾端自然收至胸腹高度，不压扁金属环与圆形琥珀铃铛！）
    c_arr = np.array(cleaned, dtype=np.float32)
    ys, xs = np.where(c_arr[:, :, 3] >= 20)
    cropped = cleaned.crop((int(xs.min()), int(ys.min()), int(xs.max()) + 1, int(ys.max()) + 1))
    cw, ch = cropped.size
    # 沿原图下方 28% 垂尾做温和纵缩（保留上方 72% 的围巾结、金环与圆铃铛 1:1 零变形）
    split_y = int(round(ch * 0.72))
    top_part = cropped.crop((0, 0, cw, split_y))
    tail_h = ch - split_y
    new_tail_h = max(1, int(round(tail_h * 0.62)))
    tail_part = cropped.crop((0, split_y, cw, ch)).resize((cw, new_tail_h), Image.Resampling.LANCZOS)
    merged = Image.new("RGBA", (cw, split_y + new_tail_h), (0, 0, 0, 0))
    merged.paste(top_part, (0, 0))
    merged.paste(tail_part, (0, split_y))

    # 在左右最外侧做温和水平包裹舒展（1.16×，兼顾全颈宽贴合与铃铛圆润度）
    mw, mh = merged.size
    return merged.resize((int(round(mw * 1.16)), mh), Image.Resampling.LANCZOS)


def build_worn_pendant(sheet_v1: Image.Image) -> Image.Image:
    """
    细绳琥珀坠穿戴态重构（neck_2_pendant）：
    1. 彻底移除上半圈细绳与金属顶扣，仅保留挂于颈前下垂的对称 U 形编织细绳与高光琥珀圆珠；
    2. 彻底清理原图右下外侧残余浅灰棚拍底影；
    3. 左右绳端自然微暗渐隐，模拟绕向颈后的曲面贴合。
    """
    cell = crop_grid_cell(sheet_v1, 1, 1)
    # 加强中性灰阴影过滤，去除绳索右侧和珠底的棚拍柔影
    rgba = extract_foreground_rgba(
        cell,
        bg_dist_threshold=20.0,
        neutral_shadow_luma_min=208,
        neutral_shadow_chroma_max=14,
        erode_edge=False,
        clean_internal_bg=True,
    )
    norm, _ = normalize_sprite(rgba, target_size=512, pad_ratio=0.035)
    arr = np.array(norm, dtype=np.float32)
    h, w, _ = arr.shape
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    nx = xx / w
    ny = yy / h

    # 仅保留下半幅 U 形前垂弧（y >= 0.47 起平滑渐显，顶部闭合圈与金属扣彻底消除）
    keep_u = smoothstep(0.455, 0.505, ny)
    arr[:, :, 3] = arr[:, :, 3] * keep_u

    # 清理绳索外缘与琥珀珠右下残余浅灰影（高亮度、低饱和且偏离主绳半径的噪点）
    cx, cy = 0.500, 0.495
    rad = np.sqrt(((nx - cx) / 0.445) ** 2 + ((ny - cy) / 0.455) ** 2)
    # 主琥珀圆珠位于 (0.485, 0.892) 附近，单独保护
    bead_dist = np.sqrt((nx - 0.486) ** 2 + (ny - 0.890) ** 2)
    in_bead = bead_dist <= 0.072
    chroma = arr[:, :, :3].max(axis=2) - arr[:, :, :3].min(axis=2)
    luma = arr[:, :, 0] * 0.299 + arr[:, :, 1] * 0.587 + arr[:, :, 2] * 0.114
    # 绳外侧低饱和浅灰棚拍影全部清除
    stray_shadow = (~in_bead) & ((rad > 1.005) | ((rad > 0.96) & (chroma < 12) & (luma > 180)))
    arr[:, :, 3] = np.where(stray_shadow, 0.0, arr[:, :, 3])
    # 琥珀珠正下方与右下淡灰底影清除
    bead_shadow = (bead_dist > 0.056) & (bead_dist < 0.14) & (ny > 0.875) & (chroma < 32)
    arr[:, :, 3] = np.where(bead_shadow, 0.0, arr[:, :, 3])

    # 在绳索两端顶部微暗过渡，模拟绕向颈后贴合
    tip_shade = 1.0 - 0.22 * (1.0 - smoothstep(0.46, 0.58, ny))
    arr[:, :, :3] = np.clip(arr[:, :, :3] * tip_shade[:, :, None], 0.0, 255.0)

    cleaned = Image.fromarray(arr.astype(np.uint8))
    # 轻度压扁纵高（0.86×）使 U 形垂弧更贴合团雀圆润胸线（避免垂到脚底）
    c_arr = np.array(cleaned)
    ys, xs = np.where(c_arr[:, :, 3] >= 20)
    cropped = cleaned.crop((int(xs.min()), int(ys.min()), int(xs.max()) + 1, int(ys.max()) + 1))
    cw, ch = cropped.size
    return cropped.resize((cw, int(round(ch * 0.82))), Image.Resampling.LANCZOS)


def build_worn_cape(sheet_v2: Image.Image) -> Image.Image:
    """
    羊绒小披肩穿戴态重构（neck_4_cape）：
    1. 挖空领口正中后领内壁（使宠物头部/下巴自然坐落于敞开折领内）；
    2. 裁除底边下方露出的暗色后背内摆，仅保留真实前披肩下摆；
    3. 适度加宽肩垂比例并增强两侧包肩曲面阴影。
    """
    cell = crop_grid_cell(sheet_v2, 1, 1)
    rgba = extract_foreground_rgba(cell, bg_dist_threshold=20.0, neutral_shadow_luma_min=220)
    norm, _ = normalize_sprite(rgba, target_size=512, pad_ratio=0.035)
    arr = np.array(norm, dtype=np.float32)
    h, w, _ = arr.shape
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    nx = xx / w
    ny = yy / h

    # 1. 领口后壁镂空 + 折领顶角柔圆化（彻底去除尖角与后领内壁，令折领平滑包裹颈侧）
    neck_x = np.array([0.24, 0.295, 0.355, 0.435, 0.500, 0.565, 0.645, 0.705, 0.76], dtype=np.float32)
    neck_y = np.array([0.235, 0.220, 0.255, 0.340, 0.375, 0.340, 0.255, 0.220, 0.235], dtype=np.float32)
    neck_cut = np.interp(nx, neck_x, neck_y)
    in_neck_x = (nx >= 0.25) & (nx <= 0.75)
    keep_neck = np.where(in_neck_x, smoothstep(-0.008, 0.008, ny - neck_cut), 1.0)

    # 2. 裁除底边下方的暗色后内摆隧道，沿左右两片前摆真实的圆弧下缘切齐（上提 2px 确保零暗边残留）
    hem_x = np.array([0.00, 0.05, 0.18, 0.34, 0.45, 0.498, 0.545, 0.68, 0.83, 0.95, 1.00], dtype=np.float32)
    hem_y = np.array([0.652, 0.658, 0.702, 0.732, 0.740, 0.715, 0.740, 0.732, 0.702, 0.658, 0.652], dtype=np.float32)
    hem_cut = np.interp(nx, hem_x, hem_y)
    keep_hem = 1.0 - smoothstep(-0.007, 0.007, ny - hem_cut)

    # 清理右上肩外缘残余淡白灰棚拍底影
    chroma = arr[:, :, :3].max(axis=2) - arr[:, :, :3].min(axis=2)
    luma = arr[:, :, 0] * 0.299 + arr[:, :, 1] * 0.587 + arr[:, :, 2] * 0.114
    shoulder_shadow = (nx > 0.73) & (ny < 0.44) & (chroma < 12) & (luma > 205)
    arr[:, :, 3] = np.where(shoulder_shadow, 0.0, arr[:, :, 3])

    arr[:, :, 3] = arr[:, :, 3] * keep_neck * keep_hem

    # 沿新领口边做极柔暖灰内收暗边，消除裁切生硬感
    lip_ao = np.where(in_neck_x, np.exp(-((ny - neck_cut) / 0.008) ** 2) * 0.08, 0.0)
    arr[:, :, :3] = np.clip(arr[:, :, :3] * (1.0 - lip_ao)[:, :, None], 0.0, 255.0)

    cleaned = Image.fromarray(arr.astype(np.uint8))
    cleaned = apply_cylindrical_wrap_shading(cleaned, edge_darken=0.18, edge_width=0.14)
    c_arr = np.array(cleaned)
    ys, xs = np.where(c_arr[:, :, 3] >= 20)
    cropped = cleaned.crop((int(xs.min()), int(ys.min()), int(xs.max()) + 1, int(ys.max()) + 1))
    cw, ch = cropped.size
    # 轻微舒展肩宽 1.12× 以便披肩自然覆过双肩与翅根
    return cropped.resize((int(round(cw * 1.12)), ch), Image.Resampling.LANCZOS)


def build_worn_bandana(sheet_v2: Image.Image) -> Image.Image:
    """
    墨陶三角方巾穿戴态重构（neck_5_bandana）：
    1. 裁除顶部左右向内勾卷的悬空角尖，令上领沿呈平滑敞开 U 弧自然贴合颈侧；
    2. 清理右侧米白滚边外残余灰影，加宽领弧比例并叠加两侧绕颈微暗阴影。
    """
    cell = crop_grid_cell(sheet_v2, 1, 2)
    rgba = extract_foreground_rgba(
        cell,
        bg_dist_threshold=22.0,
        neutral_shadow_luma_min=210,
        neutral_shadow_chroma_max=14,
    )
    norm, _ = normalize_sprite(rgba, target_size=512, pad_ratio=0.035)
    arr = np.array(norm, dtype=np.float32)
    h, w, _ = arr.shape
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    nx = xx / w
    ny = yy / h

    # 连续平滑抛物线 U 弧领口（无中间折角与内钩尖耳），自然包覆圆润颈线
    u_norm = np.clip((nx - 0.50) / 0.46, -1.0, 1.0)
    top_cut = 0.258 - 0.088 * (u_norm ** 2)
    keep_top = smoothstep(-0.007, 0.007, ny - top_cut)

    # 左右最外上角柔圆收边，平滑收向颈后
    left_corner = np.hypot((nx - 0.17) * 1.25, (ny - 0.265) * 1.15)
    right_corner = np.hypot((nx - 0.83) * 1.25, (ny - 0.265) * 1.15)
    keep_top = np.where((nx < 0.17) & (ny < 0.265), keep_top * (1.0 - smoothstep(0.125, 0.155, left_corner)), keep_top)
    keep_top = np.where((nx > 0.83) & (ny < 0.265), keep_top * (1.0 - smoothstep(0.125, 0.155, right_corner)), keep_top)

    arr[:, :, 3] = arr[:, :, 3] * keep_top

    # 清理右下滚边外侧残余淡灰投影像素
    chroma = arr[:, :, :3].max(axis=2) - arr[:, :, :3].min(axis=2)
    luma = arr[:, :, 0] * 0.299 + arr[:, :, 1] * 0.587 + arr[:, :, 2] * 0.114
    outer_shadow = (ny > 0.42) & (nx > 0.56) & (chroma < 12) & (luma > 170) & (luma < 238)
    arr[:, :, 3] = np.where(outer_shadow, 0.0, arr[:, :, 3])

    cleaned = Image.fromarray(arr.astype(np.uint8))
    cleaned = apply_cylindrical_wrap_shading(cleaned, edge_darken=0.22, edge_width=0.14)
    c_arr = np.array(cleaned)
    ys, xs = np.where(c_arr[:, :, 3] >= 20)
    cropped = cleaned.crop((int(xs.min()), int(ys.min()), int(xs.max()) + 1, int(ys.max()) + 1))
    cw, ch = cropped.size
    # 适度宽化领幅并微收三角纵深，确保大颈宽形态（如墨窑守夜枭雀）下铃铛不压脚爪
    split_y = int(round(ch * 0.78))
    bib = cropped.crop((0, 0, cw, split_y)).resize(
        (int(round(cw * 1.18)), int(round(split_y * 0.92))),
        Image.Resampling.LANCZOS,
    )
    bell_h = ch - split_y
    bell_w = int(round(cw * 1.18))
    bell_crop = cropped.crop((0, split_y, cw, ch))
    # 底部小铃铛保持 1:1 居中不拉宽，避免圆铃铛变扁
    bell_canvas = Image.new("RGBA", (bell_w, bell_h), (0, 0, 0, 0))
    bell_canvas.paste(bell_crop, ((bell_w - cw) // 2, 0))
    merged = Image.new("RGBA", (bell_w, bib.size[1] + bell_h), (0, 0, 0, 0))
    merged.paste(bib, (0, 0))
    merged.paste(bell_canvas, (0, bib.size[1]))
    return merged


def build_worn_headphones() -> Image.Image:
    """
    头戴微耳机正面穿戴态重构（head_1_headphones）：
    按原图拉丝香槟钛金 + 哑光黑皮耳罩 + 暖琥珀微光环色板，
    4× 超采样渲染严格正面正交对称耳机：宽弧头梁越过头顶，双耳罩内向夹贴于头侧太阳穴位置，
    中间留出完整通透头廓空间（内净距约占总宽 66%），彻底告别旧图 3/4 侧拍悬压额头问题。
    """
    ss = 2  # 1024×1024 -> 512×512 高精度抗锯齿
    S = 512 * ss
    yy, xx = np.mgrid[0:S, 0:S].astype(np.float32)
    # 归一化对称坐标：x in [-1, 1], y in [-1, 1]
    x = (xx - S * 0.5) / (S * 0.5)
    y = (yy - S * 0.5) / (S * 0.5)
    ax = np.abs(x)

    canvas = np.zeros((S, S, 4), dtype=np.float32)

    def composite(rgb: np.ndarray, alpha: np.ndarray) -> None:
        a = np.clip(alpha, 0.0, 1.0)
        dst_a = canvas[:, :, 3]
        out_a = a + dst_a * (1.0 - a)
        safe = np.maximum(out_a, 1e-6)
        canvas[:, :, :3] = (
            rgb * a[:, :, None] + canvas[:, :, :3] * dst_a[:, :, None] * (1.0 - a[:, :, None])
        ) / safe[:, :, None]
        canvas[:, :, 3] = out_a

    # 1. 拉丝香槟钛金低矮宽弧头梁（专按团雀圆润头穹比例定制：宽半轴 0.80、拱高半轴 0.56，贴合头顶不空高）
    arch_cy = 0.08
    rx_mid, ry_mid = 0.80, 0.57
    ex = x / rx_mid
    ey = (y - arch_cy) / ry_mid
    er = np.sqrt(ex * ex + ey * ey)
    ang = np.arctan2(-(y - arch_cy), ax)  # 0 在侧面，pi/2 在头顶
    band_half = 0.044 + 0.017 * np.sin(np.clip(ang, 0.0, math.pi * 0.5)) ** 1.4
    scale_n = np.sqrt((ex / rx_mid) ** 2 + (ey / ry_mid) ** 2)
    dist_arch = (er - 1.0) / np.maximum(scale_n, 1e-5)

    # 下端在 y = 0.14 处平滑收束进入耳罩支臂
    arch_cut = 1.0 - smoothstep(0.10, 0.16, y)
    arch_mask = (1.0 - smoothstep(band_half - 0.005, band_half + 0.005, np.abs(dist_arch))) * arch_cut

    # 头梁顶部内侧哑光黑硅胶软垫（内缘半层）
    pad_span = smoothstep(0.45, 0.70, ang)
    pad_inner = smoothstep(-band_half - 0.004, -band_half + 0.004, dist_arch)
    pad_outer = 1.0 - smoothstep(-0.008, 0.006, dist_arch)
    pad_mask = arch_mask * pad_span * pad_inner * pad_outer

    t_across = np.clip((dist_arch / np.maximum(band_half, 1e-4)), -1.0, 1.0)
    light_dir = np.clip(0.55 - 0.32 * x - 0.38 * (y + 0.25) + 0.30 * t_across, 0.0, 1.0)
    spec = np.exp(-((t_across - 0.35 + 0.18 * x) / 0.28) ** 2) * 0.42
    rim_dark = np.clip(1.0 - 0.35 * (t_across ** 2), 0.55, 1.0)

    ti_dark = np.array([118.0, 106.0, 90.0], dtype=np.float32)
    ti_mid = np.array([202.0, 188.0, 166.0], dtype=np.float32)
    ti_hi = np.array([248.0, 242.0, 232.0], dtype=np.float32)
    ti_rgb = (
        ti_dark[None, None, :] * (1.0 - light_dir[:, :, None])
        + ti_mid[None, None, :] * light_dir[:, :, None]
    ) * rim_dark[:, :, None]
    ti_rgb = np.clip(ti_rgb + (ti_hi[None, None, :] - ti_rgb) * spec[:, :, None], 0.0, 255.0)
    grain = np.sin(t_across * 18.0) * 1.6
    ti_rgb = np.clip(ti_rgb + grain[:, :, None], 0.0, 255.0)
    composite(ti_rgb, arch_mask)

    pad_light = np.clip(0.35 - 0.18 * x - 0.22 * t_across, 0.0, 1.0)
    pad_rgb = np.array([34.0, 32.0, 30.0]) + pad_light[:, :, None] * np.array([36.0, 34.0, 31.0])
    composite(pad_rgb, pad_mask)

    # 2. 伸缩滑轨支臂（连接头梁底端与耳罩转轴）
    stem_dx = np.abs(ax - 0.80)
    stem_half = 0.027
    stem_y = smoothstep(0.08, 0.12, y) * (1.0 - smoothstep(0.21, 0.25, y))
    stem_mask = (1.0 - smoothstep(stem_half - 0.004, stem_half + 0.004, stem_dx)) * stem_y
    st = (ax - 0.80) / stem_half
    st_rgb = ti_dark + (ti_mid - ti_dark) * np.clip(0.55 - 0.35 * st, 0.0, 1.0)[:, :, None]
    st_rgb = np.clip(st_rgb + np.exp(-((st + 0.25) / 0.32) ** 2)[:, :, None] * 42.0, 0.0, 255.0)
    composite(st_rgb, stem_mask)

    # 3. 饱满内向贴合耳罩（重心位于 y = 0.34，使耳罩自然夹住团雀眼侧太阳穴，头梁紧贴头顶不悬空）
    cup_cy = 0.34
    tilt = 0.07
    lx_raw = ax - 0.780
    ly_raw = y - cup_cy
    lx = lx_raw * math.cos(tilt) + ly_raw * math.sin(tilt)
    ly = -lx_raw * math.sin(tilt) + ly_raw * math.cos(tilt)

    # 3a. 内侧蓬松哑光黑皮革耳垫
    pad_ex = (lx + 0.072) / 0.086
    pad_ey = ly / 0.255
    pad_d = (np.abs(pad_ex) ** 2.4 + np.abs(pad_ey) ** 2.4) ** (1.0 / 2.4)
    earpad_mask = 1.0 - smoothstep(0.96, 1.03, pad_d)
    nx_p = np.clip(pad_ex, -1.0, 1.0)
    ny_p = np.clip(pad_ey, -1.0, 1.0)
    nz_p = np.sqrt(np.maximum(0.0, 1.0 - np.clip(nx_p * nx_p * 0.65 + ny_p * ny_p * 0.55, 0.0, 0.99)))
    gx_n = np.where(x >= 0, nx_p, -nx_p)
    diffuse_p = np.clip(-0.38 * gx_n - 0.48 * ny_p + 0.78 * nz_p, 0.0, 1.0)
    spec_p = np.power(np.clip(-0.25 * gx_n - 0.55 * ny_p + 0.80 * nz_p, 0.0, 1.0), 10.0) * 0.22
    earpad_rgb = (
        np.array([20.0, 19.0, 18.0])
        + diffuse_p[:, :, None] * np.array([50.0, 47.0, 44.0])
        + spec_p[:, :, None] * np.array([110.0, 102.0, 92.0])
    )
    seam_ao = np.exp(-((lx + 0.002) / 0.016) ** 2) * 0.38
    earpad_rgb = np.clip(earpad_rgb * (1.0 - seam_ao)[:, :, None], 0.0, 255.0)
    composite(earpad_rgb, earpad_mask)

    # 3b. 外侧拉丝香槟钛金圆弧耳壳
    sh_ex = (lx - 0.022) / 0.114
    sh_ey = ly / 0.225
    sh_d = (np.abs(sh_ex) ** 2.3 + np.abs(sh_ey) ** 2.3) ** (1.0 / 2.3)
    shell_mask = (1.0 - smoothstep(0.96, 1.03, sh_d)) * smoothstep(-0.028, -0.010, lx)
    nx_s = np.clip(sh_ex, -1.0, 1.0)
    ny_s = np.clip(sh_ey, -1.0, 1.0)
    nz_s = np.sqrt(np.maximum(0.0, 1.0 - np.clip(nx_s * nx_s * 0.7 + ny_s * ny_s * 0.6, 0.0, 0.99)))
    gx_s = np.where(x >= 0, nx_s, -nx_s)
    diff_s = np.clip(-0.32 * gx_s - 0.50 * ny_s + 0.80 * nz_s, 0.0, 1.0)
    spec_s = np.power(np.clip(-0.22 * gx_s - 0.52 * ny_s + 0.82 * nz_s, 0.0, 1.0), 14.0) * 0.55
    shell_rgb = (
        ti_dark * (1.0 - diff_s[:, :, None]) + ti_mid * diff_s[:, :, None]
    )
    shell_rgb = np.clip(shell_rgb + (ti_hi - shell_rgb) * spec_s[:, :, None], 0.0, 255.0)
    composite(shell_rgb, shell_mask)

    # 3c. 耳壳最外侧阶梯微帽 + 暖琥珀微光呼吸环
    cap_ex = (lx - 0.106) / 0.048
    cap_ey = ly / 0.140
    cap_d = np.sqrt(cap_ex * cap_ex + cap_ey * cap_ey)
    cap_mask = (1.0 - smoothstep(0.94, 1.04, cap_d)) * smoothstep(0.078, 0.094, lx)
    cap_diff = np.clip(0.55 - 0.35 * cap_ey + 0.20 * cap_ex, 0.0, 1.0)
    cap_rgb = np.clip(
        ti_dark * (1.0 - cap_diff[:, :, None]) + ti_hi * cap_diff[:, :, None] * 0.92,
        0.0,
        255.0,
    )
    composite(cap_rgb, cap_mask)

    glow_band = np.exp(-((lx - 0.112) / 0.012) ** 2) * (1.0 - smoothstep(0.10, 0.135, np.abs(ly)))
    glow_core = np.exp(-((lx - 0.112) / 0.0065) ** 2) * (1.0 - smoothstep(0.092, 0.122, np.abs(ly)))
    amber_halo = np.array([232.0, 148.0, 62.0], dtype=np.float32)
    amber_core = np.array([255.0, 224.0, 152.0], dtype=np.float32)
    composite(np.broadcast_to(amber_halo, (S, S, 3)), glow_band * 0.72 * shell_mask)
    composite(np.broadcast_to(amber_core, (S, S, 3)), glow_core * 0.94 * np.maximum(shell_mask, cap_mask))

    # 4. 滑轨顶帽小金属扣
    yoke_d = np.sqrt(((ax - 0.80) / 0.036) ** 2 + ((y - 0.115) / 0.038) ** 2)
    yoke_mask = 1.0 - smoothstep(0.92, 1.04, yoke_d)
    yoke_rgb = np.clip(ti_mid * 0.95 + (1.0 - yoke_d[:, :, None]) * 36.0, 0.0, 255.0)
    composite(yoke_rgb, yoke_mask)

    out_rgba = np.clip(canvas, 0.0, 255.0)
    out_rgba[:, :, 3] = np.clip(canvas[:, :, 3] * 255.0, 0.0, 255.0)
    img = Image.fromarray(out_rgba.astype(np.uint8))
    return img.resize((512, 512), Image.Resampling.LANCZOS)


def build_worn_glasses() -> Image.Image:
    """
    香槟钛金细框圆镜正面穿戴态重构（face_1_glasses）：
    严格正面正交左右完全对称（彻底移除悬出体外的 3/4 右侧镜腿），
    4× 超采样渲染极细拉丝香槟钛金双圆框 + 拱形鼻梁 + 微鼻托 + 极短外侧铰链桩头 + 极淡玻璃反光。
    左右镜心严格位于归一化内容宽度的对称黄金位（0.242 / 0.758），方便精确锁定双眼间距。
    """
    ss = 2
    W, H = 512 * ss, 200 * ss
    yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
    # 物理比例坐标系：横跨 [-1.32, 1.32]，纵跨 [-0.515, 0.515]
    x = (xx - W * 0.5) / (W * 0.5) * 1.32
    y = (yy - H * 0.5) / (W * 0.5) * 1.32
    ax = np.abs(x)

    canvas = np.zeros((H, W, 4), dtype=np.float32)

    def composite(rgb: np.ndarray, alpha: np.ndarray) -> None:
        a = np.clip(alpha, 0.0, 1.0)
        dst_a = canvas[:, :, 3]
        out_a = a + dst_a * (1.0 - a)
        safe = np.maximum(out_a, 1e-6)
        canvas[:, :, :3] = (
            rgb * a[:, :, None] + canvas[:, :, :3] * dst_a[:, :, None] * (1.0 - a[:, :, None])
        ) / safe[:, :, None]
        canvas[:, :, 3] = out_a

    lens_cx = 0.625
    lens_r = 0.435
    rim_half = 0.026

    # 拉丝香槟钛金色板（与原图 face_1_glasses 完全一致）
    ti_dark = np.array([124.0, 113.0, 98.0], dtype=np.float32)
    ti_mid = np.array([208.0, 196.0, 178.0], dtype=np.float32)
    ti_hi = np.array([252.0, 248.0, 240.0], dtype=np.float32)

    # 1. 极通透镜片微反光（极淡斜向棚拍柔光，确保黑曜石双眸 100% 清晰透亮）
    dl_x = ax - lens_cx
    dl_r = np.sqrt(dl_x * dl_x + y * y)
    inside_lens = 1.0 - smoothstep(lens_r - 0.015, lens_r - 0.002, dl_r)
    sheen_band = np.exp(-(((dl_x + y * 0.95) + 0.16) / 0.11) ** 2) * 0.12
    sheen_band2 = np.exp(-(((dl_x + y * 0.95) - 0.14) / 0.05) ** 2) * 0.06
    glass_a = inside_lens * (0.04 + sheen_band + sheen_band2)
    composite(np.broadcast_to(np.array([255.0, 252.0, 246.0], dtype=np.float32), (H, W, 3)), glass_a)

    # 2. 左右微鼻托（优雅贴于鼻梁内侧下方，不挡圆喙）
    pad_dx = (ax - 0.145) / 0.026
    pad_dy = (y - 0.045) / 0.072
    pad_d = np.sqrt(pad_dx * pad_dx + pad_dy * pad_dy)
    pad_mask = 1.0 - smoothstep(0.92, 1.05, pad_d)
    pad_rgb = np.broadcast_to(np.array([228.0, 220.0, 208.0], dtype=np.float32), (H, W, 3))
    composite(pad_rgb, pad_mask * 0.72)

    # 3. 精致柔和拱形钛金鼻梁（连接左右圆框内缘 ax in [0, 0.205]）
    bridge_y = -0.055 - 0.072 * np.cos(np.clip(ax / 0.215, 0.0, 1.0) * math.pi * 0.5)
    bridge_d = np.abs(y - bridge_y)
    bridge_span = 1.0 - smoothstep(0.195, 0.220, ax)
    bridge_mask = (1.0 - smoothstep(0.018, 0.025, bridge_d)) * bridge_span
    bt = np.clip((y - bridge_y) / 0.022, -1.0, 1.0)
    b_light = np.clip(0.65 - 0.45 * bt, 0.0, 1.0)
    b_rgb = ti_dark * (1.0 - b_light[:, :, None]) + ti_hi * b_light[:, :, None]
    composite(b_rgb, bridge_mask)

    # 4. 极短对称外侧铰链桩头（ax in [1.045, 1.155], y ≈ -0.025，无悬空长镜腿）
    lug_x = smoothstep(1.035, 1.055, ax) * (1.0 - smoothstep(1.135, 1.160, ax))
    lug_y = 1.0 - smoothstep(0.020, 0.029, np.abs(y + 0.025))
    lug_mask = lug_x * lug_y
    lt = np.clip((y + 0.025) / 0.025, -1.0, 1.0)
    l_rgb = ti_dark * (0.4 + 0.4 * lt[:, :, None]) + ti_hi * (0.6 - 0.4 * lt[:, :, None])
    composite(np.clip(l_rgb, 0.0, 255.0), lug_mask)

    # 5. 双圆形超细拉丝香槟钛金镜框
    rim_dist = np.abs(dl_r - lens_r)
    rim_mask = 1.0 - smoothstep(rim_half - 0.005, rim_half + 0.005, rim_dist)
    # 沿环截面做 3D 圆柱金属高光
    tube_n = np.clip((dl_r - lens_r) / rim_half, -1.0, 1.0)
    ang_r = np.arctan2(y, np.where(x >= 0, x - lens_cx, x + lens_cx))
    # 左上方主光源 + 右下方柔和金属反光
    key_l = np.clip(0.56 - 0.34 * np.cos(ang_r + 0.72) - 0.25 * tube_n, 0.0, 1.0)
    spec_r = np.exp(-((tube_n + 0.25) / 0.34) ** 2) * (0.28 + 0.42 * np.clip(-np.cos(ang_r + 0.75), 0.0, 1.0))
    rim_rgb = ti_dark * (1.0 - key_l[:, :, None]) + ti_mid * key_l[:, :, None]
    rim_rgb = np.clip(rim_rgb + (ti_hi - rim_rgb) * spec_r[:, :, None], 0.0, 255.0)
    composite(rim_rgb, rim_mask)

    out_rgba = np.clip(canvas, 0.0, 255.0)
    out_rgba[:, :, 3] = np.clip(canvas[:, :, 3] * 255.0, 0.0, 255.0)
    return Image.fromarray(out_rgba.astype(np.uint8))


def build_clean_shades(sheet_v2: Image.Image) -> Image.Image:
    """
    茶雾圆墨镜精修（face_3_shades）：
    保留原图哑光黑陶圆框与香槟钛金鼻梁，彻底清除镜片内透出的折叠镜腿暗影，
    替换为均匀通透的暖茶琥珀玻璃（带左上方极柔高光反射）。
    """
    cell = crop_grid_cell(sheet_v2, 1, 0)
    rgba = extract_foreground_rgba(cell, bg_dist_threshold=24.0, neutral_shadow_luma_min=212)
    norm, _ = normalize_sprite(rgba, target_size=512, pad_ratio=0.035)
    arr = np.array(norm, dtype=np.float32)
    h, w, _ = arr.shape
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    nx = xx / w
    ny = yy / h

    # 从原图黑框实测左右镜片内圈，完整覆盖镜片内侧（彻底消除外侧残留的折叠镜腿暗影）
    for lcx in (0.292, 0.708):
        lcy = 0.502
        dx = (nx - lcx) / 0.138
        dy = (ny - lcy) / 0.132
        r = np.sqrt(dx * dx + dy * dy)
        # 仅替换镜片内部像素，完整保留最外圈哑光黑镜框
        lens_w = 1.0 - smoothstep(0.86, 0.96, r)
        grad_t = np.clip((dy + 1.0) * 0.5, 0.0, 1.0)
        top_c = np.array([196.0, 146.0, 96.0], dtype=np.float32)
        bot_c = np.array([154.0, 102.0, 58.0], dtype=np.float32)
        glass_rgb = top_c * (1.0 - grad_t[:, :, None]) + bot_c * grad_t[:, :, None]
        glint = np.exp(-(((dx + dy * 0.85) + 0.48) / 0.24) ** 2) * 0.24
        glass_rgb = np.clip(glass_rgb + (255.0 - glass_rgb) * glint[:, :, None], 0.0, 255.0)
        glass_a = np.full((h, w), 192.0, dtype=np.float32)

        arr[:, :, :3] = arr[:, :, :3] * (1.0 - lens_w[:, :, None]) + glass_rgb * lens_w[:, :, None]
        arr[:, :, 3] = arr[:, :, 3] * (1.0 - lens_w) + glass_a * lens_w

    return Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8))


def build_clean_beret(sheet_v1: Image.Image) -> Image.Image:
    """
    暖燕麦贝雷帽精修（head_2_beret）：
    从高清原图重新抠图升至 512px，并平滑修掉帽口下方暴露的悬空暗色内底腔，
    让罗纹帽口紧密包覆团雀额顶弧度。
    """
    cell = crop_grid_cell(sheet_v1, 0, 1)
    rgba = extract_foreground_rgba(cell, bg_dist_threshold=18.0, neutral_shadow_luma_min=222)
    norm, _ = normalize_sprite(rgba, target_size=512, pad_ratio=0.035)
    arr = np.array(norm, dtype=np.float32)
    h, w, _ = arr.shape
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    nx = xx / w
    ny = yy / h

    # 沿罗纹帽口前缘平滑裁去下方暗色中空内腔
    # 对照 worn_landmarks.png 实测：左前帽口 (0.20, 0.78) -> 中央 (0.56, 0.705) -> 右前帽口 (0.91, 0.62)
    brim_x = np.array([0.00, 0.21, 0.38, 0.56, 0.74, 0.90, 1.00], dtype=np.float32)
    brim_y = np.array([0.82, 0.795, 0.752, 0.710, 0.672, 0.630, 0.610], dtype=np.float32)
    brim_cut = np.interp(nx, brim_x, brim_y)
    keep = 1.0 - smoothstep(-0.007, 0.007, ny - brim_cut)
    arr[:, :, 3] = arr[:, :, 3] * keep
    return Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8))


def build_clean_bowtie(sheet_v1: Image.Image) -> Image.Image:
    """迷你领结精修（neck_3_bowtie）：高清原图重抠并清除底角残余棚拍灰线。"""
    cell = crop_grid_cell(sheet_v1, 1, 2)
    rgba = extract_foreground_rgba(
        cell,
        bg_dist_threshold=20.0,
        neutral_shadow_luma_min=206,
        neutral_shadow_chroma_max=14,
    )
    return rgba


def build_clean_bucket_hat(sheet_v2: Image.Image) -> Image.Image:
    """织纹渔夫帽精修（head_3_bucket_hat）：高清原图重抠并剥离帽檐底缘极淡灰影。"""
    cell = crop_grid_cell(sheet_v2, 0, 0)
    rgba = extract_foreground_rgba(
        cell,
        bg_dist_threshold=20.0,
        neutral_shadow_luma_min=218,
        neutral_shadow_chroma_max=13,
    )
    return rgba


def build_clean_crown(sheet_v2: Image.Image) -> Image.Image:
    """窑金小冠冕精修（head_4_crown）：高清原图重抠并净色去底缘灰边。"""
    cell = crop_grid_cell(sheet_v2, 0, 1)
    rgba = extract_foreground_rgba(
        cell,
        bg_dist_threshold=20.0,
        neutral_shadow_luma_min=214,
        neutral_shadow_chroma_max=13,
    )
    return rgba


def build_clean_monocle(sheet_v2: Image.Image) -> Image.Image:
    """钛金单片镜精修（face_2_monocle）：保持通透镜片与清脆链条，去除链底淡灰影。"""
    cell = crop_grid_cell(sheet_v2, 0, 2)
    rgba = extract_foreground_rgba(
        cell,
        bg_dist_threshold=20.0,
        neutral_shadow_luma_min=212,
        neutral_shadow_chroma_max=13,
        erode_edge=False,
    )
    # 复用透明镜片内部处理（将封闭镜片白底转为 10~20% 玻璃柔光）
    arr = np.array(rgba, dtype=np.uint8)
    h, w, _ = arr.shape
    luma = arr[:, :, 0].astype(np.int32) * 299 + arr[:, :, 1].astype(np.int32) * 587 + arr[:, :, 2].astype(np.int32) * 114
    luma //= 1000
    chroma = arr[:, :, :3].max(axis=2).astype(np.int32) - arr[:, :, :3].min(axis=2).astype(np.int32)
    cand = (arr[:, :, 3] >= 180) & (luma >= 200) & (chroma <= 24)
    cand[: int(h * 0.14), :] = False
    cand[int(h * 0.62) :, :] = False
    cand[:, : int(w * 0.18)] = False
    cand[:, int(w * 0.72) :] = False

    visited = np.zeros((h, w), dtype=bool)
    best_comp: list[tuple[int, int]] = []
    ys, xs = np.where(cand)
    for y0, x0 in zip(ys.tolist(), xs.tolist()):
        if visited[y0, x0]:
            continue
        q: deque[tuple[int, int]] = deque([(x0, y0)])
        visited[y0, x0] = True
        comp: list[tuple[int, int]] = []
        while q:
            cx, cy = q.popleft()
            comp.append((cx, cy))
            for nx, ny in ((cx - 1, cy), (cx + 1, cy), (cx, cy - 1), (cx, cy + 1)):
                if 0 <= nx < w and 0 <= ny < h and cand[ny, nx] and not visited[ny, nx]:
                    visited[ny, nx] = True
                    q.append((nx, ny))
        if len(comp) > len(best_comp):
            best_comp = comp

    for x, y in best_comp:
        sheen = max(0, int(luma[y, x]) - 235)
        arr[y, x] = (255, 250, 244, min(52, 18 + sheen * 2))

    return Image.fromarray(arr)


def build_standalone_qa(sprites: dict[str, Image.Image], out_path: Path) -> None:
    """生成 12 件饰品在瓷白 (#F7F6F2) + 纯黑 (#000000) 双底下的独立质检总图。"""
    out_path.parent.mkdir(parents=True, exist_ok=True)
    names = list(sprites.keys())
    cell = 180
    margin = 10
    width = len(names) * (cell + margin) + margin
    height = 2 * (cell + margin) + margin + 26
    sheet = Image.new("RGB", (width, height), (232, 229, 222))
    draw = ImageDraw.Draw(sheet)

    for col, name in enumerate(names):
        sp = sprites[name].resize((cell - 16, cell - 16), Image.Resampling.LANCZOS)
        x = margin + col * (cell + margin)
        draw.rectangle([x, margin, x + cell, margin + cell], fill=(247, 246, 242))
        sheet.paste(sp, (x + 8, margin + 8), sp)
        y2 = margin * 2 + cell
        draw.rectangle([x, y2, x + cell, y2 + cell], fill=(0, 0, 0))
        sheet.paste(sp, (x + 8, y2 + 8), sp)
        draw.text((x + 4, height - 20), name, fill=(35, 33, 30))

    sheet.save(out_path)


def main() -> None:
    sheet_v1 = Image.open(SHEET_V1)
    sheet_v2 = Image.open(SHEET_V2)
    OUT_DIR.mkdir(parents=True, exist_ok=True)

    builders = [
        ("head_1_headphones", lambda: build_worn_headphones()),
        ("head_2_beret", lambda: build_clean_beret(sheet_v1)),
        ("head_3_bucket_hat", lambda: build_clean_bucket_hat(sheet_v2)),
        ("head_4_crown", lambda: build_clean_crown(sheet_v2)),
        ("face_1_glasses", lambda: build_worn_glasses()),
        ("face_2_monocle", lambda: build_clean_monocle(sheet_v2)),
        ("face_3_shades", lambda: build_clean_shades(sheet_v2)),
        ("neck_1_scarf", lambda: build_worn_scarf(sheet_v1)),
        ("neck_2_pendant", lambda: build_worn_pendant(sheet_v1)),
        ("neck_3_bowtie", lambda: build_clean_bowtie(sheet_v1)),
        ("neck_4_cape", lambda: build_worn_cape(sheet_v2)),
        ("neck_5_bandana", lambda: build_worn_bandana(sheet_v2)),
    ]

    metadata: dict[str, dict] = {}
    sprites: dict[str, Image.Image] = {}

    for name, fn in builders:
        raw_rgba = fn()
        normalized, norm_bbox = normalize_sprite(raw_rgba, target_size=512, pad_ratio=0.035)
        out_path = OUT_DIR / f"{name}.png"
        normalized.save(out_path, optimize=True)
        size_kb = round(out_path.stat().st_size / 1024.0, 1)
        metadata[name] = {
            "asset": f"assets/accessories/{name}.png",
            "sizeKb": size_kb,
            "bbox": norm_bbox,
        }
        sprites[name] = normalized
        print(f"[ok] {name}.png -> {size_kb} KB, bbox={norm_bbox}")

    build_standalone_qa(sprites, QA_STANDALONE)
    print(f"[qa] wrote {QA_STANDALONE}")
    print(json.dumps(metadata, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()

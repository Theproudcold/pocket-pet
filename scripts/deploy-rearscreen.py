#!/usr/bin/env python3
"""
小米 17 Pro 妙享背屏一键免 Root 部署脚本
功能：
1. 自动探测已连接的 ADB 设备与系统生成的 .ai_wallpaper/maml/<id>/rearscreen 槽位；
2. 首次自动备份原包，按真机 MS-DOS 2.0 ZIP 规范保留原包 etc/、assets/ai/、strings/、var_config.xml；
3. 支持 --mode offline（纯离线单文件正式包）与 --mode dev-hot（USB adb reverse 热重载调试包）；
4. 推送完成后自动拉起手机端妙享背屏设置页，免去手动翻 4 层设置。
"""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BACKUP_DIR = ROOT / ".cache" / "rearscreen-backup"
MAML_BASE = "/sdcard/Android/data/com.android.thememanager/files/MIUI/.ai_wallpaper/maml"
SLOT_ID_RE = re.compile(r"^[A-Za-z0-9._-]+$")


def run(cmd: list[str], capture: bool = False) -> str:
    res = subprocess.run(
        cmd,
        check=True,
        text=True,
        stdout=subprocess.PIPE if capture else None,
        stderr=subprocess.PIPE if capture else None,
    )
    return (res.stdout or "").strip() if capture else ""


def detect_device(explicit_serial: str | None) -> str:
    if explicit_serial:
        return explicit_serial
    out = run(["adb", "devices"], capture=True)
    devices = [
        line.split("\t")[0]
        for line in out.splitlines()[1:]
        if "\tdevice" in line
    ]
    if not devices:
        sys.exit("未检测到已授权的 ADB 设备，请检查 USB 调试连接。")
    return devices[0]


def detect_ai_slot(serial: str, explicit_slot: str | None = None) -> str:
    if explicit_slot:
        slot = explicit_slot.strip()
        if not SLOT_ID_RE.fullmatch(slot) or slot in (".", ".."):
            sys.exit(f"非法槽位 ID：{explicit_slot}")
        return f"{MAML_BASE}/{slot}/rearscreen"
    out = run(
        ["adb", "-s", serial, "shell", f"ls -1t {MAML_BASE} 2>/dev/null || true"],
        capture=True,
    )
    slots = [
        line.strip()
        for line in out.splitlines()
        if line.strip() and SLOT_ID_RE.fullmatch(line.strip()) and line.strip() not in (".", "..")
    ]
    if not slots:
        sys.exit(
            f"未找到 AI 壁纸槽位（{MAML_BASE} 为空）。\n"
            "请先在手机「设置 → 妙享背屏 → AI 动态壁纸」生成任意一张 AI 壁纸。"
        )
    return f"{MAML_BASE}/{slots[0]}/rearscreen"


def validate_original_zip(orig_zip: Path) -> None:
    try:
        with zipfile.ZipFile(orig_zip, "r") as zin:
            names = set(zin.namelist())
            if "var_config.xml" not in names:
                sys.exit(
                    f"原始备份包缺少 var_config.xml：{orig_zip}\n"
                    "该槽位可能已被旧版损坏，请用手机端 App「一键写入背屏」自动修复，或删掉异常备份并在手机重新生成 AI 壁纸。"
                )
            var_config = zin.read("var_config.xml").decode("utf-8", errors="replace")
            if "<WidgetConfig" not in var_config:
                sys.exit(
                    f"原始备份包 var_config.xml 缺少 <WidgetConfig>（旧版坏包结构）：{orig_zip}\n"
                    "请先删除该缓存备份或在手机 App 内直接一键修复写入。"
                )
    except zipfile.BadZipFile:
        sys.exit(f"原始备份包不是合法 ZIP：{orig_zip}")


def pack_rearscreen_zip(
    orig_zip: Path,
    out_zip: Path,
    manifest_template: Path,
    index_html: Path | None,
    width: int,
    height: int,
    pet_riv: Path | None = None,
) -> None:
    manifest_xml = (
        manifest_template.read_text(encoding="utf-8")
        .replace("{{CANVAS_WIDTH}}", str(width))
        .replace("{{CANVAS_HEIGHT}}", str(height))
    )
    # 校验 XML 良构
    subprocess.run(
        ["xmllint", "--noout", "-"],
        input=manifest_xml.encode("utf-8"),
        check=True,
    )

    with zipfile.ZipFile(orig_zip, "r") as zin, zipfile.ZipFile(
        out_zip, "w", compression=zipfile.ZIP_DEFLATED
    ) as zout:
        for item in zin.infolist():
            if item.filename in ("manifest.xml", "web/index.html", "web/pet.riv"):
                continue
            info = zipfile.ZipInfo(item.filename, date_time=item.date_time)
            info.compress_type = item.compress_type
            info.create_system = 0  # MS-DOS 兼容格式
            info.external_attr = 0
            zout.writestr(info, zin.read(item.filename))

        manifest_info = zipfile.ZipInfo("manifest.xml", date_time=(2026, 11, 24, 23, 10, 0))
        manifest_info.compress_type = zipfile.ZIP_DEFLATED
        manifest_info.create_system = 0
        manifest_info.external_attr = 0
        zout.writestr(manifest_info, manifest_xml.encode("utf-8"))

        if index_html is not None:
            html_info = zipfile.ZipInfo("web/index.html", date_time=(2026, 11, 24, 23, 10, 0))
            html_info.compress_type = zipfile.ZIP_DEFLATED
            html_info.create_system = 0
            html_info.external_attr = 0
            zout.writestr(html_info, index_html.read_bytes())

        if pet_riv is not None and pet_riv.exists() and pet_riv.stat().st_size > 0:
            riv_info = zipfile.ZipInfo("web/pet.riv", date_time=(2026, 11, 24, 23, 10, 0))
            riv_info.compress_type = zipfile.ZIP_DEFLATED
            riv_info.create_system = 0
            riv_info.external_attr = 0
            zout.writestr(riv_info, pet_riv.read_bytes())


def main() -> None:
    parser = argparse.ArgumentParser(description="Pocket Pet 小米 17 Pro 背屏一键部署工具")
    parser.add_argument("--mode", choices=["offline", "dev-hot"], default="offline")
    parser.add_argument("--serial", default=None)
    parser.add_argument("--slot", default=None, help="显式指定 .ai_wallpaper/maml/<slotId>")
    parser.add_argument("--width", type=int, default=904)
    parser.add_argument("--height", type=int, default=572)
    parser.add_argument("--no-open", action="store_true", help="推送后不自动拉起手机背屏设置页")
    args = parser.parse_args()

    serial = detect_device(args.serial)
    remote_target = detect_ai_slot(serial, args.slot)
    slot_id = remote_target.split("/")[-2]

    BACKUP_DIR.mkdir(parents=True, exist_ok=True)
    backup_zip = BACKUP_DIR / f"{slot_id}.orig.zip"
    if not backup_zip.exists():
        # 优先复用已有真机原始备份，否则从手机拉取当前包备份
        print(f"[PocketPet] 备份原始槽位包 -> {backup_zip}")
        run(["adb", "-s", serial, "pull", remote_target, str(backup_zip)])
    validate_original_zip(backup_zip)

    if args.mode == "dev-hot":
        manifest_path = ROOT / "apps/rearscreen/maml/manifest.dev.xml"
        html_path = None
        run(["adb", "-s", serial, "reverse", "tcp:5178", "tcp:5178"])
        print("[PocketPet] 已打通 adb reverse tcp:5178 -> 电脑 Vite 开发服务（开发热重载模式）")
    else:
        manifest_path = ROOT / "apps/rearscreen/maml/manifest.template.xml"
        html_path = ROOT / "apps/rearscreen/dist/index.html"
        riv_path = ROOT / "apps/rearscreen/public/pet.riv"
        if not html_path.exists():
            sys.exit("缺少 apps/rearscreen/dist/index.html，请先运行 pnpm sync:rearscreen-assets。")

    with tempfile.TemporaryDirectory() as tmp:
        out_zip = Path(tmp) / "rearscreen.zip"
        pack_rearscreen_zip(
            orig_zip=backup_zip,
            out_zip=out_zip,
            manifest_template=manifest_path,
            index_html=html_path,
            width=args.width,
            height=args.height,
            pet_riv=riv_path if args.mode == "offline" else None,
        )
        run(["adb", "-s", serial, "push", str(out_zip), remote_target])
        run(["adb", "-s", serial, "shell", f"chmod 666 {remote_target}"])
        print(f"[PocketPet] 已部署 ({args.mode}) -> {remote_target} ({out_zip.stat().st_size} bytes)")

    if not args.no_open:
        subprocess.run(
            ["adb", "-s", serial, "shell", "am", "start", "-a", "miui.intent.action.rearscreen_setting"],
            check=False,
        )
        print("[PocketPet] 已自动在手机端打开妙享背屏设置页，点一下对应 AI 壁纸应用即可。")


if __name__ == "__main__":
    main()

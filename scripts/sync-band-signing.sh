#!/usr/bin/env bash
set -euo pipefail

# Pocket Pet 小米手环同源签名证书导出脚本
# 将 Android keystore（debug 或 release）转换为 Xiaomi Vela 快应用构建所需的 private.pem 与 certificate.pem。
# 安全红线：产物仅落盘于 .gitignore 忽略目录，绝不提交进 Git 仓库。

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MODE="debug"
KEYSTORE_PATH=""
KEY_ALIAS=""
STORE_PASS=""
KEY_PASS=""
OUT_DIR=""

usage() {
  cat <<'EOF'
用法:
  bash scripts/sync-band-signing.sh [--mode debug|release] [--keystore <path>] [--alias <alias>] [--storepass <pass>] [--keypass <pass>] [--out-dir <dir>]

示例:
  # 导出默认 Android Debug 同源签名到 apps/band/sign/debug/
  pnpm band:sync-signing

  # 导出正式 Release 同源签名到 apps/band/sign/release/
  bash scripts/sync-band-signing.sh --mode release --keystore /abs/path/release.jks --alias pocketpet
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode)
      MODE="${2:-}"
      shift 2
      ;;
    --keystore)
      KEYSTORE_PATH="${2:-}"
      shift 2
      ;;
    --alias)
      KEY_ALIAS="${2:-}"
      shift 2
      ;;
    --storepass)
      STORE_PASS="${2:-}"
      shift 2
      ;;
    --keypass)
      KEY_PASS="${2:-}"
      shift 2
      ;;
    --out-dir)
      OUT_DIR="${2:-}"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "[error] 未知参数: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if [[ "$MODE" != "debug" && "$MODE" != "release" ]]; then
  echo "[error] --mode 仅支持 debug 或 release，当前为: $MODE" >&2
  exit 1
fi

# 1. 强校验 Git 忽略规则生效，防止私钥或证书被误追踪
if command -v git >/dev/null 2>&1 && git -C "$ROOT_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  for probe in "apps/band/sign/${MODE}/private.pem" "apps/band/sign/${MODE}/certificate.pem" "tmp_signing_probe.p12"; do
    if ! git -C "$ROOT_DIR" check-ignore -q "$probe"; then
      echo "[error] 安全拦截：$probe 未被 .gitignore 忽略，拒绝导出签名文件。" >&2
      exit 1
    fi
  done
fi

# 2. 校验基础工具
for bin in keytool openssl node; do
  if ! command -v "$bin" >/dev/null 2>&1; then
    echo "[error] 缺少必需工具: $bin，请先安装后重试。" >&2
    exit 1
  fi
done

# 3. 校验 Android applicationId 与 Vela manifest.json 包名完全一致
node "$ROOT_DIR/scripts/check-band-package.mjs" --strict-package >/dev/null

# 4. 解析默认参数（仅 debug 模式允许使用 Android SDK 默认 debug 凭据）
if [[ -z "$OUT_DIR" ]]; then
  OUT_DIR="$ROOT_DIR/apps/band/sign/$MODE"
fi

if [[ "$MODE" == "debug" ]]; then
  [[ -z "$KEYSTORE_PATH" ]] && KEYSTORE_PATH="${HOME}/.android/debug.keystore"
  [[ -z "$KEY_ALIAS" ]] && KEY_ALIAS="androiddebugkey"
  [[ -z "$STORE_PASS" ]] && STORE_PASS="android"
  [[ -z "$KEY_PASS" ]] && KEY_PASS="$STORE_PASS"
else
  if [[ -z "$KEYSTORE_PATH" || -z "$KEY_ALIAS" ]]; then
    echo "[error] release 模式必须显式指定 --keystore 与 --alias" >&2
    exit 1
  fi
  if [[ -z "$STORE_PASS" ]]; then
    STORE_PASS="${POCKET_PET_KEYSTORE_PASS:-}"
  fi
  if [[ -z "$STORE_PASS" ]]; then
    read -r -s -p "请输入 Keystore 密码: " STORE_PASS
    echo ""
  fi
  if [[ -z "$KEY_PASS" ]]; then
    KEY_PASS="${POCKET_PET_KEY_PASS:-$STORE_PASS}"
  fi
fi

if [[ ! -f "$KEYSTORE_PATH" ]]; then
  echo "[error] 找不到 Keystore 文件: $KEYSTORE_PATH" >&2
  if [[ "$MODE" == "debug" ]]; then
    echo "[hint] 请先在 apps/mobile 执行一次 flutter build apk --debug 生成默认 ~/.android/debug.keystore，或通过 --keystore 指定路径。" >&2
  fi
  exit 1
fi

mkdir -p "$OUT_DIR"
TMP_P12="$(mktemp "${TMPDIR:-/tmp}/pocket-pet-band-sign.XXXXXX.p12")"
cleanup() {
  rm -f "$TMP_P12"
}
trap cleanup EXIT

# 5. JKS/Keystore -> 临时 PKCS12（移除空占位文件让 keytool 创建）
rm -f "$TMP_P12"
keytool -importkeystore \
  -srckeystore "$KEYSTORE_PATH" \
  -srcalias "$KEY_ALIAS" \
  -srcstorepass "$STORE_PASS" \
  -srckeypass "$KEY_PASS" \
  -destkeystore "$TMP_P12" \
  -deststoretype PKCS12 \
  -deststorepass "$STORE_PASS" \
  -destkeypass "$STORE_PASS" \
  -noprompt >/dev/null 2>&1

# 6. 提取未加密私钥与证书（兼容 OpenSSL 1.1 与 OpenSSL 3.x）
PRIVATE_PEM="$OUT_DIR/private.pem"
CERT_PEM="$OUT_DIR/certificate.pem"

export_pkcs12() {
  local extra_flag=("$@")
  openssl pkcs12 -in "$TMP_P12" -nocerts -nodes -passin "pass:${STORE_PASS}" "${extra_flag[@]}" 2>/dev/null \
    | openssl pkey -out "$PRIVATE_PEM" >/dev/null 2>&1
  openssl pkcs12 -in "$TMP_P12" -clcerts -nokeys -passin "pass:${STORE_PASS}" "${extra_flag[@]}" 2>/dev/null \
    | openssl x509 -out "$CERT_PEM" >/dev/null 2>&1
}

if ! export_pkcs12; then
  # OpenSSL 3 处理旧版 JKS 转出的 RC2/3DES 算法需追加 -legacy
  openssl pkcs12 -in "$TMP_P12" -nocerts -nodes -passin "pass:${STORE_PASS}" -legacy \
    | openssl pkey -out "$PRIVATE_PEM" >/dev/null
  openssl pkcs12 -in "$TMP_P12" -clcerts -nokeys -passin "pass:${STORE_PASS}" -legacy \
    | openssl x509 -out "$CERT_PEM" >/dev/null
fi

chmod 600 "$PRIVATE_PEM"
chmod 644 "$CERT_PEM"

FINGERPRINT="$(openssl x509 -in "$CERT_PEM" -noout -fingerprint -sha256 | sed 's/^.*=//')"

echo "[ok] 同源签名导出完成（mode=${MODE}）"
echo "  - 私钥: ${PRIVATE_PEM} (chmod 600)"
echo "  - 证书: ${CERT_PEM}"
echo "  - SHA-256 指纹: ${FINGERPRINT}"
echo "  - 严禁将上述文件提交至 Git；接下来可使用 Xiaomi Vela 工具链打包同源签名 .rpk 并通过 AstroBox 侧载。"

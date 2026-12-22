#!/bin/bash
# 从 UTM 官方 release 里抽出 QEMU.framework，放进 APKBox/Frameworks/
# 用法： ./scripts/fetch-qemu-sysroot.sh            # 自动取最新 release
#        ./scripts/fetch-qemu-sysroot.sh <ipa-url>  # 指定 URL
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="$ROOT/Frameworks"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

URL="${1:-}"
if [ -z "$URL" ]; then
  echo "==> 查询 UTM 最新 release"
  URL=$(curl -s https://api.github.com/repos/utmapp/UTM/releases/latest \
        | grep -o '"browser_download_url": *"[^"]*\.ipa"' \
        | head -1 | sed 's/.*"\(https[^"]*\)"/\1/')
fi

if [ -z "$URL" ]; then
  echo "!! 没拿到下载地址（可能触发了 API 限流），请手动传入 UTM.ipa 的直链"
  exit 1
fi

echo "==> 下载 $URL"
curl -L --progress-bar "$URL" -o "$TMP/utm.ipa"

echo "==> 解包"
unzip -q "$TMP/utm.ipa" -d "$TMP/app"

FW=$(find "$TMP/app" -type d -name "QEMU.framework" | head -1)
if [ -z "$FW" ]; then
  echo "!! IPA 里没有 QEMU.framework，改用 UTM 源码自行构建："
  echo "   git clone https://github.com/utmapp/UTM && cd UTM && ./scripts/build_utm.sh"
  exit 1
fi

mkdir -p "$DEST"
rm -rf "$DEST/QEMU.framework"
cp -R "$FW" "$DEST/"

# UEFI 固件（有就一起拿）
find "$TMP/app" -name "QEMU_EFI*.fd" -exec cp {} "$ROOT/APKBox/Resources/" \; || true

echo "==> 完成：$(du -sh "$DEST/QEMU.framework" | cut -f1) 已放入 Frameworks/"
echo "==> 检查导出符号："
nm -gU "$DEST/QEMU.framework/QEMU" 2>/dev/null | grep -E "qemu_main|qemu_init" || \
  echo "   !! 没找到 qemu_main / qemu_init，见 docs/QEMU-INTEGRATION.md 的「符号导出」一节"
echo "==> 下一步：xcodegen generate，然后在 Xcode 里把 QEMU.framework 设为 Embed & Sign"

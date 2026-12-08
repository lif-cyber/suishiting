#!/usr/bin/env bash
# 在 macOS 上一条命令出未签名 IPA
set -euo pipefail
cd "$(dirname "$0")"

command -v xcodegen >/dev/null 2>&1 || brew install xcodegen

xcodegen generate

rm -rf build out
xcodebuild \
  -project Suishiting.xcodeproj \
  -scheme Suishiting \
  -configuration Release \
  -sdk iphoneos \
  -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  build

APP="build/Build/Products/Release-iphoneos/Suishiting.app"
[ -d "$APP" ] || { echo "构建产物不存在：$APP"; exit 1; }

mkdir -p out/Payload
cp -R "$APP" out/Payload/

(cd out && zip -qry Suishiting-8.0.0-unsigned.ipa Payload)
echo "完成：out/Suishiting-8.0.0-unsigned.ipa"
echo "用 SideStore / AltStore / Sideloadly 签名安装（首次需 7 天证书，SideStore 可自动续签）"

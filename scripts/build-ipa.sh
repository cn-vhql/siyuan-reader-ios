#!/usr/bin/env bash
#
# 在 macOS 上构建未签名 ipa（不需要 Apple ID / 证书）。
#
#   用法: ./scripts/build-ipa.sh [Release|Debug]
#   产物: build/SiYuanReader.ipa
#
# 依赖: Xcode 命令行工具 + xcodegen (brew install xcodegen)
set -euo pipefail

CONFIG="${1:-Release}"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
ARCHIVE_PATH="$BUILD_DIR/SiYuanReader.xcarchive"
EXPORT_DIR="$BUILD_DIR/export"
IPA_PATH="$BUILD_DIR/SiYuanReader.ipa"

if ! command -v xcodebuild >/dev/null 2>&1; then
  echo "错误: 未找到 xcodebuild，请在 macOS + Xcode 环境运行" >&2
  exit 1
fi

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "错误: 未找到 xcodegen，请执行 brew install xcodegen" >&2
  exit 1
fi

cd "$ROOT_DIR"
rm -rf "$ARCHIVE_PATH" "$EXPORT_DIR" "$IPA_PATH"
mkdir -p "$BUILD_DIR"

echo "==> 生成 Xcode 工程"
xcodegen generate --quiet

echo "==> 归档 ($CONFIG, 未签名)"
xcodebuild \
  -project SiYuanReader.xcodeproj \
  -scheme SiYuanReader \
  -configuration "$CONFIG" \
  -sdk iphoneos \
  -archivePath "$ARCHIVE_PATH" \
  CODE_SIGN_IDENTITY="" \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGN_ENTITLEMENTS="" \
  archive

APP_PATH="$ARCHIVE_PATH/Products/Applications/SiYuanReader.app"
if [ ! -d "$APP_PATH" ]; then
  echo "错误: 归档产物缺失: $APP_PATH" >&2
  exit 1
fi

echo "==> 打包 ipa"
mkdir -p "$EXPORT_DIR/Payload"
cp -R "$APP_PATH" "$EXPORT_DIR/Payload/"
( cd "$EXPORT_DIR" && /usr/bin/zip -qry "$IPA_PATH" Payload )

echo "==> 完成: $IPA_PATH"
echo "    大小: $(du -h "$IPA_PATH" | cut -f1)"
echo "    安装: 用 Sideloadly / AltStore 自签后安装（免费账号签名 7 天需重签）"

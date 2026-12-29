#!/bin/sh
# 「SDカード初期化.app」を作って ~/Applications に置く（Macで実行）
set -e
cd "$(dirname "$0")"
APP="${1:-$HOME/Applications/SDカード初期化.app}"
TMP=$(mktemp -d)
osacompile -o "$TMP/a.app" main.applescript
cp sdinit.py "$TMP/a.app/Contents/Resources/"
P="$TMP/a.app/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string io.github.ginji001.photo-renamer.sdinit "$P"
plutil -replace CFBundleName -string "SDカード初期化" "$P"
plutil -replace CFBundleURLTypes -json '[{"CFBundleURLName":"SDカード初期化","CFBundleURLSchemes":["photo-renamer-sdinit"]}]' "$P"
plutil -replace NSRemovableVolumesUsageDescription -string "SDカードの録画がHDにあるか確認するために使います。" "$P"
codesign --force --deep -s - "$TMP/a.app"
rm -rf "$APP"
mkdir -p "$(dirname "$APP")"
mv "$TMP/a.app" "$APP"
rmdir "$TMP"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP"
echo "設置しました：$APP"

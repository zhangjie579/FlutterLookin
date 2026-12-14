#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p dist build/mac
tmp="$(mktemp -d "$PWD/build/mac/pack.XXXXXX")"
export CLANG_MODULE_CACHE_PATH="$PWD/build/mac/modules"
name=FlutterLookin
for arch in arm64 x86_64; do
  xcrun swiftc -swift-version 5 -O -target "$arch-apple-macosx13.0" macos/main.swift macos/Connection.swift macos/Model.swift macos/Stage.swift macos/Inspector.swift macos/Measurement.swift macos/Preferences.swift -o "$tmp/$arch"
done
xcrun lipo -create "$tmp/arm64" "$tmp/x86_64" -output "$tmp/$name"
xcrun swiftc macos/icon.swift -o "$tmp/icon"
app="$tmp/$name.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$tmp/$name.iconset"
cp "$tmp/$name" "$app/Contents/MacOS/$name"
"$tmp/icon" "$tmp/icon.png"
for n in 16 32 128 256 512; do
  for scale in 1 2; do
    suffix=""
    if [[ $scale == 2 ]]; then suffix="@2x"; fi
    sips -z "$((n*scale))" "$((n*scale))" "$tmp/icon.png" --out "$tmp/$name.iconset/icon_${n}x${n}$suffix.png" >/dev/null
  done
done
if ! iconutil -c icns "$tmp/$name.iconset" -o "$app/Contents/Resources/AppIcon.icns"; then
  git show HEAD:dist/$name.app/Contents/Resources/AppIcon.icns > "$app/Contents/Resources/AppIcon.icns"
fi
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.flutterlookin.android.native</string>
<key>CFBundleName</key><string>$name</string>
<key>CFBundleDisplayName</key><string>$name</string>
<key>CFBundleExecutable</key><string>$name</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleShortVersionString</key><string>0.4.5</string>
<key>CFBundleVersion</key><string>10</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSLocalNetworkUsageDescription</key><string>发现并连接本地 iOS Flutter Debug 会话。</string>
<key>NSBonjourServices</key><array><string>_dartVmService._tcp</string><string>_flutterlookin._tcp</string></array>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict></plist>
PLIST
codesign --force -s - "$app/Contents/MacOS/$name"
codesign --force -s - "$app"
codesign --verify --strict --all-architectures "$app"
rm -rf "dist/$name.app"
ditto "$app" "dist/$name.app"
codesign --verify --strict --all-architectures "dist/$name.app"
ditto -c -k --keepParent "dist/$name.app" "dist/$name.zip"
unzip -tq "dist/$name.zip"

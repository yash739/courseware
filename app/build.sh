#!/bin/bash
# Build Courseware.app and install it in ~/Applications. `./build.sh test` makes a separate copy in build/ with its own data instead.
set -euo pipefail
cd "$(dirname "$0")"
# The editor, cards and study-room pages are bundled from editor/ when they're missing or older than their source.
if [ ! -f Resources/editor/editor.js ] || [ -n "$(find editor -maxdepth 1 -type f -newer Resources/editor/editor.js)" ]; then (cd editor && { [ -d node_modules ] || npm ci --silent; } && mkdir -p ../Resources/{editor,cards,room} && node build.mjs); fi
swift build -c release
ID=local.courseware.app; NAME=Courseware; SCHEME=courseware; if [ "${1:-}" = test ]; then ID=local.courseware.test; NAME="Courseware Test"; SCHEME=courseware-test; fi
A="build/$NAME.app"; rm -rf "$A" build/icon.iconset; mkdir -p "$A"/Contents/MacOS "$A"/Contents/Resources build/icon.iconset
cp "$(swift build -c release --show-bin-path)/Courseware" "$A"/Contents/MacOS/
# SwiftPM stamps the oldest supported macOS as the SDK, which makes macOS fall back to its old look. Stamp the real one.
vtool -set-build-version macos 26.0 "$(xcrun --show-sdk-version)" -replace -output "$A"/Contents/MacOS/Courseware "$A"/Contents/MacOS/Courseware
cp -R Resources/editor Resources/room Resources/cards LICENSES.txt "$A"/Contents/Resources/
# The tools travel inside the app, and are copied out the first time it runs on a Mac without them.
mkdir -p "$A"/Contents/Resources/tools/handwriting; cp ../tools/*.py "$A"/Contents/Resources/tools/; cp ../tools/handwriting/{transcribe.py,setup.sh} "$A"/Contents/Resources/tools/handwriting/
swift icon.swift build/icon.iconset && iconutil -c icns build/icon.iconset -o "$A"/Contents/Resources/AppIcon.icns
cat > "$A"/Contents/Info.plist <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>$NAME</string><key>CFBundleIdentifier</key><string>$ID</string>
<key>CFBundleExecutable</key><string>Courseware</string><key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string><key>CFBundleShortVersionString</key><string>1.0</string><key>CFBundleVersion</key><string>1</string>
<key>CFBundleURLTypes</key><array><dict><key>CFBundleURLName</key><string>$ID</string><key>CFBundleURLSchemes</key><array><string>$SCHEME</string></array></dict></array>
<key>CFBundleDocumentTypes</key><array><dict><key>CFBundleTypeName</key><string>Courseware Note</string><key>CFBundleTypeRole</key><string>Editor</string><key>LSHandlerRank</key><string>Owner</string><key>LSItemContentTypes</key><array><string>local.courseware.note</string></array></dict></array>
<key>UTExportedTypeDeclarations</key><array><dict><key>UTTypeIdentifier</key><string>local.courseware.note</string><key>UTTypeDescription</key><string>Courseware Note</string><key>UTTypeConformsTo</key><array><string>public.json</string></array><key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>coursenote</string></array></dict></dict></array>
<key>NSContactsUsageDescription</key><string>To choose who to call on FaceTime.</string>
<key>LSMinimumSystemVersion</key><string>26.0</string><key>NSHighResolutionCapable</key><true/><key>LSApplicationCategoryType</key><string>public.app-category.education</string>
</dict></plist>
P
codesign --force -s - "$A"
[ "${1:-}" = test ] && { echo "Built $PWD/$A"; exit; }
mkdir -p ~/Applications && rm -rf ~/Applications/Courseware.app && cp -R "$A" ~/Applications/
echo "Installed ~/Applications/Courseware.app"

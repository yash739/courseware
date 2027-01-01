#!/bin/bash
# Build Courseware.app and install it in ~/Applications.
#   ./build.sh stage   only builds it, in build/. The app uses this to update itself
#   ./build.sh test    builds a separate copy, in build/, with its own settings
set -euo pipefail
cd "$(dirname "$0")"
# The editor, cards and study-room pages are bundled from editor/, and the result is kept in git so that only people who change
# them need Node. source.sha says which source they were made from.
SUM="$(cat editor/*.{js,mjs,css,html,json} | shasum -a 256 | cut -c1-64)"
if [ "$(cat Resources/source.sha 2>/dev/null)" != "$SUM" ]; then
    if command -v npm >/dev/null; then (cd editor && { [ -d node_modules ] || npm ci --silent; } && mkdir -p ../Resources/{editor,cards,room} && node build.mjs); echo "$SUM" >Resources/source.sha
    else echo "Note: editor/ has changed, but Node isn't installed, so the last bundled pages are used." >&2; fi
fi
swift build -c release
ID=local.courseware.app; NAME=Courseware; SCHEME=courseware; if [ "${1:-}" = test ]; then ID=local.courseware.test; NAME="Courseware Test"; SCHEME=courseware-test; fi
COMMIT="$(git rev-parse HEAD 2>/dev/null || true)"; COUNT="$(git rev-list --count HEAD 2>/dev/null || echo 1)"; WEB="$(git remote get-url origin 2>/dev/null | grep "^https://[^@]*$" || true)"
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
<key>CFBundlePackageType</key><string>APPL</string><key>CFBundleShortVersionString</key><string>1.0.$COUNT</string><key>CFBundleVersion</key><string>$COUNT</string>
<key>CoursewareCommit</key><string>$COMMIT</string><key>CoursewareWeb</key><string>${WEB%.git}</string>
<key>CFBundleURLTypes</key><array><dict><key>CFBundleURLName</key><string>$ID</string><key>CFBundleURLSchemes</key><array><string>$SCHEME</string></array></dict></array>
<key>CFBundleDocumentTypes</key><array><dict><key>CFBundleTypeName</key><string>Courseware Note</string><key>CFBundleTypeRole</key><string>Editor</string><key>LSHandlerRank</key><string>Owner</string><key>LSItemContentTypes</key><array><string>local.courseware.note</string></array></dict></array>
<key>UTExportedTypeDeclarations</key><array><dict><key>UTTypeIdentifier</key><string>local.courseware.note</string><key>UTTypeDescription</key><string>Courseware Note</string><key>UTTypeConformsTo</key><array><string>public.json</string></array><key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>coursenote</string></array></dict></dict></array>
<key>NSContactsUsageDescription</key><string>To choose who to call on FaceTime.</string>
<key>LSMinimumSystemVersion</key><string>26.0</string><key>NSHighResolutionCapable</key><true/><key>LSApplicationCategoryType</key><string>public.app-category.education</string>
</dict></plist>
P
codesign --force -s - "$A"
# Where the code is, so the app can look for updates. Kept in its settings rather than the app, which may be sent to others.
[ "${1:-}" = stage ] || defaults write $ID source "$(cd .. && pwd)"
[ -n "${1:-}" ] && { echo "Built $PWD/$A"; exit; }
mkdir -p ~/Applications && rm -rf ~/Applications/Courseware.app && cp -R "$A" ~/Applications/
echo "Installed ~/Applications/Courseware.app"

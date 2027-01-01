#!/bin/bash
# Builds Courseware on this Mac, puts it in ~/Applications and opens it. Run it again at any time: your notes aren't touched.
set -euo pipefail
cd "$(dirname "$0")"
stop() { echo; echo "$1" >&2; exit 1; }

[ "$(uname -sm)" = "Darwin arm64" ] || stop "Courseware needs a Mac with an Apple chip (M1 or later)."
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 26 ] || stop "Courseware needs macOS 26 or later. This Mac has $(sw_vers -productVersion)."
if ! xcode-select -p >/dev/null 2>&1; then
    xcode-select --install 2>/dev/null || true
    stop "Apple's free command line tools are needed first. Click Install in the window that just opened, then run this again."
fi
SDK="$(xcrun --show-sdk-version 2>/dev/null || echo 0)"
[ "${SDK%%.*}" -ge 26 ] || stop "Apple's command line tools are out of date. Update them in System Settings > General > Software Update, then run this again."

echo "Building Courseware. The first time takes a few minutes."
app/build.sh
open ~/Applications/Courseware.app
echo "Done. It's in the Applications folder inside your home folder, and will tell you when there's an update."

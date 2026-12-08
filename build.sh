#!/usr/bin/env bash
set -euo pipefail

DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
cd "$DIR"

if [[ -d "/Applications/Xcode.app/Contents/Developer" ]]; then
    export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
fi

CONFIG="debug"
RUN_APP=false
TARGET_FILE=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        -R|--release) CONFIG="release"; shift ;;
        -d|--debug)   CONFIG="debug"; shift ;;
        -r|--run)     RUN_APP=true; shift ;;
        *)            TARGET_FILE="$1"; shift ;;
    esac
done

echo "==> [1/4] Building Rust folio-core (release)..."
(cd "$DIR/crates/folio-core" && cargo build --release)

echo "==> [2/4] Building Folio ($CONFIG)..."
swift build -c "$CONFIG"

BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
APP_DIR="$DIR/build/$CONFIG/Folio.app"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

echo "==> [3/4] Assembling $APP_DIR..."
cp -f "$BIN_DIR/Folio" "$APP_DIR/Contents/MacOS/Folio"
chmod +x "$APP_DIR/Contents/MacOS/Folio"
cp -f "$DIR/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
if [[ -d "$DIR/Resources/AppIcon.icon" ]]; then
    xcrun actool "$DIR/Resources/AppIcon.icon" \
        --compile "$APP_DIR/Contents/Resources" \
        --app-icon AppIcon \
        --include-all-app-icons \
        --enable-on-demand-resources NO \
        --development-region en \
        --target-device mac \
        --platform macosx \
        --minimum-deployment-target 15.0 \
        --output-partial-info-plist "$DIR/build/assetcatalog_info.plist" >/dev/null
fi
printf "APPLFolo" > "$APP_DIR/Contents/PkgInfo"

echo "==> [4/4] Ad-hoc signing $APP_DIR..."
codesign --force --deep --sign - "$APP_DIR"
touch "$APP_DIR"
echo "==> Built: $APP_DIR"

if [[ "$RUN_APP" == true ]]; then
    if [[ -n "$TARGET_FILE" ]]; then
        open -a "$APP_DIR" "$TARGET_FILE"
    else
        open "$APP_DIR"
    fi
fi

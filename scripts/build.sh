#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="QAs"
EXEC_NAME="QAs"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"

INSTALL=false
UNIVERSAL=false
MAKE_ZIP=false
RUN_CHECK=true
LAUNCH=false

for arg in "$@"; do
  case "$arg" in
    --install)   INSTALL=true ;;
    --universal) UNIVERSAL=true ;;
    --zip)       MAKE_ZIP=true ;;
    --no-check)  RUN_CHECK=false ;;
    --launch)    LAUNCH=true ;;
    -h|--help)
      cat <<'EOF'
Usage: ./scripts/build.sh [options]

Options:
  --install     Install built .app into ~/Applications
  --universal   Build Universal Binary (arm64 + x86_64)
  --zip         Create dist/QAs-macOS.zip for GitHub Releases
  --launch      Restart and open the installed/built app after build
  --no-check    Skip --check self-test
EOF
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 1
      ;;
  esac
done

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
cp "$ROOT_DIR/Resources/MenuBarIcon.png" "$APP_BUNDLE/Contents/Resources/MenuBarIcon.png"
cp "$ROOT_DIR/Resources/MenuBarIcon@2x.png" "$APP_BUNDLE/Contents/Resources/MenuBarIcon@2x.png"

echo "==> Compiling $EXEC_NAME..."
if $UNIVERSAL; then
  swiftc -O -target arm64-apple-macos14.0 "$ROOT_DIR/main.swift" -o "$DIST_DIR/${EXEC_NAME}_arm64"
  swiftc -O -target x86_64-apple-macos14.0 "$ROOT_DIR/main.swift" -o "$DIST_DIR/${EXEC_NAME}_x86_64"
  lipo -create -output "$APP_BUNDLE/Contents/MacOS/$EXEC_NAME" \
    "$DIST_DIR/${EXEC_NAME}_arm64" "$DIST_DIR/${EXEC_NAME}_x86_64"
  rm -f "$DIST_DIR/${EXEC_NAME}_arm64" "$DIST_DIR/${EXEC_NAME}_x86_64"
else
  swiftc -O "$ROOT_DIR/main.swift" -o "$APP_BUNDLE/Contents/MacOS/$EXEC_NAME"
fi

# Ad-hoc sign so macOS Gatekeeper / local execution stays consistent
codesign --force --deep --sign - "$APP_BUNDLE" >/dev/null 2>&1 || true

if $RUN_CHECK; then
  echo "==> Running self-check (--check)..."
  "$APP_BUNDLE/Contents/MacOS/$EXEC_NAME" --check
fi

TARGET_APP="$APP_BUNDLE"

if $INSTALL; then
  echo "==> Installing to $HOME/Applications/$APP_NAME.app..."
  osascript -e "tell application \"$APP_NAME\" to quit" >/dev/null 2>&1 || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    pgrep -x "$EXEC_NAME" >/dev/null 2>&1 || break
    sleep 0.2
  done
  pkill -TERM -x "$EXEC_NAME" 2>/dev/null || true
  sleep 0.3
  mkdir -p "$HOME/Applications"
  rm -rf "$HOME/Applications/$APP_NAME.app"
  cp -R "$APP_BUNDLE" "$HOME/Applications/$APP_NAME.app"
  touch "$HOME/Applications/$APP_NAME.app"
  TARGET_APP="$HOME/Applications/$APP_NAME.app"
fi

if $MAKE_ZIP; then
  ZIP_PATH="$DIST_DIR/QAs-macOS.zip"
  rm -f "$ZIP_PATH"
  echo "==> Packaging $ZIP_PATH..."
  ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"
  echo "    Created: $ZIP_PATH"
fi

if $LAUNCH; then
  echo "==> Launching $TARGET_APP..."
  open "$TARGET_APP"
fi

echo "==> Done: $TARGET_APP"

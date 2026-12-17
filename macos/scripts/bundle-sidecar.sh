#!/bin/sh
# Copyright (c) Freelens Authors. All rights reserved.
# Licensed under MIT License. See LICENSE in root directory for more information.
#
# Prepares the sidecar, the headless Electron main process, that the Freelens
# target copies into the app, with its "Copy Sidecar" build phase, as
#
#   Contents/Resources/sidecar/Freelens Sidecar.app
#
# Run it after `pnpm build` and `node freelens/node_modules/electron/install.js`
# (macos/scripts/smoke.sh does both), and before `xcodebuild`: the build phase
# is a plain copy of macos/sidecar/Freelens Sidecar.app, because the
# Xcode script sandbox can neither run pnpm nor create a bundle. macos/sidecar
# is a tracked folder that holds only a .gitignore, so that the build phase
# always has a folder to copy; the app then has no sidecar until this script ran.
#
# The sidecar is a copy of Electron.app whose Resources/app holds freelens/static
# (entry static/build/sidecar.js) and the production node_modules, and whose
# Resources/<arch> (this machine's) holds kubectl, helm and freelens-k8s-proxy. pnpm runs only to
# deploy the production dependencies, when pnpm-lock.yaml changed: put pnpm and
# Node 24 on PATH or set PNPM.

set -eu

PATH="$PATH:$HOME/.local/share/mise/shims:/opt/homebrew/bin:/usr/local/bin"

SRCROOT="$(cd "$(dirname "$0")/.." && pwd)"
PREPARED="$SRCROOT/sidecar/Freelens Sidecar.app"

fail() {
  echo "error: bundle-sidecar: $1" >&2
  exit 1
}

REPO="$(cd "$SRCROOT/.." && pwd)"
FREELENS="$REPO/freelens"
BUILD="$FREELENS/static/build"
ELECTRON_APP="$FREELENS/node_modules/electron/dist/Electron.app"
TEMP="$SRCROOT/.build/sidecar-work"
DEPLOY="$TEMP/deploy"
DEST="$PREPARED"
RESOURCES="$(dirname "$DEST")"
STAMP_FILE="$SRCROOT/.build/sidecar-stamp"

[ -f "$BUILD/sidecar.js" ] || fail "freelens/static/build/sidecar.js is missing (run pnpm build)"
[ -d "$ELECTRON_APP" ] || fail "the Electron binary is missing (run node freelens/node_modules/electron/install.js)"

LOCK_SUM="$(shasum "$REPO/pnpm-lock.yaml" "$FREELENS/package.json" | shasum | cut -d' ' -f1)"

# Production dependencies, deployed once per lockfile.
if [ "$(cat "$DEPLOY/.lock-sum" 2>/dev/null || true)" != "$LOCK_SUM" ]; then
  PNPM="${PNPM:-pnpm}"
  command -v "$PNPM" >/dev/null 2>&1 || fail "pnpm is not on PATH, and the production dependencies are not deployed"
  rm -rf "$DEPLOY"
  mkdir -p "$TEMP"
  (cd "$REPO" && "$PNPM" --filter freelens deploy --prod "$DEPLOY") >&2
  echo "$LOCK_SUM" >"$DEPLOY/.lock-sum"
fi

# Skip the copy when nothing changed since the last one.
STAMP="$(
  {
    echo "$LOCK_SUM"
    cat "$ELECTRON_APP/../version"
    find "$BUILD" -type f ! -name '*.map' -exec stat -f '%N %m %z' {} + | sort
    find "$FREELENS/binaries/client/darwin" -type f -exec stat -f '%N %m %z' {} + 2>/dev/null | sort
    shasum "$0"
  } | shasum | cut -d' ' -f1
)"
if [ -d "$DEST" ] && [ "$(cat "$STAMP_FILE" 2>/dev/null || true)" = "$STAMP" ]; then
  echo "bundle-sidecar: up to date"
  exit 0
fi

STAGE="$TEMP/stage/Freelens Sidecar.app"
rm -rf "$TEMP/stage"
mkdir -p "$TEMP/stage"
ditto "$ELECTRON_APP" "$STAGE"

APP="$STAGE/Contents/Resources/app"
mkdir -p "$APP"
VERSION="$(sed -n 's/.*"version": *"\([^"]*\)".*/\1/p' "$FREELENS/package.json" | head -n 1)"
cat >"$APP/package.json" <<EOF
{
  "name": "freelens-sidecar",
  "version": "$VERSION",
  "type": "module",
  "main": "static/build/sidecar.js"
}
EOF

# static/ holds the build output; the maps are only useful when debugging.
ditto "$FREELENS/static" "$APP/static"
find "$APP/static" -name '*.map' -delete
ditto "$DEPLOY/node_modules" "$APP/node_modules"

# The workspace packages are inlined into the bundle and never required at run time.
rm -rf "$APP/node_modules/@freelensapp" "$APP/node_modules/.pnpm"/@freelensapp+*
# Native modules load the prebuild of this machine only; the others are dead weight,
# and the unsigned ones are not signed with the rest of the app.
case "$(uname -m)" in
  arm64) PLATFORM_ARCH=darwin-arm64 ;;
  *) PLATFORM_ARCH=darwin-x64 ;;
esac
find "$APP/node_modules" -type d -name prebuilds | while read -r prebuilds; do
  find "$prebuilds" -mindepth 1 -maxdepth 1 ! -name "$PLATFORM_ARCH" -exec rm -rf {} +
done
# Dangling links, left by what was removed above.
find -L "$APP/node_modules" -type l -exec rm -f {} + 2>/dev/null || true

# The binaries of this machine only, for the same reason.
BINARY_ARCH="${PLATFORM_ARCH#darwin-}"
if [ -d "$FREELENS/binaries/client/darwin/$BINARY_ARCH" ]; then
  mkdir -p "$STAGE/Contents/Resources/$BINARY_ARCH"
  cp "$FREELENS/binaries/client/darwin/$BINARY_ARCH"/* "$STAGE/Contents/Resources/$BINARY_ARCH/"
fi

# A background application with an identity of its own.
PLIST="$STAGE/Contents/Info.plist"
PLIST_BUDDY=/usr/libexec/PlistBuddy
"$PLIST_BUDDY" -c 'Set :CFBundleName Freelens Sidecar' "$PLIST"
"$PLIST_BUDDY" -c 'Set :CFBundleDisplayName Freelens Sidecar' "$PLIST"
"$PLIST_BUDDY" -c 'Set :CFBundleIdentifier app.freelens.macos.sidecar' "$PLIST"
"$PLIST_BUDDY" -c 'Delete :LSUIElement' "$PLIST" 2>/dev/null || true
"$PLIST_BUDDY" -c 'Add :LSUIElement bool true' "$PLIST"

# Changing the bundle breaks the seal of the Electron signature.
codesign --force --deep --sign - "$STAGE" >&2

mkdir -p "$RESOURCES"
rm -rf "$DEST"
mv "$STAGE" "$DEST"
echo "$STAMP" >"$STAMP_FILE"
echo "bundle-sidecar: prepared $DEST"

#!/bin/sh
# Copyright (c) Freelens Authors. All rights reserved.
# Licensed under MIT License. See LICENSE in root directory for more information.
#
# Puts the sidecar, the headless Electron main process, into the app as
#
#   Contents/Resources/sidecar/Freelens Sidecar.app
#
# Two modes, because the build phase of the Freelens target runs in the Xcode
# script sandbox, which can neither run pnpm nor read the whole repository:
#
#   bundle-sidecar.sh prepare   Outside Xcode, after `pnpm build` and
#                               `node freelens/node_modules/electron/install.js`
#                               (macos/scripts/smoke.sh does both). Builds
#                               macos/.build/sidecar/Freelens Sidecar.tar: a copy
#                               of Electron.app whose Resources/app holds
#                               freelens/static (entry static/build/sidecar.js)
#                               and the production node_modules, and whose
#                               Resources/<arch> holds kubectl, helm and
#                               freelens-k8s-proxy. pnpm runs only to deploy the
#                               production dependencies, when pnpm-lock.yaml
#                               changed: put pnpm and Node 24 on PATH or set PNPM.
#   bundle-sidecar.sh           The build phase. Copies the prepared sidecar into
#                               the app. Without one it warns and leaves the
#                               sidecar out, unless FREELENS_REQUIRE_SIDECAR=1,
#                               which makes it fail.

set -eu

PATH="$HOME/.local/share/mise/shims:/opt/homebrew/bin:/usr/local/bin:$PATH"

SRCROOT="${SRCROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
PREPARED="$SRCROOT/.build/sidecar/Freelens Sidecar.app"
# The Xcode script sandbox lets the phase read a declared file, not a declared
# directory, so the phase takes the prepared sidecar as one archive.
ARCHIVE="$SRCROOT/.build/sidecar/Freelens Sidecar.tar"

skip() {
  if [ "${FREELENS_REQUIRE_SIDECAR:-0}" = 1 ]; then
    echo "error: bundle-sidecar: $1" >&2
    exit 1
  fi
  echo "warning: bundle-sidecar: $1; the app has no sidecar" >&2
  exit 0
}

if [ "${1:-}" != prepare ]; then
  [ -f "$ARCHIVE" ] || skip "$ARCHIVE is missing (run macos/scripts/bundle-sidecar.sh prepare)"
  RESOURCES="${TARGET_BUILD_DIR:?}/${UNLOCALIZED_RESOURCES_FOLDER_PATH:?}"
  rm -rf "$RESOURCES/sidecar"
  mkdir -p "$RESOURCES/sidecar"
  tar -xf "$ARCHIVE" -C "$RESOURCES/sidecar"
  echo "bundle-sidecar: $RESOURCES/sidecar/Freelens Sidecar.app"
  exit 0
fi

REPO="$(cd "$SRCROOT/.." && pwd)"
FREELENS="$REPO/freelens"
BUILD="$FREELENS/static/build"
ELECTRON_APP="$FREELENS/node_modules/electron/dist/Electron.app"
TEMP="$SRCROOT/.build/sidecar-work"
DEPLOY="$TEMP/deploy"
DEST="$PREPARED"
RESOURCES="$(dirname "$DEST")"

[ -f "$BUILD/sidecar.js" ] || skip "freelens/static/build/sidecar.js is missing (run pnpm build)"
[ -d "$ELECTRON_APP" ] || skip "the Electron binary is missing (run node freelens/node_modules/electron/install.js)"

LOCK_SUM="$(shasum "$REPO/pnpm-lock.yaml" "$FREELENS/package.json" | shasum | cut -d' ' -f1)"

# Production dependencies, deployed once per lockfile.
if [ "$(cat "$DEPLOY/.lock-sum" 2>/dev/null || true)" != "$LOCK_SUM" ]; then
  PNPM="${PNPM:-pnpm}"
  command -v "$PNPM" >/dev/null 2>&1 || skip "pnpm is not on PATH, and the production dependencies are not deployed"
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
if [ -f "$ARCHIVE" ] && [ "$(cat "$RESOURCES/stamp" 2>/dev/null || true)" = "$STAMP" ]; then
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
# node-pty loads the prebuild of this platform only.
for prebuilds in "$APP"/node_modules/.pnpm/node-pty@*/node_modules/node-pty/prebuilds; do
  [ -d "$prebuilds" ] || continue
  find "$prebuilds" -mindepth 1 -maxdepth 1 ! -name 'darwin-*' -exec rm -rf {} +
done
# Dangling links, left by what was removed above.
find -L "$APP/node_modules" -type l -exec rm -f {} + 2>/dev/null || true

for arch in arm64 x64; do
  if [ -d "$FREELENS/binaries/client/darwin/$arch" ]; then
    mkdir -p "$STAGE/Contents/Resources/$arch"
    cp "$FREELENS/binaries/client/darwin/$arch"/* "$STAGE/Contents/Resources/$arch/"
  fi
done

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
tar -cf "$ARCHIVE" -C "$RESOURCES" "Freelens Sidecar.app"
echo "$STAMP" >"$RESOURCES/stamp"
echo "bundle-sidecar: prepared $DEST"

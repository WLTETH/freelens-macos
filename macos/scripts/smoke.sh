#!/bin/sh
# Copyright (c) Freelens Authors. All rights reserved.
# Licensed under MIT License. See LICENSE in root directory for more information.
#
# End-to-end smoke test of the native app with its sidecar:
#
#   1. builds the sidecar (`pnpm build`, bundle-sidecar.sh) and the app, which
#      copies the sidecar into itself;
#   2. checks the bundle at Contents/Resources/sidecar/Freelens Sidecar.app;
#   3. starts the app and sees that it stays up;
#   4. starts the real sidecar through SidecarProcess (SidecarSmokeTests): it
#      reads the handshake, answers one request on the control channel, accepts
#      the pinned proxy certificate over real TLS and refuses another one;
#   5. kills the process that started the sidecar with SIGKILL and waits for the
#      sidecar to exit.
#
# It needs pnpm and Node 24 on PATH (or PNPM), and Xcode. Scratch files go to a
# temporary directory that the script removes.

set -eu

PATH="$PATH:$HOME/.local/share/mise/shims:/opt/homebrew/bin:/usr/local/bin"

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PNPM="${PNPM:-pnpm}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/freelens-smoke.XXXXXX")"
PIDS=""

cleanup() {
  for pid in $PIDS; do
    kill -9 "$pid" 2>/dev/null || true
  done
  rm -rf "$WORK"
}
trap cleanup EXIT INT TERM

step() {
  echo "smoke: $*"
}

fail() {
  echo "smoke: FAILED: $*" >&2
  exit 1
}

command -v "$PNPM" >/dev/null 2>&1 || fail "pnpm is not on PATH (needs pnpm and Node 24, or set PNPM)"

step "build the sidecar"
(cd "$ROOT" && "$PNPM" build) >"$WORK/pnpm-build.log" 2>&1 || {
  tail -30 "$WORK/pnpm-build.log" >&2
  fail "pnpm build"
}
if [ ! -f "$ROOT/freelens/node_modules/electron/path.txt" ]; then
  (cd "$ROOT/freelens" && node node_modules/electron/install.js) || fail "the Electron binary did not install"
fi
"$ROOT/macos/scripts/bundle-sidecar.sh" || fail "bundle-sidecar.sh"

step "build the app"
xcodebuild -project "$ROOT/macos/Freelens.xcodeproj" -scheme Freelens \
  -derivedDataPath "$WORK/derived" build >"$WORK/xcodebuild.log" 2>&1 || {
    grep -E "error:" "$WORK/xcodebuild.log" | head -20 >&2
    fail "xcodebuild build"
  }

APP="$WORK/derived/Build/Products/Debug/Freelens.app"
SIDECAR="$APP/Contents/Resources/sidecar/Freelens Sidecar.app"
[ -x "$SIDECAR/Contents/MacOS/Electron" ] || fail "no sidecar at $SIDECAR"
[ -f "$SIDECAR/Contents/Resources/app/static/build/sidecar.js" ] || fail "the sidecar has no sidecar.js"
codesign --verify --deep --strict "$APP" || fail "the signature of the app is not valid"
step "the app bundles $SIDECAR"

step "start the app"
# Its own data directory keeps the app away from the settings of an installed Freelens.
FREELENS_INTEGRATION_TESTING_DIR="$WORK/app-data" "$APP/Contents/MacOS/Freelens" >/dev/null 2>&1 &
APP_PID=$!
PIDS="$PIDS $APP_PID"
sleep 3
kill -0 "$APP_PID" 2>/dev/null || fail "the app exited within 3 seconds"
kill "$APP_PID"

step "handshake, request channel and certificate pin"
FREELENS_SIDECAR_APP="$SIDECAR" swift test --package-path "$ROOT/macos/Packages/FreelensKit" \
  --filter SidecarSmokeTests >"$WORK/swift-test.log" 2>&1 || {
    tail -40 "$WORK/swift-test.log" >&2
    fail "SidecarSmokeTests"
  }
grep -q "handshakeRequestAndCertificatePin() passed" "$WORK/swift-test.log" || fail "the pin test did not run"

step "the sidecar exits when its parent is killed"
rm -f "$WORK/hold"
FREELENS_SMOKE_HOLD="$WORK/hold" FREELENS_SIDECAR_APP="$SIDECAR" swift test \
  --package-path "$ROOT/macos/Packages/FreelensKit" --filter SidecarSmokeHoldTests >"$WORK/hold.log" 2>&1 &
HOLD_PID=$!
PIDS="$PIDS $HOLD_PID"

for _ in $(seq 1 240); do
  [ -s "$WORK/hold" ] && break
  sleep 0.5
done
[ -s "$WORK/hold" ] || {
  tail -30 "$WORK/hold.log" >&2
  fail "the sidecar did not start"
}

SIDECAR_PID="$(tr -d '[:space:]' <"$WORK/hold")"
PARENT_PID="$(ps -o ppid= -p "$SIDECAR_PID" | tr -d '[:space:]')"
PIDS="$PIDS $SIDECAR_PID"
[ -n "$PARENT_PID" ] && [ "$PARENT_PID" -gt 1 ] || fail "no parent for sidecar $SIDECAR_PID"
step "kill -9 $PARENT_PID, the parent of sidecar $SIDECAR_PID"
kill -9 "$PARENT_PID"

for _ in $(seq 1 40); do
  kill -0 "$SIDECAR_PID" 2>/dev/null || break
  sleep 0.5
done
if kill -0 "$SIDECAR_PID" 2>/dev/null; then
  fail "the sidecar $SIDECAR_PID still runs 20 seconds after its parent was killed"
fi

step "passed"

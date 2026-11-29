#!/usr/bin/env bash
# Stop the lane daemon and guard (any supported OS).
set -u

DEST="${OUC_WARP_DEST:-$HOME/.local/share/opencode-unlimited-warp}"
RUN="$DEST/run"

# shellcheck source=platform.sh
. "$DEST/scripts/platform.sh" 2>/dev/null || . "$(dirname "$0")/platform.sh"
: "${OUC_BIN_NAME:=warp-minimal}"

BIN="${OUC_WARP_BIN:-$DEST/bin/$OUC_BIN_NAME}"

if [ -f "$RUN/warp-minimal.pid" ]; then
  kill "$(cat "$RUN/warp-minimal.pid")" 2>/dev/null || true
fi
pkill -f "$DEST/scripts/warp-guard.sh" 2>/dev/null || true
pkill -f "$BIN -config $DEST/config.json" 2>/dev/null || true
pkill -f "$BIN -config" 2>/dev/null || true
# last resort: only processes whose cmdline points at this DEST
for p in $(pgrep -f "$DEST/bin/$OUC_BIN_NAME" 2>/dev/null); do
  kill "$p" 2>/dev/null || true
done
sleep 1
rm -f "$RUN/warp-minimal.pid" "$RUN/guard.pid" 2>/dev/null || true
echo "[ok] stopped"

#!/usr/bin/env bash
# Manual identity rotation: recycle the WARP exit pool and show the new egress.
set -u

DEST="${OUC_WARP_DEST:-$HOME/.local/share/opencode-unlimited-warp}"
PROXY="${OUC_WARP_PROXY:-http://127.0.0.1:8789}"

# shellcheck source=platform.sh
. "$DEST/scripts/platform.sh" 2>/dev/null || . "$(dirname "$0")/platform.sh"

egress() {
  curl -sS --noproxy "" -m 15 -x "$PROXY" https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null \
    | grep '^ip=' | cut -d= -f2
}

BEFORE="$(egress)"
echo "old egress: ${BEFORE:-?}"

if ! ouc_backend_recycle "$DEST" "$PROXY"; then
  echo "[x] recycle failed — is the lane running?" >&2
  exit 1
fi
# usque recycle is stop+start; give the daemon a moment before polling.
sleep 2
echo "-- rotating WARP exits --"

AFTER=""
for _ in $(seq 1 25); do
  sleep 1
  AFTER="$(egress)"
  if [ -n "$AFTER" ] && [ "$AFTER" != "$BEFORE" ]; then
    break
  fi
done

echo "new egress: ${AFTER:-?}"
if [ -n "$AFTER" ] && [ "$AFTER" != "$BEFORE" ]; then
  echo "== fresh WARP /64 — message dobara bhejo =="
  exit 0
fi
echo "== same block aaya — phir se chalao (Cloudflare pool shared hai) =="
exit 1

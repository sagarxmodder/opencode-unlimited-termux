#!/usr/bin/env bash
# Check GitHub for a newer warp-minimal release and upgrade safely.
set -u

DEST="${OUC_WARP_DEST:-$HOME/.local/share/opencode-unlimited-warp}"
SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG_DIR="${OUC_PKG_DIR:-$(cd "$SELF_DIR/.." && pwd)}"
# shellcheck source=platform.sh
. "$DEST/scripts/platform.sh" 2>/dev/null || . "$(dirname "$0")/platform.sh"
BIN="${OUC_WARP_BIN:-$DEST/bin/$OUC_BIN_NAME}"
REPO="$OUC_BACKEND_REPO"
API="https://api.github.com/repos/$REPO/releases/latest"

if [ -t 1 ]; then
  CG=$'\033[38;5;46m'; CY=$'\033[38;5;226m'; CR=$'\033[38;5;203m'; CD=$'\033[2m'; C0=$'\033[0m'
else
  CG=""; CY=""; CR=""; CD=""; C0=""
fi
ok()   { printf '        %s✓%s %s\n' "$CG" "$C0" "$*"; }
warn() { printf '        %s!%s %s\n' "$CY" "$C0" "$*"; }
bad()  { printf '        %s✗%s %s\n' "$CR" "$C0" "$*"; }

CHECK_ONLY=0
[ "${1:-}" = "--check" ] && CHECK_ONLY=1

printf '\n   %sCHECK UPDATES%s  %s·  %s%s\n\n' "$CD" "$C0" "$CD" "$OUC_BIN_NAME" "$C0"

CURRENT="$(ouc_bin_version "$BIN")"
[ -n "$CURRENT" ] || CURRENT="unknown"

LATEST="$(curl -fsSL --noproxy '*' -m 20 -H 'User-Agent: opencode-unlimited' "$API" 2>/dev/null \
  | python3 -c 'import json,sys;print(json.load(sys.stdin).get("tag_name",""))' 2>/dev/null)"
if [ -z "$LATEST" ]; then
  bad "GitHub release check fail (network/rate limit)"
  exit 1
fi

ok "installed: ${CURRENT}"
ok "latest:    ${LATEST}"

if [ "$CURRENT" = "$LATEST" ]; then
  ok "already latest"
  exit 0
fi

HIGHER="$(printf '%s\n%s\n' "$CURRENT" "$LATEST" | sort -V 2>/dev/null | tail -n1)"
if [ "$HIGHER" = "$CURRENT" ] && [ "$CURRENT" != "unknown" ]; then
  ok "installed version is newer — nothing to do"
  exit 0
fi

if [ "$CHECK_ONLY" = 1 ]; then
  warn "update available: $CURRENT → $LATEST"
  exit 0
fi

TMP="$(mktemp -d "${TMPDIR:-/data/data/com.termux/files/usr/tmp}/warp-upgrade.XXXXXX")" || exit 1
trap 'rm -rf "$TMP"' EXIT

case "$OUC_WARP_BACKEND" in
  usque) VER_NOV="${LATEST#v}" ;;
  *)     VER_NOV="$LATEST" ;;
esac
ASSET="${OUC_BIN_NAME%.exe}_${VER_NOV}_${OUC_OS}_${OUC_ARCH}"
EXT="$(ouc_archive_ext)"
URL="https://github.com/$REPO/releases/download/$LATEST/${ASSET}.${EXT}"
SUMURL="https://github.com/$REPO/releases/download/$LATEST/checksums.txt"

printf '        %s…%s downloading %s ' "$CD" "$C0" "$LATEST"
if ! curl -fsSL --noproxy '*' -m 180 "$URL" -o "$TMP/wm.$EXT"; then
  printf '\n'; bad "download fail: $URL"; exit 1
fi
printf 'ok\n'

if curl -fsSL --noproxy '*' -m 60 "$SUMURL" -o "$TMP/checksums.txt" 2>/dev/null; then
  EXPECT="$(awk -v a="${ASSET}.${EXT}" 'index($2, a) {print $1; exit}' "$TMP/checksums.txt")"
  ACTUAL="$(ouc_sha256 "$TMP/wm.$EXT")"
  if [ -n "$EXPECT" ] && [ "$EXPECT" = "$ACTUAL" ]; then
    ok "checksum verified"
  else
    bad "checksum mismatch — abort"
    exit 1
  fi
else
  warn "checksums.txt nahi mila — checksum skip"
fi

if [ "$EXT" = zip ]; then
  unzip -q "$TMP/wm.zip" -d "$TMP/x" || { bad "extract fail"; exit 1; }
else
  mkdir -p "$TMP/x"
  tar -xzf "$TMP/wm.tar.gz" -C "$TMP/x" || { bad "extract fail"; exit 1; }
fi
NEW="$(find "$TMP/x" -type f -name "$OUC_BIN_NAME" | head -n1)"
[ -n "$NEW" ] || { bad "binary archive mein nahi mila"; exit 1; }

BACKUP="$DEST/bin/${OUC_BIN_NAME}.bak.$(date +%Y%m%d-%H%M%S)"
cp "$BIN" "$BACKUP" 2>/dev/null || true

bash "$DEST/scripts/warp-stop.sh" >/dev/null 2>&1 || true
cp "$NEW" "$BIN" && chmod 700 "$BIN" || { bad "replace fail"; exit 1; }
ouc_sha256 "$BIN" > "$DEST/bin/${OUC_BIN_NAME}.sha256" 2>/dev/null || true

printf '        %s…%s starting upgraded daemon ' "$CD" "$C0"
if ! bash "$DEST/scripts/warp-start.sh" >/dev/null 2>&1; then
  printf '\n'
  bad "upgraded binary start fail — rollback"
  cp "$BACKUP" "$BIN" 2>/dev/null
  chmod 700 "$BIN" 2>/dev/null
  bash "$DEST/scripts/warp-start.sh" >/dev/null 2>&1 || true
  exit 1
fi
printf 'ok\n'

TRACE="$(curl -sS --noproxy "" -m 15 -x "http://127.0.0.1:8789" https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null)"
if printf '%s\n' "$TRACE" | grep -q '^warp=on$'; then
  ok "upgraded to $LATEST · warp=on"
else
  warn "binary upgraded but egress trace unexpected"
fi

# keep the /sdcard distribution copy in sync when writable
if [ -d "$PKG_DIR/bin" ]; then
  if cp "$BIN" "$PKG_DIR/bin/$OUC_BIN_NAME" 2>/dev/null; then
    (cd "$PKG_DIR" && sha256sum "bin/$OUC_BIN_NAME" > "bin/${OUC_BIN_NAME}.sha256") 2>/dev/null || true
    ok "package copy updated"
  fi
fi

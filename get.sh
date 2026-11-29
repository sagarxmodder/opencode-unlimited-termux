#!/usr/bin/env bash
# opencode-unlimited lane — one-line bootstrap
#
#   curl -fsSL https://raw.githubusercontent.com/sagarxmodder/opencode-unlimited-termux/main/get.sh | bash
#
# Termux/Android, Linux and macOS: downloads the repo tarball (scripts +
# warp-minimal + plugin) and runs install-warp-lane.sh from it. No git,
# no root, no systemd.
#
# Windows: use PowerShell instead —
#   irm https://raw.githubusercontent.com/sagarxmodder/opencode-unlimited-termux/main/get.ps1 | iex
set -u

REPO="${OUC_REPO:-sagarxmodder/opencode-unlimited-termux}"
BRANCH="${OUC_BRANCH:-main}"
TMPBASE="${TMPDIR:-${PREFIX:-/tmp}/tmp}"
TMP="$TMPBASE/ouc-lane.$$"
URL="https://codeload.github.com/$REPO/tar.gz/refs/heads/$BRANCH"

say() { printf '  %s\n' "$*"; }
die() { printf '  ✗ %s\n' "$*" >&2; exit 1; }

case "$(uname -s 2>/dev/null)" in
  MINGW*|MSYS*|CYGWIN*|Windows_NT)
    say "Windows detected — PowerShell installer use karo:"
    say "  irm https://raw.githubusercontent.com/$REPO/$BRANCH/get.ps1 | iex"
    exit 0
    ;;
esac

SYSTEMD=0
for arg in "$@"; do
  case "$arg" in
    --systemd) SYSTEMD=1 ;;
  esac
done

command -v curl >/dev/null 2>&1 || die "curl chahiye"
command -v tar  >/dev/null 2>&1 || die "tar chahiye"

mkdir -p "$TMP" || die "cannot create $TMP"
say "fetching $REPO@$BRANCH"
if ! curl -fsSL "$URL" | tar -xz -C "$TMP" --strip-components=1; then
  rm -rf "$TMP"
  die "download failed (network/Codeload) — retry, ya: git clone https://github.com/$REPO"
fi

if [ "$SYSTEMD" = 1 ] && [ -f "$TMP/install.sh" ]; then
  say "legacy systemd/TUN installer (--systemd)"
  command -v sudo >/dev/null 2>&1 || say "note: sudo not found; installer will stay in user scope"
  exec bash "$TMP/install.sh" "$@"
fi

[ -f "$TMP/install-warp-lane.sh" ] || { rm -rf "$TMP"; die "installer not found in tarball"; }
[ -x "$TMP/bin/warp-minimal" ] || chmod 700 "$TMP/bin/warp-minimal" 2>/dev/null || true

exec bash "$TMP/install-warp-lane.sh" "$@"

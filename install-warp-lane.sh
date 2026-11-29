#!/data/data/com.termux/files/usr/bin/bash
# opencode-unlimited warp lane — Termux installer
#
# Installs a no-root, no-systemd, no-TUN lane:
#   opencode -> localhost HTTP proxy -> warp-minimal (Cloudflare WARP MASQUE)
#
# Files stay on /sdcard as the distribution copy; runtime lives in
# ~/.local/share/opencode-unlimited-warp.
set -u

SRC="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
DEST="${OUC_WARP_DEST:-$HOME/.local/share/opencode-unlimited-warp}"
PROXY="http://127.0.0.1:8789"
NO_OPENCODE=0

for arg in "$@"; do
  case "$arg" in
    --no-opencode) NO_OPENCODE=1 ;;
    -h|--help)
      printf '\n  opencode unlimited · warp lane installer\n\n'
      printf '  usage: bash install-warp-lane.sh [--no-opencode]\n\n'
      printf '    --no-opencode   lane install karo, opencode install skip\n'
      printf '    -h, --help      yeh help\n\n'
      exit 0 ;;
  esac
done

if [ -t 1 ]; then
  C0=$'\033[0m'; CB=$'\033[1m'; CD=$'\033[2m'
  CC=$'\033[38;5;51m'; CG=$'\033[38;5;46m'; CY=$'\033[38;5;226m'
  CR=$'\033[38;5;203m'; CGY=$'\033[38;5;245m'
else
  C0=""; CB=""; CD=""; CC=""; CG=""; CY=""; CR=""; CGY=""
fi

STEP=0
START_TS=$(date +%s 2>/dev/null || echo 0)
section() {
  STEP=$((STEP + 1))
  local dots="" i
  for i in 1 2 3 4 5 6; do
    if [ "$i" -le "$STEP" ]; then dots="${dots}● "; else dots="${dots}○ "; fi
  done
  printf '\n  %s%s%s  %s%s[%d/6]%s %s%s%s\n' "$CC" "$dots" "$C0" "$CD" "$CY" "$STEP" "$C0" "$CB" "$*" "$C0"
}
ok()   { printf '    %s✓%s %s\n' "$CG" "$C0" "$*"; }
warn() { printf '    %s!%s %s\n' "$CY" "$C0" "$*"; }
bad()  { printf '    %s✗%s %s\n' "$CR" "$C0" "$*"; }
say()  { printf '    %s%s%s\n' "$CGY" "$*" "$C0"; }
die()  { bad "$*"; printf '\n'; exit 1; }

banner() {
  printf '\n'
  printf '  %s╭────────────────────────────────────────────────────────────╮%s\n' "$CC" "$C0"
  printf '    %sOPENCODE UNLIMITED%s  %s·  WARP LANE%s
' "$CB" "$C0" "$CGY" "$C0"
  printf '    Termux · no-root · no-systemd                 %s@ItzSagarOp%s
' "$CD" "$C0"
  printf '  %s╰────────────────────────────────────────────────────────────╯%s\n' "$CC" "$C0"
  printf '    %sinstall plan%s  %s1 env · 2 opencode · 3 files · 4 tunnel · 5 launcher · 6 plugin%s\n' "$CB" "$C0" "$CD" "$C0"
}

banner

# ---------------------------------------------------------------- 1. env
section "Environment"
ARCH="$(uname -m 2>/dev/null || echo unknown)"
WARP_OK=1
case "$ARCH" in
  aarch64|arm64)
    ok "architecture: $ARCH (native warp-minimal)" ;;
  x86_64|amd64)
    WARP_OK=0
    PROXY=""
    warn "architecture: $ARCH — bundled warp-minimal is arm64-only"
    warn "WARP tunnel skipped: lane runs direct (failover + context guard still active)" ;;
  *)
    die "unsupported architecture: $ARCH (arm64 ya x86_64 chahiye)" ;;
esac

if [ -n "${PREFIX:-}" ]; then
  case "$PREFIX" in
    *com.termux*) ok "Termux prefix: $PREFIX" ;;
    *) warn "non-Termux prefix: $PREFIX" ;;
  esac
else
  warn "PREFIX not set — Termux ke bahar ho?"
fi

command -v python3 >/dev/null 2>&1 || die "python3 chahiye: pkg install python"
command -v curl    >/dev/null 2>&1 || die "curl chahiye: pkg install curl"
ok "python3 + curl present"

if [ "$WARP_OK" = 1 ]; then
if ! command -v proot >/dev/null 2>&1; then
  say "proot install kar raha hoon..."
  if command -v pkg >/dev/null 2>&1; then
    pkg install -y proot >/dev/null 2>&1 || die "proot install fail — 'pkg install proot' chalao"
  else
    die "proot missing — manually install karo"
  fi
fi
ok "proot: $(command -v proot)"
else
  warn "proot skip — WARP tunnel is off on $ARCH"
fi

CERT="${PREFIX:-/data/data/com.termux/files/usr}/etc/tls/cert.pem"
if [ -s "$CERT" ]; then
  ok "CA bundle present"
else
  warn "CA bundle missing — 'pkg install ca-certificates'"
fi

# ---------------------------------------------------------------- 2. opencode
section "opencode"
REAL=""
for c in /data/data/com.termux/files/usr/bin/opencode \
         "${PREFIX:-/data/data/com.termux/files/usr}/bin/opencode" \
         "$HOME/.opencode/bin/opencode"; do
  [ -x "$c" ] && REAL="$c" && break
done

if [ -z "$REAL" ] && [ "$NO_OPENCODE" = 0 ]; then
  warn "opencode install nahi hai — auto-install try kar raha hoon"
  if [ -x "$SRC/scripts/install-opencode.sh" ]; then
    bash "$SRC/scripts/install-opencode.sh" || true
  fi
  for c in /data/data/com.termux/files/usr/bin/opencode \
           "${PREFIX:-/data/data/com.termux/files/usr}/bin/opencode" \
           "$HOME/.opencode/bin/opencode"; do
    [ -x "$c" ] && REAL="$c" && break
  done
fi

if [ -z "$REAL" ]; then
  warn "opencode install nahi hai"
  printf '\n'
  sed 's/^/      /' "$SRC/docs/OPENCODE-INSTALL.md" 2>/dev/null | head -n 30
  printf '\n'
  if [ "$NO_OPENCODE" = 0 ]; then
    die "opencode install fail — docs dekho, ya: bash install-warp-lane.sh --no-opencode"
  fi
  warn "components install ho rahe hain bina opencode ke (--no-opencode)"
else
  ok "opencode: $("$REAL" --version 2>/dev/null | head -n1)  ($REAL)"
fi

# ---------------------------------------------------------------- 3. files
section "Runtime files"
if [ "$WARP_OK" = 1 ]; then
if [ -f "$SRC/bin/warp-minimal.sha256" ]; then
  if CHECK_OUT=$(cd "$SRC" && sha256sum -c bin/warp-minimal.sha256 2>&1); then
    ok "binary checksum verified"
  else
    say "$CHECK_OUT"
    die "warp-minimal checksum mismatch — file corrupt"
  fi
else
  warn "checksum file missing — verify skipped"
fi
else
  warn "warp-minimal checksum skip (no arm64 tunnel on $ARCH)"
fi

mkdir -p "$DEST"/{bin,scripts,etc,logs,run,guard,plugin}
if [ "$WARP_OK" = 1 ]; then
  cp "$SRC/bin/warp-minimal" "$DEST/bin/warp-minimal"
  rm -f "$DEST/.no-warp"
else
  rm -f "$DEST/bin/warp-minimal"
  : > "$DEST/.no-warp"
fi
cp "$SRC/bin/opencode-shim" "$DEST/bin/opencode-shim"
cp "$SRC/scripts/"*.sh "$DEST/scripts/"
[ -f "$SRC/scripts/config-util.py" ] && cp "$SRC/scripts/config-util.py" "$DEST/scripts/"
rm -rf "$DEST/plugin/opencode-warp-retry"
cp -r "$SRC/plugin/opencode-warp-retry" "$DEST/plugin/"
cp "$SRC/uninstall-warp-lane.sh" "$DEST/scripts/uninstall-warp-lane.sh" 2>/dev/null || true
# freecode was retired — purge any leftover runtime copy
[ -d "$DEST/freecode" ] && rm -rf "$DEST/freecode"
chmod 700 "$DEST/bin/opencode-shim" "$DEST/scripts/"*.sh
[ -f "$DEST/bin/warp-minimal" ] && chmod 700 "$DEST/bin/warp-minimal"
cp "$SRC/scripts/oc-ver" "$DEST/scripts/oc-ver" 2>/dev/null && chmod 700 "$DEST/scripts/oc-ver"
chmod 700 "$DEST/scripts/config-util.py" 2>/dev/null || true
ok "runtime → $DEST"

python3 - "$DEST" <<'PY'
import json, os, sys
dest = sys.argv[1]
cfg = {
    "listen": "127.0.0.1:8789",
    "pool_size": 2,
    "stack": "ipv6",
    "log_path": os.path.join(dest, "logs", "warp-minimal.log"),
}
json.dump(cfg, open(os.path.join(dest, "config.json"), "w"), indent=2)
PY

TERMUX_ETC="${PREFIX:-/data/data/com.termux/files/usr}/etc"
if [ -s "$TERMUX_ETC/resolv.conf" ]; then
  cp "$TERMUX_ETC/resolv.conf" "$DEST/etc/resolv.conf"
else
  printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' > "$DEST/etc/resolv.conf"
fi
printf '127.0.0.1 localhost\n' > "$DEST/etc/hosts"
ok "config + DNS files ready"

# ---------------------------------------------------------------- 4. tunnel
section "WARP tunnel"
if [ "$WARP_OK" = 1 ]; then
bash "$DEST/scripts/warp-stop.sh" >/dev/null 2>&1 || true
if ! bash "$DEST/scripts/warp-start.sh"; then
  warn "pehli koshish fail — 3s baad retry"
  sleep 3
  bash "$DEST/scripts/warp-start.sh" || die "WARP tunnel start nahi hua (logs upar)"
fi

TRACE=$(curl -sS -m 15 -x "$PROXY" https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null)
IP=$(printf '%s\n' "$TRACE" | grep '^ip=' | cut -d= -f2)
WARP=$(printf '%s\n' "$TRACE" | grep '^warp=' | cut -d= -f2)
if [ "$WARP" = "on" ]; then
  ok "egress via WARP: $IP"
else
  warn "egress trace unexpected: ${TRACE:-no answer}"
fi
else
  warn "tunnel off ($ARCH) — host network direct, koi proxy env nahi"
  bash "$DEST/scripts/warp-stop.sh" >/dev/null 2>&1 || true
fi

# ---------------------------------------------------------------- 5. launcher
section "Launcher + PATH"
mkdir -p "$HOME/.local/bin"
if [ -f "$HOME/.local/bin/opencode" ] && ! grep -q "opencode-unlimited-warp" "$HOME/.local/bin/opencode" 2>/dev/null; then
  cp "$HOME/.local/bin/opencode" "$HOME/.local/bin/opencode.bak.$(date +%Y%m%d-%H%M%S)"
  warn "old shim backed up"
fi
cp "$DEST/bin/opencode-shim" "$HOME/.local/bin/opencode"
chmod 700 "$HOME/.local/bin/opencode"
ok "opencode → launcher menu"

for name in "opencode-unlimited-hop:$DEST/scripts/warp-hop.sh" \
            "opencode-unlimited-doctor:$DEST/scripts/warp-doctor.sh" \
            "opencode-unlimited-start:$DEST/scripts/warp-start.sh" \
            "opencode-unlimited-stop:$DEST/scripts/warp-stop.sh" \
            "oc-ver:$DEST/scripts/oc-ver" \
            "oc-heal:$DEST/scripts/heal.sh" \
            "oc:$DEST/scripts/menu.sh"; do
  ln -sf "${name#*:}" "$HOME/.local/bin/${name%%:*}"
done
ok "oc · oc-ver · hop · doctor · start · stop"

for rc in "$HOME/.bashrc" "$HOME/.profile"; do
  if ! grep -q "# opencode-unlimited-warp PATH" "$rc" 2>/dev/null; then
    [ -f "$rc" ] && cp "$rc" "$rc.bak.$(date +%Y%m%d-%H%M%S)"
    printf '\n# opencode-unlimited-warp PATH\nexport PATH="$HOME/.local/bin:$PATH"\n' >> "$rc"
    ok "PATH → ${rc/#$HOME/~}"
  else
    ok "PATH already in ${rc/#$HOME/~}"
  fi
done

# ---------------------------------------------------------------- 6. plugin
section "opencode plugin"
CFG_DIR="$HOME/.config/opencode"
find_cfg() {
  for f in "$CFG_DIR/opencode.json" "$CFG_DIR/opencode.jsonc"; do
    [ -f "$f" ] && printf '%s\n' "$f" && return 0
  done
  return 1
}
CFG_TOOL="$SRC/scripts/config-util.py"
[ -f "$CFG_TOOL" ] || CFG_TOOL="$DEST/scripts/config-util.py"
if [ -n "$REAL" ]; then
  VER=$("$REAL" --version 2>/dev/null | head -n1)
  MAJ=$(printf '%s' "$VER" | grep -oE '[0-9]+' | head -n1)
  if [ "${MAJ:-0}" -ge 2 ]; then
    PLUGIN_DIR="$HOME/.config/opencode/plugins/opencode-warp-retry"
    mkdir -p "$PLUGIN_DIR"
    cp -r "$SRC/plugin/opencode-warp-retry/." "$PLUGIN_DIR/"
    CFG="$(find_cfg || true)"
    if [ -n "$CFG" ]; then
      OUT="$(python3 "$CFG_TOOL" v2-add "$CFG" "$PLUGIN_DIR" "$PROXY" 2>&1 || true)"
      case "$OUT" in
        changed*)  ok "v2 retry plugin + config updated ($(basename "$CFG"))" ;;
        unchanged) ok "v2 retry plugin + config already set ($(basename "$CFG"))" ;;
        *)         warn "config update skipped: $OUT" ;;
      esac
    else
      warn "opencode.json/.jsonc nahi mila — plugin copy only"
    fi
  else
    PLUGINS="$HOME/.config/opencode/plugins"
    mkdir -p "$PLUGINS"
    # opencode 1.19.5 imports plugins/<dir>/index.ts but never calls it;
    # a flat .ts file is the only shape that actually runs on v1.
    rm -rf "$PLUGINS/opencode-unlimited-tokens"
    rm -f "$PLUGINS/unlimited-tokens.ts"
    cp "$SRC/plugin/opencode-unlimited-lane/index.ts" "$PLUGINS/opencode-unlimited-lane.ts"
    chmod 600 "$PLUGINS/opencode-unlimited-lane.ts"
    CFG="$(find_cfg || true)"
    if [ -n "$CFG" ]; then
      OUT="$(python3 "$CFG_TOOL" v1-compaction "$CFG" 2>&1 || true)"
      case "$OUT" in
        changed*)  ok "config updated ($(basename "$CFG")): compaction.auto on, v2-only plugins key removed" ;;
        unchanged) ok "config already set ($(basename "$CFG"))" ;;
        *)         warn "config update skipped: $OUT" ;;
      esac
      ok "v1 lane plugin (all-model quota bypass + context guard)"
    else
      warn "opencode.json/.jsonc nahi mila — plugin copy only"
    fi
    say "wall aane par plugin khud WARP rotate karke continue karta hai"
  fi
else
  warn "opencode missing — plugin skipped"
fi

date '+%Y-%m-%d %H:%M:%S' > "$DEST/INSTALLED"

# ---------------------------------------------------------------- ready
NOW_TS=$(date +%s 2>/dev/null || echo 0)
ELAPSED=$(( NOW_TS - START_TS ))
[ "$ELAPSED" -ge 0 ] 2>/dev/null || ELAPSED=0
printf '\n'
printf '  %s╭────────────────────────────────────────────────────────────╮%s\n' "$CG" "$C0"
printf '    %sREADY%s  %s·  warp lane installed%s\n' "$CB" "$C0" "$CG" "$C0"
printf '  %s╰────────────────────────────────────────────────────────────╯%s\n' "$CG" "$C0"
printf '    %s%-10s%s %s\n' "$CGY" "lane" "$C0" "127.0.0.1:8789 · WARP egress"
printf '    %s%-10s%s %s\n' "$CGY" "menu" "$C0" "opencode → 1 · status → 2 · doctor → 5"
printf '    %s%-10s%s %s\n' "$CGY" "run" "$C0" "opencode   ·   opencode run \"...\""
printf '    %s%-10s%s %s\n' "$CGY" "tools" "$C0" "oc · opencode-unlimited-hop · -doctor"
printf '    %s%-10s%s %s\n' "$CGY" "time" "$C0" "${ELAPSED}s"
printf '\n'
printf '    %snote:%s Termux band/reboot hone par pehli opencode run lane khud start karegi.\n' "$CD" "$C0"
printf '\n'

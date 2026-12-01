#!/usr/bin/env bash
# Start the active backend (warp-minimal / usque) + the log guard.
# Android/Termux runs warp-minimal under proot for /etc/resolv.conf; Linux,
# macOS and Windows (Git Bash) run the binary directly. usque ships a native
# android/arm64 build and needs no proot.
set -u

DEST="${OUC_WARP_DEST:-$HOME/.local/share/opencode-unlimited-warp}"
PROXY="${OUC_WARP_PROXY:-http://127.0.0.1:8789}"
RUN="$DEST/run"
LOGS="$DEST/logs"

# shellcheck source=platform.sh
. "$DEST/scripts/platform.sh" 2>/dev/null || . "$(dirname "$0")/platform.sh"
: "${OUC_BIN_NAME:=warp-minimal}"
: "${OUC_RUN_NAME:=${OUC_BIN_NAME%.exe}}"
: "${OUC_USE_PROOT:=0}"

BIN="${OUC_WARP_BIN:-$DEST/bin/$OUC_BIN_NAME}"
CONF="$(ouc_config_path "$DEST")"
mkdir -p "$RUN" "$LOGS" "$DEST/guard" "$DEST/etc"

if [ -t 1 ]; then
  CG=$'\033[38;5;46m'; CY=$'\033[38;5;226m'; CR=$'\033[38;5;203m'; CD=$'\033[2m'; C0=$'\033[0m'
else
  CG=""; CY=""; CR=""; CD=""; C0=""
fi
ok()   { printf '        %s✓%s %s\n' "$CG" "$C0" "$*"; }
warn() { printf '        %s!%s %s\n' "$CY" "$C0" "$*"; }
bad()  { printf '        %s✗%s %s\n' "$CR" "$C0" "$*"; }

if [ -f "$DEST/.no-warp" ]; then
  warn "warp lane backend not installed for this host — tunnel off, lane direct chalta hai"
  exit 0
fi

if [ -n "${OUC_CA:-}" ]; then
  export SSL_CERT_FILE="$OUC_CA"
else
  case "$OUC_OS" in
    android) warn "CA bundle missing: $OUC_CA — run: pkg install ca-certificates" ;;
  esac
fi

# healthy = the backend reports a usable WARP exit (minimal: /health;
# usque: cloudflare trace through the proxy says warp=on).
healthy() {
  ouc_backend_healthy "$PROXY"
}

# alive = something is answering on the port, even with zero exits. Without
# this, a lane stuck at healthy=0 looks dead, start spawns a second copy, and
# that copy dies with "bind: address already in use".
alive() {
  ouc_backend_alive "$PROXY"
}

port="$(ouc_proxy_port "$PROXY")"

if healthy && pgrep -f "$BIN" >/dev/null 2>&1; then
  ok "$OUC_RUN_NAME already running"
else
  if alive || pgrep -f "$BIN" >/dev/null 2>&1; then
    if alive; then
      warn "another instance owns $PROXY — restarting with this lane's config"
    else
      warn "stale $OUC_RUN_NAME process found — restarting"
    fi
    pkill -f "$BIN" 2>/dev/null || true
    k=0
    while alive && [ "$k" -lt 10 ]; do
      sleep 1
      k=$((k + 1))
    done
    if alive; then
      bad "port $port still held after 10s — 'opencode-unlimited-stop' chalao"
      exit 1
    fi
    rm -f "$RUN/$OUC_RUN_NAME.pid"
    sleep 1
  fi

  if [ "$OUC_USE_PROOT" = 1 ]; then
    if ! command -v proot >/dev/null 2>&1; then
      bad "proot missing: pkg install proot"
      exit 1
    fi
  fi
  if [ ! -f "$BIN" ]; then
    bad "binary missing: $BIN"
    exit 1
  fi
  if [ ! -x "$BIN" ]; then
    chmod 700 "$BIN" 2>/dev/null || true
    [ -x "$BIN" ] && ok "fixed execute bit on $OUC_RUN_NAME"
  fi
  if [ ! -x "$BIN" ]; then
    bad "binary not executable (chmod failed): $BIN"
    exit 1
  fi

  if [ "$OUC_WARP_BACKEND" = usque ] && [ ! -s "$CONF" ]; then
    printf '        %s…%s registering free WARP device ' "$CD" "$C0"
    if ouc_register_usque "$BIN" "$CONF"; then
      printf 'ok\n'
    else
      printf '\n'
      bad "usque registration fail — internet/API check karo"
      exit 1
    fi
  fi

  if [ "$OUC_USE_PROOT" = 1 ]; then
    if [ ! -s "$DEST/etc/resolv.conf" ]; then
      mkdir -p "$DEST/etc"
      if [ -s "${PREFIX:-/data/data/com.termux/files/usr}/etc/resolv.conf" ]; then
        cp "${PREFIX:-/data/data/com.termux/files/usr}/etc/resolv.conf" "$DEST/etc/resolv.conf"
      else
        printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' > "$DEST/etc/resolv.conf"
      fi
    fi
    if [ ! -s "$DEST/etc/hosts" ]; then
      printf '127.0.0.1 localhost\n' > "$DEST/etc/hosts"
    fi
    nohup proot \
      -b "$DEST/etc/resolv.conf:/etc/resolv.conf" \
      -b "$DEST/etc/hosts:/etc/hosts" \
      "$BIN" -config "$CONF" >> "$LOGS/daemon.log" 2>&1 &
  else
    ouc_daemon_argv "$CONF" "$port"
    nohup "$BIN" "${OUC_ARGV[@]}" >> "$LOGS/daemon.log" 2>&1 &
  fi
  echo $! > "$RUN/$OUC_RUN_NAME.pid"

  [ -t 1 ] && printf '        %s…%s starting daemon (pid %s) ' "$CD" "$C0" "$(cat "$RUN/$OUC_RUN_NAME.pid")"
  i=0
  while [ "$i" -lt 60 ]; do
    if healthy; then break; fi
    if [ -t 1 ]; then printf '.'; fi
    sleep 1
    i=$((i + 1))
  done
  [ -t 1 ] && printf '\n'

  if ! healthy; then
    bad "tunnel start nahi hua ($i s)"
    printf '\n        %s── last daemon.log ──%s\n' "$CD" "$C0"
    tail -n 6 "$LOGS/daemon.log" 2>/dev/null | sed 's/^/          /'
    printf '\n        %s── last %s.log ──%s\n' "$CD" "$OUC_RUN_NAME" "$C0"
    tail -n 10 "$LOGS/$OUC_RUN_NAME.log" 2>/dev/null | sed 's/^/          /'
    printf '\n'
    if alive; then
      bad "server is up but 0 WARP exits (registration/API problem, not the port)"
    else
      bad "nothing listening on $port either — daemon crashed at boot"
    fi
    case "$OUC_OS" in
      android) bad "hints: pkg install proot ca-certificates · internet/UDP 443 check karo · phir retry" ;;
      *)       bad "hints: internet/UDP 443 check karo · logs dekho · phir retry" ;;
    esac
    pkill -f "$BIN" 2>/dev/null || true
    rm -f "$RUN/$OUC_RUN_NAME.pid"
    exit 1
  fi

  if ouc_backend_http; then
    # pool size 2: give the second slot a few seconds, don't block forever
    j=0; EXITS=0
    while [ "$j" -lt 8 ]; do
      EXITS=$(curl -s --noproxy '*' -m 3 "$PROXY/health" 2>/dev/null \
        | grep -o '"healthy":[0-9]*' | head -n1 | cut -d: -f2)
      [ "${EXITS:-0}" -ge 2 ] && break
      sleep 1
      j=$((j + 1))
    done
    ok "WARP tunnel ready (${EXITS:-?} exits)"
  else
    ok "$OUC_RUN_NAME tunnel ready"
  fi
fi

if ! pgrep -f "$DEST/scripts/warp-guard.sh" >/dev/null 2>&1; then
  nohup bash "$DEST/scripts/warp-guard.sh" >> "$LOGS/guard.log" 2>&1 &
  echo $! > "$RUN/guard.pid"
  ok "guard started"
fi

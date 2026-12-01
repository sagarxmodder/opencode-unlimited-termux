#!/usr/bin/env bash
# Shared platform + WARP backend detection for the warp lane.
# Sourced by the installer and runtime scripts. Works on Termux/Android,
# Linux, macOS and Windows (Git Bash / MSYS2 / Cygwin).
#
# Exports:
#   OUC_OS           android | linux | darwin | windows
#   OUC_ARCH         arm64 | amd64 | 386
#   OUC_WARP_BACKEND minimal | usque
#   OUC_BIN_NAME     warp-minimal(.exe) | usque(.exe)
#   OUC_RUN_NAME     OUC_BIN_NAME without .exe (pid/log basename)
#   OUC_USE_PROOT    1 on Android + minimal, else 0
#   OUC_CA           best-effort CA bundle path ("" if none)
#   OUC_WARP_VER     pinned warp-minimal release
#   OUC_WARP_REPO    warp-minimal repo slug
#   OUC_USQUE_VER    pinned usque release
#   OUC_USQUE_REPO   usque repo slug
#   OUC_BACKEND_*    resolved repo/ver/asset/bin for the active backend

OUC_WARP_VER="${OUC_WARP_VERSION:-v0.4.0}"
OUC_WARP_REPO="${OUC_WARP_REPO:-Deury08/warp-minimal}"
OUC_USQUE_VER="${OUC_USQUE_VERSION:-v4.2.1}"
OUC_USQUE_REPO="${OUC_USQUE_REPO:-Diniboy1123/usque}"

ouc_os() {
  case "$(uname -s 2>/dev/null)" in
    Darwin) echo darwin ;;
    MINGW*|MSYS*|CYGWIN*|Windows_NT) echo windows ;;
    Linux|GNU/Linux)
      case "${PREFIX:-}" in
        *com.termux*) echo android; return 0 ;;
      esac
      if [ -n "${ANDROID_ROOT:-}" ] || [ -d /system/app ] && command -v getprop >/dev/null 2>&1; then
        echo android
      else
        echo linux
      fi
      ;;
    *) echo unknown ;;
  esac
}

ouc_arch() {
  case "$(uname -m 2>/dev/null)" in
    aarch64|arm64|armv8*|armv8l) echo arm64 ;;
    x86_64|amd64|x64) echo amd64 ;;
    i386|i486|i586|i686|x86) echo 386 ;;
    *) echo unknown ;;
  esac
}

OUC_OS="$(ouc_os)"
OUC_ARCH="$(ouc_arch)"

# Backend: explicit env wins, then the installer's marker, then minimal.
ouc_backend_marker() {
  printf '%s\n' "${OUC_WARP_DEST:-$HOME/.local/share/opencode-unlimited-warp}/backend"
}

ouc_backend_default() {
  local f b
  f="$(ouc_backend_marker)"
  if [ -s "$f" ]; then
    b="$(tr -d '[:space:]' < "$f" 2>/dev/null)"
    case "$b" in minimal|usque) printf '%s\n' "$b"; return 0 ;; esac
  fi
  printf 'minimal\n'
}

OUC_WARP_BACKEND="${OUC_WARP_BACKEND:-$(ouc_backend_default)}"
case "$OUC_WARP_BACKEND" in
  minimal|usque) ;;
  *) OUC_WARP_BACKEND=minimal ;;
esac

ouc_backend_repo() {
  case "$OUC_WARP_BACKEND" in usque) printf '%s\n' "$OUC_USQUE_REPO" ;; *) printf '%s\n' "$OUC_WARP_REPO" ;; esac
}

ouc_backend_ver() {
  case "$OUC_WARP_BACKEND" in usque) printf '%s\n' "$OUC_USQUE_VER" ;; *) printf '%s\n' "$OUC_WARP_VER" ;; esac
}

ouc_backend_label() {
  case "$OUC_WARP_BACKEND" in usque) printf 'usque\n' ;; *) printf 'warp-minimal\n' ;; esac
}

ouc_bin_name() {
  case "$OUC_WARP_BACKEND" in
    usque) [ "$OUC_OS" = windows ] && printf 'usque.exe\n' || printf 'usque\n' ;;
    *)     [ "$OUC_OS" = windows ] && printf 'warp-minimal.exe\n' || printf 'warp-minimal\n' ;;
  esac
}

ouc_use_proot() {
  # usque ships a native android/arm64 build; only minimal needs the proot bind.
  if [ "$OUC_OS" = android ] && [ "$OUC_WARP_BACKEND" = minimal ]; then printf '1\n'; else printf '0\n'; fi
}

OUC_BIN_NAME="$(ouc_bin_name)"
OUC_RUN_NAME="${OUC_BIN_NAME%.exe}"
OUC_USE_PROOT="$(ouc_use_proot)"
OUC_BACKEND_REPO="$(ouc_backend_repo)"
OUC_BACKEND_VER="$(ouc_backend_ver)"

case "$OUC_OS" in
  android) OUC_CA="${PREFIX:-/data/data/com.termux/files/usr}/etc/tls/cert.pem" ;;
  linux)
    for _c in /etc/ssl/certs/ca-certificates.crt /etc/pki/tls/certs/ca-bundle.crt \
              /etc/ssl/cert.pem /usr/local/etc/ssl/cert.pem; do
      [ -s "$_c" ] && { OUC_CA="$_c"; break; }
    done
    ;;
  darwin) OUC_CA="/etc/ssl/cert.pem" ;;
  windows) OUC_CA="" ;;
  *) OUC_CA="" ;;
esac
[ -n "${OUC_CA:-}" ] && [ ! -s "$OUC_CA" ] && OUC_CA=""

# SHA-256 of a file, using whatever the host provides.
ouc_sha256() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print $1}'
  elif command -v openssl >/dev/null 2>&1; then
    openssl dgst -sha256 "$1" | sed 's/.*= //'
  else
    return 1
  fi
}

# Release asset name for this host, e.g. warp-minimal_v0.4.0_linux_amd64
# or usque_4.2.1_linux_amd64 (usque tags carry a leading "v", assets don't).
ouc_asset_name() {
  case "$OUC_WARP_BACKEND" in
    usque)
      printf 'usque_%s_%s_%s\n' "${OUC_USQUE_VER#v}" "$OUC_OS" "$OUC_ARCH" ;;
    *)
      printf 'warp-minimal_%s_%s_%s\n' "$OUC_WARP_VER" "$OUC_OS" "$OUC_ARCH" ;;
  esac
}

# Whether this OS/arch has a published asset for the active backend.
# usque: android only arm64, no 386 on android/linux/darwin (it does ship
# windows_386), everything else the matrix above.
ouc_asset_supported() {
  case "$OUC_WARP_BACKEND" in
    usque)
      case "$OUC_OS" in
        android) [ "$OUC_ARCH" = arm64 ] ;;
        linux|darwin) [ "$OUC_ARCH" = amd64 ] || [ "$OUC_ARCH" = arm64 ] ;;
        windows) [ "$OUC_ARCH" = amd64 ] || [ "$OUC_ARCH" = arm64 ] || [ "$OUC_ARCH" = 386 ] ;;
        *) return 1 ;;
      esac
      ;;
    *) return 0 ;;
  esac
}

# Archive extension: usque ships .zip everywhere; minimal uses .zip only on Windows.
ouc_archive_ext() {
  case "$OUC_WARP_BACKEND" in
    usque) printf 'zip\n' ;;
    *) [ "$OUC_OS" = windows ] && printf 'zip\n' || printf 'tar.gz\n' ;;
  esac
}

# Version string of an installed backend binary.
ouc_bin_version() {
  local bin="$1" v
  case "$OUC_WARP_BACKEND" in
    usque)
      v="$("$bin" version 2>/dev/null | sed -n 's/^usque version: *//p' | head -n1)"
      [ -n "$v" ] || v="$("$bin" -c /dev/null version 2>/dev/null | sed -n 's/^usque version: *//p' | head -n1)"
      printf '%s\n' "${v:-unknown}" ;;
    *)
      v="$("$bin" -version 2>/dev/null | awk '{print $2}' | head -n1)"
      printf '%s\n' "${v:-unknown}" ;;
  esac
}

# ouc_daemon_argv CONF PORT
# Sets OUC_ARGV to the daemon arguments for the active backend.
ouc_daemon_argv() {
  local conf="$1" port="$2" mode
  OUC_ARGV=()
  case "$OUC_WARP_BACKEND" in
    usque)
      mode="${OUC_USQUE_MODE:-l4-http-proxy}"
      OUC_ARGV=(-c "$conf" "$mode" -b 127.0.0.1 -p "$port")
      if [ "$mode" = http-proxy ] && [ "${OUC_USQUE_HTTP2:-1}" != 0 ]; then
        OUC_ARGV+=(--http2)
      fi
      ;;
    *)
      OUC_ARGV=(-config "$conf")
      ;;
  esac
}

# ouc_usque_config DEST -> path of the usque config file
ouc_usque_config() {
  printf '%s/etc/usque.json\n' "${1:-${OUC_WARP_DEST:-$HOME/.local/share/opencode-unlimited-warp}}"
}

# ouc_config_path DEST -> active backend config file
ouc_config_path() {
  case "$OUC_WARP_BACKEND" in
    usque) ouc_usque_config "$1" ;;
    *) printf '%s/config.json\n' "${1:-${OUC_WARP_DEST:-$HOME/.local/share/opencode-unlimited-warp}}" ;;
  esac
}

# minimal exposes /health, /exits and /recycle over HTTP; usque does not.
ouc_backend_http() { [ "$OUC_WARP_BACKEND" = minimal ]; }

# ouc_register_usque BIN CONF
# Registers a free WARP device. Must run without the lane proxy env.
ouc_register_usque() {
  local bin="$1" conf="$2"
  env -u http_proxy -u https_proxy -u all_proxy \
      -u HTTP_PROXY -u HTTPS_PROXY -u ALL_PROXY \
      -u no_proxy -u NO_PROXY \
    "$bin" -c "$conf" register --accept-tos >/dev/null 2>&1
}

# ouc_backend_healthy PROXY -> 0 if the tunnel carries real WARP traffic.
ouc_backend_healthy() {
  local proxy="${1:-http://127.0.0.1:8789}"
  case "$OUC_WARP_BACKEND" in
    usque)
      curl -sS --noproxy '' -m 20 -x "$proxy" https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null \
        | grep -q '^warp=on$' ;;
    *)
      curl -s --noproxy '*' -m 2 "$proxy/health" 2>/dev/null | grep -q '"healthy":[1-9]' ;;
  esac
}

# ouc_backend_alive PROXY -> 0 if something answers on the proxy port.
ouc_backend_alive() {
  local proxy="${1:-http://127.0.0.1:8789}" port
  port="$(ouc_proxy_port "$proxy")"
  (exec 3<>"/dev/tcp/127.0.0.1/$port") >/dev/null 2>&1
}

# ouc_backend_recycle DEST PROXY -> rotate the exit (backend aware).
ouc_backend_recycle() {
  local dest="$1" proxy="$2"
  case "$OUC_WARP_BACKEND" in
    usque)
      bash "$dest/scripts/warp-stop.sh" >/dev/null 2>&1 || true
      nohup bash "$dest/scripts/warp-start.sh" >/dev/null 2>&1 &
      ;;
    *)
      curl -s --noproxy '*' -m 10 -X POST "$proxy/recycle" >/dev/null 2>&1 ;;
  esac
}

# ouc_ensure_binary SRC_DIR DEST_BIN
# Prefers the bundled Android/arm64 warp-minimal build; otherwise downloads
# the pinned release for this OS/arch and verifies it against checksums.txt.
# Returns 1 download, 2 unsupported OS, 3 checksum, 4 extract, 5 binary missing.
ouc_ensure_binary() {
  local src="$1" dest="$2" ver repo asset ext url tmp want got file
  ver="$(ouc_backend_ver)"
  repo="$(ouc_backend_repo)"

  if [ "$OUC_WARP_BACKEND" = minimal ] && [ "$OUC_OS" = android ] \
     && [ "$OUC_ARCH" = arm64 ] && [ -f "$src/bin/warp-minimal" ]; then
    cp "$src/bin/warp-minimal" "$dest" || return 1
    chmod 700 "$dest" 2>/dev/null || true
    return 0
  fi

  case "$OUC_OS" in
    android|linux|darwin|windows) ;;
    *) return 2 ;;
  esac
  # usque has no android/386 build; bail instead of a 404 loop.
  ouc_asset_supported || return 2

  ext="$(ouc_archive_ext)"
  asset="$(ouc_asset_name)"
  url="https://github.com/$repo/releases/download/$ver"
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/ouc-wm.XXXXXX" 2>/dev/null)" || tmp="/tmp/ouc-wm.$$"
  mkdir -p "$tmp" || return 1

  # Release assets redirect to release-assets.githubusercontent.com, which is
  # usually not in NO_PROXY. Force a direct fetch so a live lane proxy cannot
  # turn the download into a 502.
  if ! curl -fsSL --noproxy '*' "$url/checksums.txt" -o "$tmp/checksums.txt" 2>/dev/null; then
    rm -rf "$tmp"
    return 1
  fi
  if ! curl -fsSL --noproxy '*' "$url/${asset}.${ext}" -o "$tmp/pkg.${ext}" 2>/dev/null; then
    rm -rf "$tmp"
    return 1
  fi

  want="$(awk -v a="${asset}.${ext}" 'index($2, a) {print $1; exit}' "$tmp/checksums.txt")"
  got="$(ouc_sha256 "$tmp/pkg.${ext}" 2>/dev/null)"
  if [ -z "$want" ] || [ "$want" != "$got" ]; then
    rm -rf "$tmp"
    return 3
  fi

  if [ "$ext" = zip ]; then
    command -v unzip >/dev/null 2>&1 || { rm -rf "$tmp"; return 4; }
    unzip -q "$tmp/pkg.zip" -d "$tmp/x" || { rm -rf "$tmp"; return 4; }
  else
    mkdir -p "$tmp/x"
    tar -xzf "$tmp/pkg.tar.gz" -C "$tmp/x" || { rm -rf "$tmp"; return 4; }
  fi

  file="$(find "$tmp/x" -type f -name "$OUC_BIN_NAME" | head -n1)"
  [ -n "$file" ] || { rm -rf "$tmp"; return 5; }
  cp "$file" "$dest" || { rm -rf "$tmp"; return 1; }
  chmod 700 "$dest" 2>/dev/null || true
  rm -rf "$tmp"
  return 0
}

# ouc_proxy_port PROXY_URL -> port
ouc_proxy_port() {
  printf '%s\n' "${1:-http://127.0.0.1:8789}" | sed -E 's#^[A-Za-z][A-Za-z0-9+.-]*://##; s#/.*$##; s#.*:##'
}

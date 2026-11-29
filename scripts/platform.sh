#!/usr/bin/env bash
# Shared platform detection for the warp lane.
# Sourced by the installer and runtime scripts. Works on Termux/Android,
# Linux, macOS and Windows (Git Bash / MSYS2 / Cygwin).
#
# Exports:
#   OUC_OS        android | linux | darwin | windows
#   OUC_ARCH      arm64 | amd64
#   OUC_BIN_NAME  warp-minimal | warp-minimal.exe
#   OUC_USE_PROOT 1 on Android (needs resolv.conf bind), else 0
#   OUC_CA        best-effort CA bundle path ("" if none)
#   OUC_WARP_VER  pinned upstream release
#   OUC_WARP_REPO upstream repo slug

OUC_WARP_VER="${OUC_WARP_VERSION:-v0.4.0}"
OUC_WARP_REPO="${OUC_WARP_REPO:-Deury08/warp-minimal}"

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
OUC_BIN_NAME="warp-minimal"
[ "$OUC_OS" = windows ] && OUC_BIN_NAME="warp-minimal.exe"
OUC_USE_PROOT=0
[ "$OUC_OS" = android ] && OUC_USE_PROOT=1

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
ouc_asset_name() {
  printf 'warp-minimal_%s_%s_%s\n' "$OUC_WARP_VER" "$OUC_OS" "$OUC_ARCH"
}

# ouc_ensure_binary SRC_DIR DEST_BIN
# Prefers the bundled Android/arm64 build; otherwise downloads the pinned
# upstream release for this OS/arch and verifies it against checksums.txt.
ouc_ensure_binary() {
  local src="$1" dest="$2" ver="$OUC_WARP_VER" repo="$OUC_WARP_REPO"
  local asset ext url tmp want got file

  if [ "$OUC_OS" = android ] && [ "$OUC_ARCH" = arm64 ] && [ -f "$src/bin/warp-minimal" ]; then
    cp "$src/bin/warp-minimal" "$dest" || return 1
    chmod 700 "$dest" 2>/dev/null || true
    return 0
  fi

  case "$OUC_OS" in
    windows) ext=zip ;;
    linux|darwin) ext=tar.gz ;;
    *) return 2 ;;
  esac

  asset="$(ouc_asset_name)"
  url="https://github.com/$repo/releases/download/$ver"
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/ouc-wm.XXXXXX" 2>/dev/null)" || tmp="/tmp/ouc-wm.$$"
  mkdir -p "$tmp" || return 1

  if ! curl -fsSL "$url/checksums.txt" -o "$tmp/checksums.txt" 2>/dev/null; then
    rm -rf "$tmp"
    return 1
  fi
  if ! curl -fsSL "$url/${asset}.${ext}" -o "$tmp/pkg.${ext}" 2>/dev/null; then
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

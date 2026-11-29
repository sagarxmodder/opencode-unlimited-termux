#!/usr/bin/env bash
# Offline test harness for the warp lane.
#
#   bash tests/run-tests.sh
#
# Covers: shell syntax, platform detection, asset naming, proxy parsing,
# checksum-verified binary install (via a curl shim, no network), PowerShell
# installer sanity (BOM/CRLF/brace balance/required tokens), docs link targets
# and portability regressions. Exits non-zero if any check fails.

set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PLATFORM="$ROOT/scripts/platform.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/ouc-tests.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

PASS=0
FAIL=0
FAILED=""

ok()   { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
bad()  { FAIL=$((FAIL + 1)); FAILED="$FAILED
  - $1${2:+ ($2)}"; printf '  FAIL %s%s\n' "$1" "${2:+ -- $2}"; }
is()   { [ "$2" = "$3" ] && ok "$1" || bad "$1" "want [$3] got [$2]"; }
isnt() { [ "$2" != "$3" ] && ok "$1" || bad "$1" "unexpected [$2]"; }
sec()  { printf '\n%s\n' "$1"; }

# ---------------------------------------------------------------- fixtures
SHIM_BIN="$TMP/shim"
mkdir -p "$SHIM_BIN"
ln -sf "$BASH" "$SHIM_BIN/bash"
cat >"$SHIM_BIN/uname" <<'EOS'
#!/usr/bin/env bash
case "${1:-}" in
  -m) printf '%s\n' "${FAKE_M:-x86_64}" ;;
  -s|"") printf '%s\n' "${FAKE_S:-Linux}" ;;
  *) printf '%s\n' "${FAKE_S:-Linux}" ;;
esac
EOS
chmod +x "$SHIM_BIN/uname"
SHIM_GP="$TMP/shim-gp"
mkdir -p "$SHIM_GP"
cp "$SHIM_BIN/bash" "$SHIM_BIN/uname" "$SHIM_GP/"
printf '#!/bin/sh\nexit 0\n' >"$SHIM_GP/getprop"
chmod +x "$SHIM_GP/getprop"

# detect S M PREFIX getprop? -> "os arch bin proot"
detect() {
  local s="$1" m="$2" pfx="$3" gp="$4" p="$SHIM_BIN"
  [ "$gp" = yes ] && p="$SHIM_GP"
  ( export FAKE_S="$s" FAKE_M="$m" PATH="$p"
    [ -n "$pfx" ] && export PREFIX="$pfx"
    unset ANDROID_ROOT
    "$BASH" -c '. "$1"; printf "%s %s %s %s\n" "$OUC_OS" "$OUC_ARCH" "$OUC_BIN_NAME" "$OUC_USE_PROOT"' _ "$PLATFORM" 2>/dev/null
  )
}

FIX="$TMP/fix"
CURL_BIN="$TMP/curlbin"
mkdir -p "$FIX" "$CURL_BIN"
cat >"$CURL_BIN/curl" <<'EOS'
#!/usr/bin/env bash
url="" dest=""
while [ $# -gt 0 ]; do
  case "$1" in
    -o) dest="$2"; shift 2 ;;
    -*) shift ;;
    *)  url="$1"; shift ;;
  esac
done
[ "${SHIM_MODE:-ok}" = fail ] && exit 22
[ -n "$url" ] && [ -n "$dest" ] || exit 2
src="$SHIM_FIX/${url##*/}"
[ -f "$src" ] || exit 22
cp "$src" "$dest"
EOS
chmod +x "$CURL_BIN/curl"

sha() { sha256sum "$1" | awk '{print $1}'; }

mkgood_tar() { # dir name
  local d="$1" f="$2"
  mkdir -p "$d/warp"
  printf '#!/bin/sh\necho warp-fixture\n' >"$d/warp/warp-minimal"
  chmod 755 "$d/warp/warp-minimal"
  tar -czf "$f" -C "$d" warp
}

mkgood_zip() { # dir name
  local d="$1" f="$2"
  mkdir -p "$d/warp"
  printf 'fixture\n' >"$d/warp/warp-minimal.exe"
  python3 - "$d/warp/warp-minimal.exe" "$f" <<'PY'
import sys, zipfile
src, out = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    z.write(src, "warp-minimal.exe")
PY
}

A_LINUX="warp-minimal_v0.4.0_linux_amd64.tar.gz"
A_WIN="warp-minimal_v0.4.0_windows_amd64.zip"

for m in oktar okzip badsum nobin badzip; do mkdir -p "$FIX/$m"; done

mkgood_tar "$TMP/src-tar" "$FIX/oktar/$A_LINUX"
printf '%s  %s\n' "$(sha "$FIX/oktar/$A_LINUX")" "$A_LINUX" >"$FIX/oktar/checksums.txt"

mkgood_zip "$TMP/src-zip" "$FIX/okzip/$A_WIN"
printf '%s  %s\n' "$(sha "$FIX/okzip/$A_WIN")" "$A_WIN" >"$FIX/okzip/checksums.txt"

cp "$FIX/oktar/$A_LINUX" "$FIX/badsum/$A_LINUX"
printf '%s  %s\n' "0000000000000000000000000000000000000000000000000000000000000000" "$A_LINUX" >"$FIX/badsum/checksums.txt"

mkdir -p "$TMP/src-nobin/warp"
printf 'no binary here\n' >"$TMP/src-nobin/warp/README"
tar -czf "$FIX/nobin/$A_LINUX" -C "$TMP/src-nobin" warp
printf '%s  %s\n' "$(sha "$FIX/nobin/$A_LINUX")" "$A_LINUX" >"$FIX/nobin/checksums.txt"

printf 'this is not a zip file\n' >"$FIX/badzip/$A_WIN"
printf '%s  %s\n' "$(sha "$FIX/badzip/$A_WIN")" "$A_WIN" >"$FIX/badzip/checksums.txt"

# ------------------------------------------------------------ 1. syntax
sec "shell syntax"
for f in "$ROOT/get.sh" "$ROOT/install-warp-lane.sh" "$ROOT/uninstall-warp-lane.sh" \
         "$ROOT"/scripts/*.sh "$ROOT/tests/run-tests.sh"; do
  if bash -n "$f" 2>"$TMP/err"; then ok "bash -n ${f#"$ROOT"/}"
  else bad "bash -n ${f#"$ROOT"/}" "$(tr '\n' ' ' <"$TMP/err")"; fi
done

# -------------------------------------------------- 2. platform detection
sec "platform detection"
is "Linux+aarch64+termux prefix" "$(detect Linux aarch64 /data/data/com.termux/files/usr no)" "android arm64 warp-minimal 1"
is "Linux+x86_64 plain"           "$(detect Linux x86_64 /usr no)"                              "linux amd64 warp-minimal 0"
is "Linux+arm64 plain"            "$(detect Linux arm64 /usr no)"                               "linux arm64 warp-minimal 0"
if [ -d /system/app ]; then
  is "Linux+x86_64 getprop only"  "$(detect Linux x86_64 '' yes)"                               "android amd64 warp-minimal 1"
else
  ok "Linux+x86_64 getprop only (skipped: no /system/app)"
fi
is "Darwin+arm64"                 "$(detect Darwin arm64 /usr no)"                              "darwin arm64 warp-minimal 0"
is "MINGW+amd64"                  "$(detect MINGW64_NT-10.0 x86_64 '' no)"                      "windows amd64 warp-minimal.exe 0"
is "MSYS+arm64"                   "$(detect MSYS_NT-10.0 arm64 '' no)"                         "windows arm64 warp-minimal.exe 0"
is "arch armv8l"                  "$(detect Linux armv8l /usr no)"                              "linux arm64 warp-minimal 0"
is "arch i686"                    "$(detect Linux i686 /usr no)"                                "linux 386 warp-minimal 0"

# ------------------------------------------------------- 3. asset + port
sec "asset naming and proxy parsing"
. "$PLATFORM"
OUC_OS=linux OUC_ARCH=amd64 OUC_WARP_VER=v0.4.0
is "asset linux/amd64"  "$(ouc_asset_name)" "warp-minimal_v0.4.0_linux_amd64"
OUC_OS=windows OUC_ARCH=arm64
is "asset windows/arm64" "$(ouc_asset_name)" "warp-minimal_v0.4.0_windows_arm64"
is "port default"        "$(ouc_proxy_port '')"                          "8789"
is "port plain"          "$(ouc_proxy_port 'http://127.0.0.1:8789')"     "8789"
is "port trailing /"     "$(ouc_proxy_port 'http://127.0.0.1:8790/')"    "8790"
is "port socks5"         "$(ouc_proxy_port 'socks5://10.0.0.5:1080')"    "1080"
is "port with path"      "$(ouc_proxy_port 'http://h:9090/path')"        "9090"

# ------------------------------------------------------- 4. sha256 helper
sec "sha256 helper"
printf 'warp lane fixture\n' >"$TMP/sha-in"
want="$(sha "$TMP/sha-in")"
got="$(bash -c '. "$1"; ouc_sha256 "$2"' _ "$PLATFORM" "$TMP/sha-in")"
is "ouc_sha256 matches sha256sum" "$got" "$want"

# ------------------------------------------- 5. binary install behaviour
sec "binary install (curl shim, no network)"
# ensure SRC S M BIN MODE -> "rc=..."; sets DEST_PATH for caller checks
ensure() {
  local mode="$1" os="$2" arch="$3" bin="$4" fix="$5" dest src
  src="$TMP/src-bundled"
  dest="$TMP/out-$mode-$os-$arch"
  rm -rf "$dest"
  (
    export PATH="$CURL_BIN:$PATH" SHIM_FIX="$fix" SHIM_MODE="$mode"
    . "$PLATFORM"
    OUC_OS="$os" OUC_ARCH="$arch" OUC_BIN_NAME="$bin" OUC_WARP_REPO="test/repo"
    ouc_ensure_binary "$src" "$dest"
    printf '%s\n' "$?"
  )
}

rc="$(ensure ok linux amd64 warp-minimal "$FIX/oktar")"
is "tar.gz install rc" "$rc" "0"
is "tar.gz install content" "$(head -n2 "$TMP/out-ok-linux-amd64" 2>/dev/null | tail -n1)" "echo warp-fixture"
is "tar.gz install mode" "$(stat -c %a "$TMP/out-ok-linux-amd64" 2>/dev/null)" "700"

rc="$(ensure ok windows amd64 warp-minimal.exe "$FIX/okzip")"
is "zip install rc" "$rc" "0"
is "zip install content" "$(cat "$TMP/out-ok-windows-amd64" 2>/dev/null)" "fixture"

rc="$(ensure badsum linux amd64 warp-minimal "$FIX/badsum")"
is "checksum mismatch rc" "$rc" "3"
[ ! -e "$TMP/out-badsum-linux-amd64" ] && ok "checksum mismatch leaves no binary" || bad "checksum mismatch leaves no binary"

rc="$(ensure nobin linux amd64 warp-minimal "$FIX/nobin")"
is "missing binary in archive rc" "$rc" "5"

rc="$(ensure badzip windows amd64 warp-minimal.exe "$FIX/badzip")"
is "corrupt archive rc" "$rc" "4"

rc="$(ensure fail linux amd64 warp-minimal "$FIX/oktar")"
is "download failure rc" "$rc" "1"

rc="$(ensure ok plan9 amd64 warp-minimal "$FIX/oktar")"
is "unsupported OS rc" "$rc" "2"

mkdir -p "$TMP/src-bundled/bin"
printf '#!/bin/sh\necho bundled\n' >"$TMP/src-bundled/bin/warp-minimal"
rc="$(ensure fail android arm64 warp-minimal "$FIX/oktar")"
is "bundled android copy rc" "$rc" "0"
is "bundled android copy content" "$(tail -n1 "$TMP/out-fail-android-arm64" 2>/dev/null)" "echo bundled"
is "bundled android copy mode" "$(stat -c %a "$TMP/out-fail-android-arm64" 2>/dev/null)" "700"

# ------------------------------------------------- 6. PowerShell sanity
sec "PowerShell installers (static)"
for f in install-windows.ps1 get.ps1; do
  p="$ROOT/$f"
  if [ "$(head -c3 "$p" | od -An -tx1 | tr -d ' \n')" = "efbbbf" ]; then bad "$f has UTF-8 BOM"; else ok "$f has no BOM"; fi
  if tr -d '\r' <"$p" | cmp -s - "$p"; then ok "$f uses LF line endings"; else bad "$f has CRLF line endings"; fi
  o="$(tr -cd '{' <"$p" | wc -c)"; c="$(tr -cd '}' <"$p" | wc -c)"
  is "$f braces balanced" "$o" "$c"
  o="$(tr -cd '(' <"$p" | wc -c)"; c="$(tr -cd ')' <"$p" | wc -c)"
  is "$f parens balanced" "$o" "$c"
done

iw="$ROOT/install-windows.ps1"
for t in 'param(' '[switch]$Uninstall' 'PROCESSOR_ARCHITECTURE' 'checksums.txt' \
         'oc.cmd' 'WriteAllText' 'schtasks' 'ConvertTo-Json'; do
  grep -qF -- "$t" "$iw" && ok "install-windows.ps1 has $t" || bad "install-windows.ps1 missing $t"
done
grep -qE 'Set-Content[^|]*\$cfg' "$iw" && bad "config.json still written with Set-Content" || ok "config.json written without Set-Content"
grep -q 'WriteAllText' "$iw" && ok "config.json uses WriteAllText" || bad "config.json not using WriteAllText"

gp="$ROOT/get.ps1"
for t in 'codeload.github.com' 'Expand-Archive' 'install-windows.ps1' 'finally' 'SecurityProtocol'; do
  grep -qF -- "$t" "$gp" && ok "get.ps1 has $t" || bad "get.ps1 missing $t"
done

# ------------------------------------------------------ 7. docs + paths
sec "docs link targets"
while IFS= read -r u; do
  rel="${u#*/*/*/*/}"
  [ -e "$ROOT/$rel" ] && ok "raw link exists: $rel" || bad "raw link missing: $rel"
done < <(grep -rhoE 'raw\.githubusercontent\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/[A-Za-z0-9_./-]+' \
         "$ROOT"/README*.md | sort -u)

sec "portability regressions"
if grep -rn --include='*.sh' '/storage/emulated/0' "$ROOT"/scripts "$ROOT/get.sh" \
     "$ROOT/install-warp-lane.sh" "$ROOT/uninstall-warp-lane.sh" >"$TMP/hard" 2>/dev/null; then
  bad "hardcoded /storage/emulated/0 paths" "$(tr '\n' ' ' <"$TMP/hard")"
else ok "no hardcoded /storage/emulated/0 in scripts"; fi
if grep -rn 'pkill -x .*warp-minimal' "$ROOT"/scripts >"$TMP/pk" 2>/dev/null; then
  bad "broad pkill -x warp-minimal still present" "$(tr '\n' ' ' <"$TMP/pk")"
else ok "no broad pkill -x warp-minimal"; fi
for s in menu.sh warp-start.sh warp-stop.sh warp-doctor.sh; do
  grep -q 'OUC_BIN_NAME' "$ROOT/scripts/$s" && ok "$s uses OUC_BIN_NAME" || bad "$s does not use OUC_BIN_NAME"
done

# ------------------------------------------------------------- summary
printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
if [ "$FAIL" -gt 0 ]; then
  printf 'failures:%s\n' "$FAILED"
  exit 1
fi

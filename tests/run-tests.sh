#!/bin/bash
# Fake-Bottle regression tests for bin/bottle_fix-line-sig.sh and bin/bottle_line.sh.
# No real Bottle, Wine, Flatpak or DLL is touched: HOME points at a temp dir,
# and osslsigncode / flatpak are stubs placed first on PATH. The stub models
# the three verify outcomes the fix script branches on (signed by our cert,
# signed by another cert, no signature) via marker strings in the fake DLLs.
# openssl is real, so certificate creation and permissions are exercised.
set -uo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
export HOME="$WORK/home"
mkdir -p "$HOME" "$WORK/stub-bin"

BOTTLE_DIR="$HOME/.var/app/com.usebottles.bottles/data/bottles/bottles/LINE"
SIGN_DIR="$HOME/.local/share/wine-sign"
SYS32="$BOTTLE_DIR/drive_c/windows/system32"
SYSWOW64="$BOTTLE_DIR/drive_c/windows/syswow64"

cat >"$WORK/stub-bin/osslsigncode" <<'STUB'
#!/bin/bash
# verify: last argument is the file. sign: -in <file> -out <file>.
cmd="$1"; shift
case "$cmd" in
    verify)
        file="${!#}"
        if grep -q 'SIGNED_BY_SELF' "$file"; then
            echo "Signature verification: ok"; exit 0
        elif grep -q 'SIGNED_BY_OTHER' "$file"; then
            echo "Signature verification: failed" >&2; exit 1
        else
            echo "No signature found" >&2; exit 1
        fi
        ;;
    sign)
        in=""; out=""; pkcs12=""; pass=""
        while [ $# -gt 0 ]; do
            case "$1" in
                -in) in="$2"; shift 2 ;;
                -out) out="$2"; shift 2 ;;
                -pkcs12) pkcs12="$2"; shift 2 ;;
                -pass) pass="$2"; shift 2 ;;
                -n) shift 2 ;;
                *) shift ;;
            esac
        done
        if [ -n "$pkcs12" ] && ! openssl pkcs12 -in "$pkcs12" -noout -passin "pass:$pass" >/dev/null 2>&1; then
            echo "Failed to parse PKCS#12 file" >&2
            exit 1
        fi
        if [ "${STUB_SIGN_FAIL:-0}" = "1" ]; then
            echo "Simulated sign error" >&2
            exit 1
        fi
        cp "$in" "$out" && printf 'SIGNED_BY_SELF\n' >>"$out"
        ;;
    *) echo "unknown stub command: $cmd" >&2; exit 1 ;;
esac
STUB

cat >"$WORK/stub-bin/flatpak" <<'STUB'
#!/bin/bash
echo "flatpak $*" >>"$FLATPAK_LOG"
STUB
chmod +x "$WORK/stub-bin/osslsigncode" "$WORK/stub-bin/flatpak"
export PATH="$WORK/stub-bin:$PATH"
export FLATPAK_LOG="$WORK/flatpak.log"
: >"$FLATPAK_LOG"

pass=0; fail=0
check() { # check <name> <condition...>
    local name="$1"; shift
    if "$@"; then echo "ok - $name"; pass=$((pass + 1));
    else echo "FAIL - $name" >&2; fail=$((fail + 1)); fi
}
contains() { grep -q -- "$2" "$1"; }
mode_is() { [ "$(stat -c %a "$1")" = "$2" ]; }

FIX="$REPO_DIR/bin/bottle_fix-line-sig.sh"
LAUNCH="$REPO_DIR/bin/bottle_line.sh"

# 1. Missing Bottle directory: exit 1, nothing created.
"$FIX" >"$WORK/out" 2>&1; rc=$?
check "missing Bottle exits 1" [ "$rc" -eq 1 ]
check "missing Bottle says so" contains "$WORK/out" "Bottle directory not found"

# 2. Bottle present but zero target DLLs: exit 1 (no silent success).
mkdir -p "$SYS32" "$SYSWOW64"
"$FIX" >"$WORK/out" 2>&1; rc=$?
check "zero DLLs exits 1" [ "$rc" -eq 1 ]
check "zero DLLs says so" contains "$WORK/out" "No target DLLs found"

# Certificate side effects of the runs above.
check "sign dir mode 700" mode_is "$SIGN_DIR" 700
check "code.crt mode 600" mode_is "$SIGN_DIR/code.crt" 600
check "code.pfx mode 600" mode_is "$SIGN_DIR/code.pfx" 600
check "unencrypted code.key removed" [ ! -e "$SIGN_DIR/code.key" ]

# 3. Unsigned DLLs in both dirs get signed; other-signed DLL is untouched.
printf 'MZ fake\n' >"$SYS32/version.dll"
printf 'MZ fake\n' >"$SYSWOW64/version.dll"
printf 'MZ fake\nSIGNED_BY_OTHER\n' >"$SYS32/crypt32.dll"
other_before="$(sha256sum "$SYS32/crypt32.dll")"
"$FIX" >"$WORK/out" 2>&1; rc=$?
check "signing run exits 0" [ "$rc" -eq 0 ]
check "system32 DLL signed" contains "$SYS32/version.dll" "SIGNED_BY_SELF"
check "syswow64 DLL signed" contains "$SYSWOW64/version.dll" "SIGNED_BY_SELF"
check "other-signed DLL skipped with warning" contains "$WORK/out" "already signed by another certificate"
check "other-signed DLL unchanged" [ "$(sha256sum "$SYS32/crypt32.dll")" = "$other_before" ]

# 4. Second run is idempotent: already-signed DLLs are skipped, bytes stable.
signed_before="$(sha256sum "$SYS32/version.dll")"
"$FIX" >"$WORK/out" 2>&1; rc=$?
check "second run exits 0" [ "$rc" -eq 0 ]
check "second run reports already signed" contains "$WORK/out" "Already signed"
check "second run leaves DLL unchanged" [ "$(sha256sum "$SYS32/version.dll")" = "$signed_before" ]

# 5. Case-insensitive DLL name match.
printf 'MZ fake\n' >"$SYS32/GDIPLUS.DLL"
"$FIX" >"$WORK/out" 2>&1; rc=$?
check "uppercase DLL name signed" contains "$SYS32/GDIPLUS.DLL" "SIGNED_BY_SELF"

# 6. Wrong PFX_PASSWORD & sign failure branches keep original DLL and exit 1.
printf 'MZ fake\n' >"$SYS32/winhttp.dll"
winhttp_before="$(sha256sum "$SYS32/winhttp.dll")"
PFX_PASSWORD=wrong "$FIX" >"$WORK/out" 2>&1; rc=$?
check "wrong PFX_PASSWORD exits 1" [ "$rc" -eq 1 ]
check "wrong PFX_PASSWORD reports error" contains "$WORK/out" "wrong PFX_PASSWORD?"
check "wrong PFX_PASSWORD keeps DLL unchanged" [ "$(sha256sum "$SYS32/winhttp.dll")" = "$winhttp_before" ]

STUB_SIGN_FAIL=1 "$FIX" >"$WORK/out" 2>&1; rc=$?
check "sign failure exits 1" [ "$rc" -eq 1 ]
check "sign failure prints stderr" contains "$WORK/out" "Simulated sign error"
check "sign failure keeps DLL unchanged" [ "$(sha256sum "$SYS32/winhttp.dll")" = "$winhttp_before" ]

# Sign winhttp.dll cleanly before testing bottle_line.sh.
"$FIX" >"$WORK/out" 2>&1; rc=$?
check "cleanup sign exits 0" [ "$rc" -eq 0 ]

# 7. bottle_line.sh argument handling & symlink resolution (flatpak is stubbed).
"$LAUNCH" --help >"$WORK/out" 2>&1; rc=$?
check "--help exits 0" [ "$rc" -eq 0 ]
check "--help prints usage" contains "$WORK/out" "--stop"
"$LAUNCH" --bogus >"$WORK/out" 2>&1; rc=$?
check "unknown option exits 2" [ "$rc" -eq 2 ]
"$LAUNCH" --stop extra >"$WORK/out" 2>&1; rc=$?
check "extra argument exits 2" [ "$rc" -eq 2 ]
: >"$FLATPAK_LOG"
"$LAUNCH" --stop >"$WORK/out" 2>&1; rc=$?
check "--stop exits 0" [ "$rc" -eq 0 ]
check "--stop calls bottles-cli stop" contains "$FLATPAK_LOG" "stop -b LINE"
: >"$FLATPAK_LOG"
"$LAUNCH" >"$WORK/out" 2>&1; rc=$?
check "default run exits 0" [ "$rc" -eq 0 ]
check "default run launches LineLauncher" contains "$FLATPAK_LOG" "run -b LINE -p LineLauncher"

mkdir -p "$WORK/link-bin"
ln -s "$LAUNCH" "$WORK/link-bin/bottle_line.sh"
: >"$FLATPAK_LOG"
"$WORK/link-bin/bottle_line.sh" >"$WORK/out" 2>&1; rc=$?
check "symlinked launch exits 0" [ "$rc" -eq 0 ]
check "symlinked launch launches LineLauncher" contains "$FLATPAK_LOG" "run -b LINE -p LineLauncher"

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]

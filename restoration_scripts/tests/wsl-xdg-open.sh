#!/usr/bin/env bash
# Regression tests for bin/xdg-open: Pi's fullscreen mode opens a clicked link
# with `xdg-open`, which WSL does not ship. The script hands the target to the
# Windows default browser through rundll32.exe.
#
# Nothing here opens a browser. rundll32.exe and whoami.exe are fakes;
# the WSL marker is faked with the PI_WSL_INTEROP override of shell/functions.sh.
#
# Run by hand:
#
#     ./restoration_scripts/tests/wsl-xdg-open.sh
#
# Exits non-zero if any case fails.

set -u
DOTFILES_PATH="${DOTFILES_PATH:-$(cd "$(dirname "$0")/../.." && pwd)}"
XDG="$DOTFILES_PATH/bin/xdg-open"

tests_run=0 tests_failed=0
pass() { tests_run=$((tests_run + 1)); printf '  ok   %s\n' "$1"; }
fail() {
	tests_run=$((tests_run + 1))
	tests_failed=$((tests_failed + 1))
	printf '  FAIL %s\n' "$1"
	printf '       expected: %s\n       actual:   %s\n' "$2" "$3"
}
# shellcheck disable=SC2015 # pass never fails, so A && B || C is safe here
check() { [ "$2" = "$3" ] && pass "$1" || fail "$1" "$2" "$3"; }
contains() {
	case "$3" in
	*"$2"*) pass "$1" ;;
	*) fail "$1" "a message containing: $2" "$3" ;;
	esac
}

echo "wsl-xdg-open regression tests"
echo

SANDBOX=$(mktemp -d)
trap 'rm -rf "$SANDBOX"' EXIT
TOOLS="$SANDBOX/tools" # the only real commands the script may see on PATH
FAKEBIN="$SANDBOX/fake"
SELFDIR="$SANDBOX/self" # xdg-open as a user would have it on PATH
mkdir -p "$TOOLS" "$FAKEBIN" "$SELFDIR"
for tool in bash sh readlink tr cat dirname; do
	ln -s "$(command -v "$tool")" "$TOOLS/$tool"
done
ln -s "$XDG" "$SELFDIR/xdg-open"
MARKER="$SANDBOX/wsl-interop"
: >"$MARKER"
LOG="$SANDBOX/rundll.log"

cat >"$FAKEBIN/rundll32.exe" <<'FAKE'
#!/bin/sh
{
	for a in "$@"; do printf 'ARG=%s\n' "$a"; done
	printf 'CWD=%s\n' "$(readlink /proc/self/cwd)"
	printf 'WSL_INTEROP=%s\n' "${WSL_INTEROP-unset}"
	printf 'STDIN=%s\n' "$(readlink /proc/self/fd/0)"
} >"$RUNDLL_LOG"
exit "${FAKE_EXIT:-0}"
FAKE
cat >"$FAKEBIN/whoami.exe" <<'FAKE'
#!/bin/sh
case "${WSL_INTEROP-}" in
*/1_interop) echo S-1-16-12288 ;;
*) echo S-1-16-8192 ;;
esac
FAKE
chmod +x "$FAKEBIN"/*

# run_xdg [VAR=value...] -- args...: sets OUT, ERR, RC and LOGGED (the fake
# rundll32's record, empty when it was not called). The default PATH holds only
# the fakes and the tools above, so no real xdg-open can leak in.
run_xdg() {
	local envs=()
	while [ "$1" != "--" ]; do
		envs+=("$1")
		shift
	done
	shift
	rm -f "$LOG"
	OUT=$(cd "$SANDBOX" && echo input | env -i HOME="$SANDBOX" PATH="$SELFDIR:$FAKEBIN:$TOOLS" \
		PI_WSL_INTEROP="$MARKER" PI_KEEP_INTEROP=1 XDG_OPEN_RUNDLL32="$FAKEBIN/rundll32.exe" \
		RUNDLL_LOG="$LOG" "${envs[@]}" "$XDG" "$@" 2>"$SANDBOX/err")
	RC=$?
	ERR=$(cat "$SANDBOX/err")
	LOGGED=$(cat "$LOG" 2>/dev/null || true)
}
field() { printf '%s\n' "$LOGGED" | sed -n "s/^$1=//p"; }

check "bin/xdg-open is executable" "yes" "$([ -x "$XDG" ] && echo yes || echo no)"

# --- WSL: URLs -------------------------------------------------------------------
url='https://github.com/hlclarog/.dotfiles/pull/75?tab=files&x=1&y=%20z#diff-abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789-R12'
run_xdg -- "$url"
check "an https URL exits 0" "0" "$RC"
check "an https URL is passed as is, with & ? # and %" \
	"url.dll,FileProtocolHandler|$url" "$(field ARG | paste -sd'|' -)"
run_xdg -- 'mailto:someone@example.com?subject=a&body=b'
check "a mailto URL is passed as is" "url.dll,FileProtocolHandler|mailto:someone@example.com?subject=a&body=b" \
	"$(field ARG | paste -sd'|' -)"
check "the opener runs from /" "/" "$(field CWD)"
check "the opener gets /dev/null on stdin" "/dev/null" "$(field STDIN)"
check "the opener is silent on stdout and stderr" "" "$OUT$ERR"

# --- WSL: only web and mail links reach Windows ------------------------------------
# FileProtocolHandler runs whatever a target resolves to (executables, protocol
# handlers, SMB shares), so anything but http, https and mailto is refused.
run_xdg -- 'HTTP://Example.com/x'
check "an upper-case http scheme is accepted" "0" "$RC"
printf 'x' >"$SANDBOX/page.html"
for bad in "$SANDBOX/page.html" "$SANDBOX/missing.html" 'file:///etc/passwd' 'file://server/share/x.exe' \
	'C:\Windows\System32\calc.exe' 'ms-settings:privacy' 'javascript:alert(1)' 'ftp://example.com/x'; do
	run_xdg -- "$bad"
	check "'$bad' is refused with exit 2" "2" "$RC"
	contains "'$bad' says only http, https and mailto are opened" "only http, https and mailto" "$ERR"
	check "'$bad' never reaches the Windows opener" "" "$LOGGED"
done

# --- usage -----------------------------------------------------------------------
run_xdg --
check "no argument exits 1" "1" "$RC"
contains "no argument prints the usage on stderr" "Usage: xdg-open" "$ERR"
check "no argument does not call the opener" "" "$LOGGED"
run_xdg -- https://a.example https://b.example
check "two arguments exit 1" "1" "$RC"
check "two arguments do not call the opener" "" "$LOGGED"
run_xdg -- ""
check "an empty argument exits 1" "1" "$RC"

# --- opener status ---------------------------------------------------------------
run_xdg FAKE_EXIT=5 -- https://example.com
check "the opener's failure status is propagated" "5" "$RC"

# --- desktop interop -------------------------------------------------------------
if command -v python3 >/dev/null 2>&1; then
	socks="$SANDBOX/sockets"
	mkdir -p "$socks"
	(cd "$socks" && python3 -c 'import socket
for n in ("1_interop", "7_interop"):
    socket.socket(socket.AF_UNIX).bind(n)')
	interop_env=(PI_KEEP_INTEROP= PI_WHOAMI_EXE="$FAKEBIN/whoami.exe" PI_INTEROP_DIR="$socks"
		PI_PROC_DIR="$SANDBOX/no-proc")
	run_xdg "${interop_env[@]}" WSL_INTEROP="$socks/1_interop" -- https://example.com
	check "an elevated inherited interop is replaced by the desktop socket" "$socks/7_interop" "$(field WSL_INTEROP)"
	run_xdg "${interop_env[@]}" WSL_INTEROP="$socks/7_interop" -- https://example.com
	check "a desktop interop is left alone" "$socks/7_interop" "$(field WSL_INTEROP)"
	run_xdg "${interop_env[@]}" PI_INTEROP_DIR="$SANDBOX/no-sockets" WSL_INTEROP="$socks/1_interop" -- https://example.com
	check "with only an elevated interop nothing is opened (exit 4)" "4|" "$RC|$LOGGED"
	contains "with only an elevated interop the message is about links" "no Windows desktop session" "$ERR"
	# The real SSH case: WSL_INTEROP is unset and the default interop is elevated.
	# shellcheck disable=SC2016 # the fake expands it, not this shell
	printf '#!/bin/sh\ncase "${WSL_INTEROP-}" in */7_interop) echo S-1-16-8192 ;; *) echo S-1-16-12288 ;; esac\n' \
		>"$FAKEBIN/whoami-default-elevated.exe"
	chmod +x "$FAKEBIN/whoami-default-elevated.exe"
	run_xdg "${interop_env[@]}" PI_WHOAMI_EXE="$FAKEBIN/whoami-default-elevated.exe" -- https://example.com
	check "an unset WSL_INTEROP (elevated default) is replaced by the desktop socket" \
		"0|$socks/7_interop" "$RC|$(field WSL_INTEROP)"
	run_xdg "${interop_env[@]}" PI_WHOAMI_EXE=/nonexistent WSL_INTEROP="$socks/7_interop" -- https://example.com
	check "an interop that cannot be checked opens nothing (exit 4)" "4|" "$RC|$LOGGED"
else
	echo "  SKIP desktop interop checks: python3 is not installed"
fi
run_xdg XDG_OPEN_FUNCTIONS="$SANDBOX/no-such-functions.sh" PI_KEEP_INTEROP= -- https://example.com
check "without the functions file nothing is opened (exit 4)" "4|" "$RC|$LOGGED"
run_xdg WSL_INTEROP=/some/socket -- https://example.com
check "PI_KEEP_INTEROP=1 keeps the inherited interop" "0|/some/socket" "$RC|$(field WSL_INTEROP)"

# --- non-WSL ---------------------------------------------------------------------
REALBIN="$SANDBOX/real"
mkdir -p "$REALBIN"
cat >"$REALBIN/xdg-open" <<'FAKE'
#!/bin/sh
printf 'REAL ARGS=%s\n' "$*"
exit "${FAKE_EXIT:-0}"
FAKE
chmod +x "$REALBIN/xdg-open"
run_xdg PI_WSL_INTEROP=/nonexistent PATH="$SELFDIR:$REALBIN:$TOOLS" -- https://example.com/a?b=1
check "outside WSL the next xdg-open on PATH gets the same argument" "REAL ARGS=https://example.com/a?b=1" "$OUT"
check "outside WSL the Windows opener is never called" "" "$LOGGED"
run_xdg PI_WSL_INTEROP=/nonexistent PATH="$SELFDIR:$REALBIN:$TOOLS" FAKE_EXIT=4 -- x
check "outside WSL the real opener's status is propagated" "4" "$RC"
run_xdg PI_WSL_INTEROP=/nonexistent PATH="$SELFDIR:$TOOLS" -- https://example.com
check "outside WSL with no other opener exits 3" "3" "$RC"
check "outside WSL with no other opener says so" "xdg-open: no opener available" "$ERR"
run_xdg PI_WSL_INTEROP=/nonexistent PATH="$SELFDIR:$SELFDIR:$TOOLS" -- https://example.com
check "outside WSL the script never execs itself (exit 3, no loop)" "3" "$RC"
run_xdg PI_WSL_INTEROP=/nonexistent PATH="$SELFDIR:$REALBIN:$TOOLS" -- --opt x
check "outside WSL every argument reaches the real opener" "REAL ARGS=--opt x" "$OUT"
# A second checkout or a stray copy of the script on PATH must not loop.
COPYDIR="$SANDBOX/copy"
mkdir -p "$COPYDIR"
cp "$XDG" "$COPYDIR/xdg-open"
timeout 5 env -i PI_WSL_INTEROP=/nonexistent PATH="$COPYDIR:$SELFDIR:$TOOLS" "$XDG" https://example.com >/dev/null 2>&1
check "outside WSL two copies of the script do not exec each other forever" "3" "$?"

# --- adversarial input -------------------------------------------------------------
# C.UTF-8 on purpose: case-insensitive matching there folds U+017F into s and U+0131 into i.
for bad in $'https://example.com/a\nb' $'https://example.com/\nfile:///C:/x.exe' $'https://example.com/\n' \
	$'mailto:a@b.c\nx' $'\nhttps://example.com' ' https://example.com' $'calc.exe\nhttps://example.com' \
	$'http\xc5\xbf://example.com' $'ma\xc4\xb1lto:x' 'https:example.com' 'https:\\server\share\x.exe' \
	'\\server\share\x.exe' 'data:text/html,x' '--help' '-https://example.com'; do
	run_xdg LC_ALL=C.UTF-8 -- "$bad"
	check "$(printf %q "$bad") is refused with exit 2 and never reaches the opener" "2|" "$RC|$LOGGED"
done
run_xdg -- $'https://example.com/\e]0;x\a'
check "a refusal prints no raw escape characters" "no" "$(case "$ERR" in *$'\e'*) echo yes ;; *) echo no ;; esac)"
# shellcheck disable=SC2016 # literal on purpose: nothing may be expanded
for odd in 'https://e.com/" url.dll,OpenURL calc.exe' 'https://e.com/$(id)`id`;id&id|id' 'https://e.com/%PATH%/*' \
	'https://e.com/a b'; do
	run_xdg -- "$odd"
	check "$(printf %q "$odd") stays one argument, unexpanded" "url.dll,FileProtocolHandler|$odd" \
		"$(field ARG | paste -sd'|' -)"
done

echo
if [ "$tests_failed" -eq 0 ]; then
	echo "$tests_run passed"
else
	echo "$tests_failed of $tests_run failed"
fi
exit $((tests_failed > 0))

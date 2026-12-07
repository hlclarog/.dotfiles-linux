#!/usr/bin/env bash
# Regression tests for scripts/setup-wsl-desktop-interop: the logon task that
# keeps a non-elevated wsl.exe open on the Windows desktop, so Pi can paste
# clipboard images over SSH.
#
# Nothing here touches Windows. powershell.exe, wslpath and whoami.exe are fakes
# on a disposable PATH: the fake powershell.exe logs the script it is given and
# answers the "does the task exist?" query from a canned file.
#
# Run by hand:
#
#     ./restoration_scripts/tests/wsl-desktop-interop.sh
#
# Exits non-zero if any case fails.

set -u
DOTFILES_PATH="${DOTFILES_PATH:-$(cd "$(dirname "$0")/../.." && pwd)}"
SETUP="$DOTFILES_PATH/scripts/setup-wsl-desktop-interop"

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

echo "wsl-desktop-interop regression tests"
echo

SANDBOX=$(mktemp -d)
trap 'rm -rf "$SANDBOX"' EXIT
FAKEBIN="$SANDBOX/bin"
mkdir -p "$FAKEBIN"
PS_LOG="$SANDBOX/ps.log"
QUERY="$SANDBOX/query"
MARKER="$SANDBOX/wsl-interop"
: >"$MARKER"

# Fake powershell.exe: log the call, answer the query script from $QUERY, and
# record anything that arrives on stdin (the real one must get /dev/null).
cat >"$FAKEBIN/powershell.exe" <<'FAKE'
#!/bin/sh
printf 'CALL %s\n' "$*" >>"$PS_LOG"
printf 'STDIN [%s]\n' "$(cat)" >>"$PS_LOG"
if [ -n "${FAKE_PS_FAIL:-}" ]; then
	case "$*" in *"$FAKE_PS_FAIL"*) echo "fake powershell failure" >&2; exit 1 ;; esac
fi
case "$*" in
*'exists='*) cat "$FAKE_PS_QUERY" ;;
esac
FAKE
chmod +x "$FAKEBIN/powershell.exe"
cat >"$FAKEBIN/wslpath" <<'FAKE'
#!/bin/sh
printf '%s\n' "${FAKE_WSLPATH_OUT:-\\\\wsl.localhost\\gentleman\\}"
FAKE
chmod +x "$FAKEBIN/wslpath"
# shellcheck disable=SC2016 # the fake expands its own variables
printf '#!/bin/sh\nif grep -qxF "${WSL_INTEROP-}" "$FAKE_ELEVATED_LIST"; then echo S-1-16-12288; else echo S-1-16-8192; fi\n' >"$FAKEBIN/whoami.exe"
chmod +x "$FAKEBIN/whoami.exe"

# run_setup [VAR=value...] -- [args...]: sets OUT, ERR and RC; truncates the log.
run_setup() {
	local envs=()
	while [ "$1" != "--" ]; do
		envs+=("$1")
		shift
	done
	shift
	: >"$PS_LOG"
	OUT=$(echo "should-not-reach-powershell" | env -i HOME="$SANDBOX" PATH="$FAKEBIN:/usr/bin:/bin" \
		WSL_DESKTOP_INTEROP_MARKER="$MARKER" WSL_DESKTOP_INTEROP_POWERSHELL="$FAKEBIN/powershell.exe" \
		WSL_DESKTOP_INTEROP_DISTRO=gentleman WSL_DESKTOP_INTEROP_WHOAMI="$FAKEBIN/whoami.exe" \
		WSL_DESKTOP_INTEROP_DIR="$SANDBOX/no-sockets" FAKE_PS_QUERY="$QUERY" PS_LOG="$PS_LOG" \
		FAKE_ELEVATED_LIST="$SANDBOX/elevated" "${envs[@]}" "$SETUP" "$@" 2>"$SANDBOX/err")
	RC=$?
	ERR=$(cat "$SANDBOX/err")
	PSLOG=$(cat "$PS_LOG")
}
calls() { grep -c -- "$1" "$PS_LOG" 2>/dev/null || true; }
# query_task <state> [key=value overrides...]: a task that matches the design.
query_task() {
	local state="$1"
	shift
	printf '%s\n' exists=yes "state=$state" user=hclaro actions=1 execute=conhost.exe \
		'arguments=--headless wsl.exe -d gentleman --exec sleep infinity' triggers=1 \
		trigger=MSFT_TaskLogonTrigger 'trigger_user=PC\hclaro' 'principal_user=PC\hclaro' \
		logon_type=Interactive run_level=Limited etl=PT0S battery_start=False battery_stop=False >"$QUERY"
	# Replace whole lines, never through sed, so DOMAIN\user keeps its backslash.
	local kv
	for kv in "$@"; do
		grep -v "^${kv%%=*}=" "$QUERY" >"$QUERY.tmp"
		printf '%s\n' "$kv" >>"$QUERY.tmp"
		mv "$QUERY.tmp" "$QUERY"
	done
}
query_absent() { printf 'exists=no\n' >"$QUERY"; }
TASK='WSL desktop interop (gentleman)'

# --- usage and refusals --------------------------------------------------------
check "script is executable" "yes" "$([ -x "$SETUP" ] && echo yes || echo no)"
run_setup -- --help
check "--help exits 0" "0" "$RC"
contains "--help prints the usage" "Usage: setup-wsl-desktop-interop [--check | --start | --remove | --help]" "$OUT"
check "--help does not call PowerShell" "0" "$(calls CALL)"
run_setup -- --bogus
check "an unknown argument exits 2" "2" "$RC"
contains "an unknown argument prints the usage on stderr" "Usage: setup-wsl-desktop-interop" "$ERR"
check "an unknown argument does not call PowerShell" "0" "$(calls CALL)"
run_setup -- --check --remove
check "extra arguments exit 2" "2" "$RC"
check "extra arguments do not call PowerShell" "0" "$(calls CALL)"
run_setup -- ""
check "an explicit empty argument exits 2" "2" "$RC"
contains "an explicit empty argument prints the usage on stderr" "Usage: setup-wsl-desktop-interop" "$ERR"
check "an explicit empty argument does not call PowerShell" "0" "$(calls CALL)"
run_setup WSL_DESKTOP_INTEROP_MARKER="$SANDBOX/not-wsl" -- --check
check "a non-WSL machine is refused with exit 1" "1" "$RC"
contains "the refusal says why" "not WSL" "$ERR"
check "a non-WSL machine does not call PowerShell" "0" "$(calls CALL)"

# --- distro --------------------------------------------------------------------
query_absent
bs=$'\\'
run_setup WSL_DESKTOP_INTEROP_DISTRO= FAKE_WSLPATH_OUT="${bs}${bs}wsl.localhost${bs}mydistro${bs}" -- --start
contains "the distro comes from wslpath (wsl.localhost)" "WSL desktop interop (mydistro)" "$PSLOG"
run_setup WSL_DESKTOP_INTEROP_DISTRO= FAKE_WSLPATH_OUT="${bs}${bs}wsl\$${bs}other-1.2_x${bs}" -- --start
contains "the distro comes from wslpath (wsl\$)" "WSL desktop interop (other-1.2_x)" "$PSLOG"
run_setup WSL_DESKTOP_INTEROP_DISTRO= FAKE_WSLPATH_OUT="C:${bs}Windows${bs}" -- --check
check "an unrecognised wslpath output exits 1" "1" "$RC"
contains "an unrecognised wslpath output names the override" "WSL_DESKTOP_INTEROP_DISTRO" "$ERR"
# shellcheck disable=SC2016 # '$(id)' must stay literal
for bad in "bad'name" 'a b' 'x;y' '$(id)' 'a"b'; do
	run_setup WSL_DESKTOP_INTEROP_DISTRO="$bad" -- --remove
	check "distro '$bad' is rejected with exit 1" "1" "$RC"
	check "distro '$bad' never reaches PowerShell" "0" "$(calls CALL)"
done

# --- install -------------------------------------------------------------------
query_absent
run_setup --
check "install on a fresh machine exits 0" "0" "$RC"
check "install runs PowerShell with -NoProfile -NonInteractive -Command" "3" \
	"$(calls 'CALL -NoProfile -NonInteractive -Command')"
check "PowerShell gets /dev/null on stdin" "3" "$(calls 'STDIN \[\]')"
reg=$(grep 'Register-ScheduledTask' "$PS_LOG" | head -n1)
contains "install registers the task name" "Register-ScheduledTask -TaskName '$TASK'" "$reg"
contains "install runs conhost.exe headless wsl.exe sleep infinity" \
	"-Execute 'conhost.exe' -Argument '--headless wsl.exe -d gentleman --exec sleep infinity'" "$reg"
contains "install triggers at logon for the user" "New-ScheduledTaskTrigger -AtLogOn -User \$user" "$reg"
contains "install uses an Interactive, Limited principal" \
	"New-ScheduledTaskPrincipal -UserId \$user -LogonType Interactive -RunLevel Limited" "$reg"
contains "install removes the time limit and ignores battery" \
	"New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries" "$reg"
contains "install registers with -Force" "-Force" "$reg"
check "install starts the new task" "1" "$(calls "Start-ScheduledTask -TaskName '$TASK'")"
contains "install says it registered the task" "registered" "$OUT"

query_task Running
run_setup --
check "install is idempotent: exit 0" "0" "$RC"
check "install is idempotent: no Register call" "0" "$(calls Register-ScheduledTask)"
check "install is idempotent: no Start call" "0" "$(calls Start-ScheduledTask)"
contains "install is idempotent: says already installed" "already installed" "$OUT"

query_task Ready
run_setup --
check "an installed but stopped task is not re-registered" "0" "$(calls Register-ScheduledTask)"
check "an installed but stopped task is started" "1" "$(calls "Start-ScheduledTask -TaskName '$TASK'")"

query_task Running 'arguments=--headless wsl.exe -d other --exec sleep infinity'
run_setup --
check "a task with another action is replaced" "1" "$(calls Register-ScheduledTask)"
contains "the replacement uses -Force" "-Force" "$PSLOG"
contains "the replacement says so" "replaced" "$OUT"
query_task Running run_level=Highest
run_setup --
check "a task with a different run level is replaced" "1" "$(calls Register-ScheduledTask)"
query_task Running logon_type=Password
run_setup --
check "a task with a different logon type is replaced" "1" "$(calls Register-ScheduledTask)"
query_task Running trigger=MSFT_TaskBootTrigger
run_setup --
check "a task with a different trigger is replaced" "1" "$(calls Register-ScheduledTask)"
query_task Running 'trigger_user=PC\someone-else'
check "the fixture keeps the backslash in DOMAIN\\user overrides" "yes" \
	"$(grep -qxF 'trigger_user=PC\someone-else' "$QUERY" && echo yes || echo no)"
run_setup --
check "a task triggered for another user is replaced" "1" "$(calls Register-ScheduledTask)"
query_task Running etl=PT72H
run_setup --
check "a task with a time limit is replaced" "1" "$(calls Register-ScheduledTask)"
query_task Running 'principal_user=HCLARO'
run_setup --
check "the user comparison ignores the domain prefix and case" "0" "$(calls Register-ScheduledTask)"
query_task Running 'trigger_user=OTHERPC\HCLARO' 'principal_user=PC\Hclaro'
check "the fixture keeps both DOMAIN\\user overrides" "yes" \
	"$(grep -qxF 'trigger_user=OTHERPC\HCLARO' "$QUERY" && grep -qxF 'principal_user=PC\Hclaro' "$QUERY" && echo yes || echo no)"
run_setup --
check "different domains and cases for the same account still match" "0" "$(calls Register-ScheduledTask)"
for kv in battery_start=True battery_stop=True execute=wsl.exe actions=2 triggers=2 principal_user=someone-else; do
	query_task Running "$kv"
	run_setup --
	check "a task with $kv is replaced" "1" "$(calls Register-ScheduledTask)"
done
# What Windows really returns: CRLF, a DOMAIN\user trigger and a bare principal.
printf '%s\r\n' exists=yes state=Running user=hclaro actions=1 execute=conhost.exe \
	'arguments=--headless wsl.exe -d gentleman --exec sleep infinity' triggers=1 \
	trigger=MSFT_TaskLogonTrigger 'trigger_user=SANDBOX-X-\hclaro' principal_user=hclaro \
	logon_type=Interactive run_level=Limited etl=PT0S battery_start=False battery_stop=False >"$QUERY"
run_setup --
check "the task as Windows reports it is not re-registered" "0" "$(calls Register-ScheduledTask)"
check "the task as Windows reports it is not restarted" "0" "$(calls Start-ScheduledTask)"
contains "the task as Windows reports it is already running" "already running" "$OUT"

# --- --check -------------------------------------------------------------------
query_task Running
run_setup -- --check
check "--check on a running task exits 0" "0" "$RC"
contains "--check reports installed" "installed: yes" "$OUT"
contains "--check reports the state" "state: Running" "$OUT"
check "--check never registers or starts" "0" "$(( $(calls Register-ScheduledTask) + $(calls Start-ScheduledTask) ))"
query_task Ready
run_setup -- --check
check "--check on a stopped task exits 1" "1" "$RC"
contains "--check reports the stopped state" "state: Ready" "$OUT"
query_absent
run_setup -- --check
check "--check on a missing task exits 1" "1" "$RC"
contains "--check reports not installed" "installed: no" "$OUT"
if command -v python3 >/dev/null 2>&1; then
	socks="$SANDBOX/sockets"
	mkdir -p "$socks"
	(cd "$socks" && python3 -c 'import socket
for n in ("1_interop", "7_interop"):
    socket.socket(socket.AF_UNIX).bind(n)')
	printf '%s\n' "$socks/1_interop" >"$SANDBOX/elevated"
	query_task Running
	run_setup WSL_DESKTOP_INTEROP_DIR="$socks" -- --check
	contains "--check finds a non-elevated interop socket" "non-elevated interop socket: yes ($socks/7_interop)" "$OUT"
	printf '%s\n' "$socks/1_interop" "$socks/7_interop" >"$SANDBOX/elevated"
	run_setup WSL_DESKTOP_INTEROP_DIR="$socks" -- --check
	contains "--check reports when every interop socket is elevated" "non-elevated interop socket: no" "$OUT"
	check "--check exits 0 when the task runs, whatever the sockets say" "0" "$RC"
else
	echo "  SKIP --check socket probing: python3 is not installed"
fi
run_setup WSL_DESKTOP_INTEROP_WHOAMI=/nonexistent -- --check
contains "--check says unknown when whoami.exe is missing" "non-elevated interop socket: unknown" "$OUT"

# --- --start -------------------------------------------------------------------
query_absent
run_setup -- --start
check "--start on a missing task exits 1" "1" "$RC"
contains "--start on a missing task says to install" "not installed" "$ERR"
check "--start on a missing task does not start anything" "0" "$(calls Start-ScheduledTask)"
query_task Ready
run_setup -- --start
check "--start exits 0" "0" "$RC"
check "--start starts the task" "1" "$(calls "Start-ScheduledTask -TaskName '$TASK'")"
query_task Running
run_setup -- --start
check "--start on a running task starts nothing" "0" "$(calls Start-ScheduledTask)"
contains "--start on a running task says so" "already running" "$OUT"

# --- --remove ------------------------------------------------------------------
query_task Running
run_setup -- --remove
check "--remove exits 0" "0" "$RC"
check "--remove stops the task" "1" "$(calls "Stop-ScheduledTask -TaskName '$TASK'")"
check "--remove unregisters the task without a prompt" "1" \
	"$(calls "Unregister-ScheduledTask -TaskName '$TASK' -Confirm:\$false")"
query_absent
run_setup -- --remove
check "--remove on a missing task exits 0" "0" "$RC"
contains "--remove on a missing task is a no-op message" "nothing to remove" "$OUT"
check "--remove on a missing task unregisters nothing" "0" "$(calls Unregister-ScheduledTask)"

# --- PowerShell failures and bad input -------------------------------------------
query_task Running
run_setup FAKE_PS_FAIL=exists= -- --check
check "a failing query exits 1" "1" "$RC"
contains "a failing query says so" "could not query the scheduled task" "$ERR"
query_absent
run_setup FAKE_PS_FAIL=Register-ScheduledTask --
check "a failing registration exits 1" "1" "$RC"
contains "a failing registration says so" "could not register '$TASK'" "$ERR"
check "a failing registration starts nothing" "0" "$(calls Start-ScheduledTask)"
run_setup FAKE_PS_FAIL=Start-ScheduledTask --
check "a failing start exits 1" "1" "$RC"
contains "a failing start says so" "could not start '$TASK'" "$ERR"
query_task Running
run_setup FAKE_PS_FAIL=Unregister-ScheduledTask -- --remove
check "a failing removal exits 1" "1" "$RC"
contains "a failing removal says so" "could not remove '$TASK'" "$ERR"
run_setup WSL_DESKTOP_INTEROP_POWERSHELL="$SANDBOX/missing.exe" -- --check
check "a missing powershell.exe exits 1" "1" "$RC"
contains "a missing powershell.exe is named" "missing.exe not found" "$ERR"
run_setup WSL_DESKTOP_INTEROP_DISTRO=$'a\xe2\x80\x99b' -- --check
check "a distro with a typographic quote is rejected" "1" "$RC"
check "a distro with a typographic quote never reaches PowerShell" "0" "$(calls CALL)"

echo
if [ "$tests_failed" -eq 0 ]; then
	echo "$tests_run passed"
else
	echo "$tests_failed of $tests_run failed"
fi
exit $((tests_failed > 0))

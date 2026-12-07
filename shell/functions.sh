# Pick a subdirectory with fzf and cd into it.
cdd() {
	local dir
	dir="$(ls -d -- */ 2>/dev/null | fzf)" || return 0
	[ -n "$dir" ] && cd "$dir" || return 0
}

# Sessions not started by wsl.exe (sshd, systemd, herdr started from them) lack
# the Windows PATH and inherit the boot task's WSL interop, which is elevated and
# runs in Windows Session 0 with its own clipboard. So Pi cannot find
# powershell.exe, and the one it would start could not see the desktop
# clipboard (Ctrl+V / Alt+V image paste). Fix both for Pi and what it starts,
# never globally: herdr prefers powershell.exe for sound when it is on PATH (see
# doc/INSTALL.md). PI_KEEP_INTEROP=1 skips the interop switch. PI_WSL_INTEROP,
# PI_WIN_PS_DIR, PI_WIN_SYSTEM32, PI_WHOAMI_EXE and PI_INTEROP_DIR are test overrides.
_pi_interop_elevated() { # $1: whoami.exe, $2: interop socket (empty: the inherited one)
	local pi_groups
	# </dev/null: interop forwards stdin, so whoami.exe would swallow the caller's.
	pi_groups=$(WSL_INTEROP="${2:-${WSL_INTEROP:-}}" "$1" /groups </dev/null 2>/dev/null) || return 2
	case "$pi_groups" in
	*S-1-16-12288*) return 0 ;;
	*) return 1 ;;
	esac
}
# Succeeds when the WSL-side init of an interop socket (<pid>_interop) has a
# direct child running exactly `sleep infinity`: the logon task of
# scripts/setup-wsl-desktop-interop. Reads <pid>/task/<pid>/children (the
# kernel's cheap child list) and each child's cmdline, with no /proc scan.
# Anything unreadable counts as "no". PI_PROC_DIR is a test override.
_pi_interop_keepalive() { # $1: interop socket path
	local pi_pid="${1##*/}" pi_proc="${PI_PROC_DIR:-/proc}" pi_rest pi_child
	pi_pid="${pi_pid%_interop}"
	case "$pi_pid" in '' | *[!0-9]*) return 1 ;; esac
	[ -r "$pi_proc/$pi_pid/task/$pi_pid/children" ] || return 1
	pi_rest=""
	IFS= read -r pi_rest <"$pi_proc/$pi_pid/task/$pi_pid/children" || :
	while [ -n "$pi_rest" ]; do
		pi_child="${pi_rest%% *}"
		pi_rest="${pi_rest#"$pi_child"}"
		pi_rest="${pi_rest# }"
		[ -r "$pi_proc/$pi_child/cmdline" ] || continue
		[ "$(tr '\0' ' ' 2>/dev/null <"$pi_proc/$pi_child/cmdline")" = 'sleep infinity ' ] && return 0
	done
	return 1
}
_pi_with_windows_powershell() {
	local pi_path="$PATH" pi_whoami pi_socket="" pi_candidate pi_status pi_pass
	if [ -e "${PI_WSL_INTEROP:-/proc/sys/fs/binfmt_misc/WSLInterop}" ]; then
		command -v powershell.exe >/dev/null 2>&1 ||
			pi_path="$PATH:${PI_WIN_PS_DIR:-/mnt/c/Windows/System32/WindowsPowerShell/v1.0}:${PI_WIN_SYSTEM32:-/mnt/c/Windows/System32}"
		pi_whoami="${PI_WHOAMI_EXE:-/mnt/c/Windows/System32/whoami.exe}"
		if [ -z "${PI_KEEP_INTEROP:-}" ] && [ -x "$pi_whoami" ] && _pi_interop_elevated "$pi_whoami" ""; then
			# zsh aborts on an unmatched glob; nonomatch keeps it literal, which -S skips.
			[ -n "${ZSH_VERSION:-}" ] && setopt local_options nonomatch
			# First pass: the keepalive's socket, which outlives Docker Desktop
			# restarts and tabs. Second pass: the first other non-elevated socket.
			# The elevation probe gates both (the elevated boot keepalive also
			# runs `sleep infinity`), and each socket is probed at most once.
			for pi_pass in keepalive other; do
				for pi_candidate in "${PI_INTEROP_DIR:-/run/WSL}"/*_interop; do
					[ -S "$pi_candidate" ] || continue
					if _pi_interop_keepalive "$pi_candidate"; then
						[ "$pi_pass" = keepalive ] || continue
					else
						[ "$pi_pass" = other ] || continue
					fi
					# || keeps errexit callers (set -e, err_exit) alive on status 1 or 2.
					pi_status=0
					_pi_interop_elevated "$pi_whoami" "$pi_candidate" || pi_status=$?
					if [ "$pi_status" -eq 1 ]; then
						pi_socket="$pi_candidate"
						break
					fi
				done
				[ -z "$pi_socket" ] || break
			done
			[ -n "$pi_socket" ] ||
				printf '%s\n' 'pi: clipboard image paste needs a non-elevated wsl.exe on the Windows desktop (open a WSL tab in Windows Terminal); launching anyway.' >&2
		fi
	fi
	if [ -n "$pi_socket" ]; then
		PATH="$pi_path" WSL_INTEROP="$pi_socket" command "$@"
	else
		PATH="$pi_path" command "$@"
	fi
}
pi() { _pi_with_windows_powershell pi "$@"; }
gentle-shell() { _pi_with_windows_powershell gentle-shell "$@"; }

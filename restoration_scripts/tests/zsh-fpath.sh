#!/usr/bin/env bash
# Regression tests for how shell/zsh/.zshrc treats an inherited FPATH.
# `brew shellenv` exports FPATH with the versioned Cellar path of zsh; a process
# that outlives a `brew upgrade zsh` (the herdr server) hands that deleted path
# to every new shell, which then finds no compinit, add-zsh-hook or is-at-least.
# Runs the real .zshrc in a throwaway HOME.
#
#     ./restoration_scripts/tests/zsh-fpath.sh
#
# shellcheck disable=SC2016 # the single-quoted snippets are expanded by zsh
set -u
DOTFILES_PATH="${DOTFILES_PATH:-$(cd "$(dirname "$0")/../.." && pwd)}"
command -v zsh >/dev/null 2>&1 || { echo "zsh is not installed; skipping"; exit 0; }

tests_run=0 tests_failed=0
pass() { tests_run=$((tests_run + 1)); printf '  ok   %s\n' "$1"; }
fail() {
	tests_run=$((tests_run + 1))
	tests_failed=$((tests_failed + 1))
	printf '  FAIL %s\n       expected: %s\n       actual:   %s\n' "$1" "$2" "$3"
}
check() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1" "$2" "$3"; fi; }

SANDBOX=$(mktemp -d) || exit 1
trap 'rm -rf "$SANDBOX"' EXIT
ln -s "$DOTFILES_PATH" "$SANDBOX/.dotfiles"
ln -s "$DOTFILES_PATH/shell/zsh/.zshenv" "$SANDBOX/.zshenv"
ln -s "$DOTFILES_PATH/shell/zsh/.zshrc" "$SANDBOX/.zshrc"
mkdir "$SANDBOX/custom"

# shell <env args...> -- <command>: runs it in an interactive zsh. HERDR_ENV
# keeps .zshrc from exec'ing the multiplexer.
shell() {
	local env_args=()
	while [ "$1" != -- ]; do env_args+=("$1"); shift; done
	env -u FPATH -u ZDOTDIR -u XDG_DATA_HOME -u XDG_CONFIG_HOME -u XDG_CACHE_HOME \
		HOME="$SANDBOX" HERDR_ENV=1 "${env_args[@]}" zsh -i -c "$2" </dev/null 2>&1
}
missing() { grep -c 'function definition file not found'; }
LOADS='for f in compinit add-zsh-hook is-at-least; do autoload +X -Uz $f 2>/dev/null; (( $+functions[$f] )) && [[ $functions[$f] != *"builtin autoload"* ]] && print loaded:$f; done'
ALL_LOADED="loaded:compinit loaded:add-zsh-hook loaded:is-at-least"
loaded() { grep '^loaded:' | paste -sd' ' -; }

STALE="$SANDBOX/Cellar/zsh/0.0.0/share/zsh/functions"

echo "zsh-fpath tests"
echo
echo "a stale inherited FPATH is repaired"
out=$(shell FPATH="$STALE" -- "$LOADS")
check "no 'function definition file not found'" "0" "$(printf '%s\n' "$out" | missing)"
check "zsh's own functions load" "$ALL_LOADED" "$(printf '%s\n' "$out" | loaded)"
out=$(shell FPATH="$SANDBOX/custom:$STALE" -- 'print -l "dir:"$^fpath')
check "the deleted directory is dropped" "0" "$(printf '%s\n' "$out" | grep -cxF "dir:$STALE")"
check "an existing inherited directory is kept" "1" "$(printf '%s\n' "$out" | grep -cxF "dir:$SANDBOX/custom")"

echo "a clean start still works"
out=$(shell -- "$LOADS")
check "no 'function definition file not found'" "0" "$(printf '%s\n' "$out" | missing)"
check "zsh's own functions load" "$ALL_LOADED" "$(printf '%s\n' "$out" | loaded)"

echo "FPATH is not handed to child processes"
out=$(shell -- 'print "exported:$(env | grep -c ^FPATH=)"')
check "FPATH is absent from the environment" "exported:0" "$(printf '%s\n' "$out" | grep '^exported:')"

echo
echo "$tests_run tests, $tests_failed failed"
[ "$tests_failed" -eq 0 ]

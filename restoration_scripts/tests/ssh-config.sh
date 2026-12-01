#!/usr/bin/env bash
# Regression tests for ssh/config and its reference copy tools/git/config:
# what `ssh -G` resolves for the hosts this repository configures. Offline:
# `ssh -G` only evaluates the config and never connects. The Include line is
# stripped so a machine's private config.d never changes the result.
#
#     ./restoration_scripts/tests/ssh-config.sh
set -u
DOTFILES_PATH="${DOTFILES_PATH:-$(cd "$(dirname "$0")/../.." && pwd)}"
command -v ssh >/dev/null 2>&1 || { echo "ssh is not installed; skipping"; exit 0; }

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
grep -v '^Include ' "$DOTFILES_PATH/ssh/config" >"$SANDBOX/ssh_config"
cp "$DOTFILES_PATH/tools/git/config" "$SANDBOX/reference_config"

# field <config> <host> <key>: each value ssh -G resolves for <key>, one per line.
field() { ssh -G -F "$1" "$2" 2>/dev/null | awk -v k="$3" '$1 == k { print $2 }'; }
# basenames: the file names of the identity paths, space-joined.
basenames() { sed 's#.*/##' | paste -sd' ' -; }

echo "ssh-config tests"
echo
for h in bitbucket.org ssh.bitbucket.org; do
	echo "$h goes to ssh.bitbucket.org with the bit-hclaro key only"
	check "$h: hostname" "ssh.bitbucket.org" "$(field "$SANDBOX/ssh_config" "$h" hostname)"
	check "$h: user" "git" "$(field "$SANDBOX/ssh_config" "$h" user)"
	check "$h: identitiesonly" "yes" "$(field "$SANDBOX/ssh_config" "$h" identitiesonly)"
	check "$h: exactly one identity, bit-hclaro" "bit-hclaro" \
		"$(field "$SANDBOX/ssh_config" "$h" identityfile | basenames)"
done
for h in foo.bitbucket.org altssh.bitbucket.org bitbucket.com ssh.bitbucket.org.evil.example example.com; do
	echo "$h never gets the Bitbucket key"
	case " $(field "$SANDBOX/ssh_config" "$h" identityfile | basenames) " in
	*" bit-hclaro "*) fail "$h: bit-hclaro is not configured" "no bit-hclaro" "bit-hclaro" ;;
	*) pass "$h: bit-hclaro is not configured" ;;
	esac
done
echo "github.com is unchanged"
check "github.com: hostname" "github.com" "$(field "$SANDBOX/ssh_config" github.com hostname)"
check "github.com: identity" "github-hlclarog" "$(field "$SANDBOX/ssh_config" github.com identityfile | basenames)"
echo "tools/git/config resolves exactly like ssh/config"
for h in github.com bitbucket.org ssh.bitbucket.org foo.bitbucket.org; do
	check "$h: same ssh -G output" \
		"$(ssh -G -F "$SANDBOX/ssh_config" "$h" 2>&1)" "$(ssh -G -F "$SANDBOX/reference_config" "$h" 2>&1)"
done

echo
echo "$tests_run tests, $tests_failed failed"
[ "$tests_failed" -eq 0 ]

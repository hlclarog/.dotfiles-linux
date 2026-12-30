export DOTFILES_PATH="$HOME/.dotfiles"
export DOTLY_PATH="$DOTFILES_PATH/modules/dotly"

# This file replaces the one rustup writes, so cargo has to be sourced here.
[ -f "$HOME/.cargo/env" ] && . "$HOME/.cargo/env"

# Non-interactive sessions (mosh and the Moshi app start mosh-server through
# `ssh host mosh-server ...`) read only this file, so Homebrew's bin has to be on
# PATH here or mosh-server is not found. ZSHENV_BREW_BINS is a test override.
for zshenv_brew_bin in ${=ZSHENV_BREW_BINS:-/home/linuxbrew/.linuxbrew/bin /opt/homebrew/bin}; do
	[ -d "$zshenv_brew_bin" ] || continue
	case ":$PATH:" in
	*":$zshenv_brew_bin:"*) ;;
	*) PATH="$zshenv_brew_bin:$PATH" ;;
	esac
done
unset zshenv_brew_bin
export PATH

# Pi shows inline images only when it can tell the terminal speaks Kitty
# graphics. Over plain SSH it sees no terminal hint, so say so here -- but not
# inside herdr (HERDR_ENV is set in its panes), where Pi already detects kitty.
# A PI_IMAGE_PROTOCOL that is already set, even to an empty string, is never
# overwritten, so an explicit choice (none, iterm2, auto) always wins.
if [ -z "${PI_IMAGE_PROTOCOL+set}" ] && [ -z "${HERDR_ENV:-}" ] &&
	{ [ -n "${SSH_CONNECTION:-}" ] || [ -n "${SSH_TTY:-}" ]; }; then
	export PI_IMAGE_PROTOCOL=kitty
fi

# Same for hyperlinks: with no terminal hint over SSH, Pi turns OSC 8 links off,
# so its markdown and file links are plain text. Same condition and the same
# never-overwrite rule (PI_HYPERLINKS=0 opts out).
if [ -z "${PI_HYPERLINKS+set}" ] && [ -z "${HERDR_ENV:-}" ] &&
	{ [ -n "${SSH_CONNECTION:-}" ] || [ -n "${SSH_TTY:-}" ]; }; then
	export PI_HYPERLINKS=1
fi

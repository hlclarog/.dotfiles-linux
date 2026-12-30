<h1 align="center">
  .dotfiles created using <a href="https://github.com/CodelyTV/dotly">🌚 dotly</a>
</h1>

One unattended restore rebuilds the whole environment on WSL or on a Linux
server VM: shell, prompt, atuin, herdr, the agents (Claude Code, Codex,
opencode, Pi) and their integrations. Logins and keys stay manual, guided by
`scripts/post-restore-secrets`. Deep detail lives in
[`doc/INSTALL.md`](doc/INSTALL.md); this page is the checklist.

## Pick your path

| You are setting up | Follow |
|---|---|
| A new Linux server VM (Ubuntu 24.04, e.g. under UTM) | [New Linux server VM](#new-linux-server-vm) |
| A new WSL instance | [New WSL instance](#new-wsl-instance) |
| The Mac that hosts the VM, so it runs 24/7 | [Mac host for the VM](#mac-host-for-the-vm) |
| A machine that is already restored | [Keep a machine current](#keep-a-machine-current) |

---

## New Linux server VM

**1. Bootstrap the fresh system.** Download the standalone script and run it
as your normal user (it asks for sudo once):

```bash
curl -fsSLo bootstrap-linux https://raw.githubusercontent.com/hlclarog/.dotfiles-linux/master/scripts/bootstrap-linux && bash bootstrap-linux
```

It installs the apt prerequisites, grows the root LVM volume to the whole
disk, sets up zram swap, makes the kernel reboot after a panic, starts the
QEMU guest agent, sets the time zone, enables sshd and installs Homebrew. It
never clones the repository. At the end it asks
**"Launch Dotly's restorer now? [y/N]"**: answer **y** and continue with step 2.

| Option | Effect |
|---|---|
| `--check` | Only report each step; exits 1 while something is pending |
| `--skip-brew` | Skip the Homebrew install |
| `--timezone <Zone>` | Time zone to set (default `America/Bogota`) |

**2. Answer the restorer prompts.**

| Prompt | Answer |
|---|---|
| Where do you want your dotfiles to be located? | **Enter** (`~/.dotfiles`) |
| From where you want to install your dotfiles | **GitHub** |
| Which is your github user? | `hlclarog` |
| Which is your github repository? | `.dotfiles-linux` |
| Do you want to setup remote SSH origin url? | **Y** |
| sudo password | your password |
| Do you want to import previous installed packages? | **Y** (installs the apt list) |

If `bootstrap-linux` was skipped or the restorer was declined, run the
restorer by hand. Add `--continue` only when `~/.dotfiles` already exists:

```bash
bash <(curl -s https://raw.githubusercontent.com/CodelyTV/dotly/HEAD/restorer) --continue
```

**3. Log out and back in**, so the login shell (Homebrew's zsh) applies.

**4. Logins and keys:** see [After the restore](#after-the-restore-logins-and-keys).

## New WSL instance

In **Windows PowerShell**:

```powershell
wsl --install -d Ubuntu-24.04 --name gentleman
```

Inside the new instance, run the same `bootstrap-linux` command as for a VM.
On WSL it skips the server-only steps (disk, zram, panic, guest agent, time
zone) and still installs the prerequisites and Homebrew. Then answer the
restorer prompts in the table above, close the terminal, open it again, and
continue with the logins.

> Two WSL instances share one network. On a second, test instance, sshd
> (port 22) and `engram-serve` (port 7438) cannot start while the first
> instance holds those ports. That is expected, not a restore failure.

## After the restore: logins and keys

```bash
~/.dotfiles/scripts/post-restore-secrets              # guided: checks each step, offers to run it
~/.dotfiles/scripts/post-restore-secrets --check      # status table only; exits 1 while something is pending
~/.dotfiles/scripts/post-restore-secrets --menu       # interactive: pick a step, or switch its account
~/.dotfiles/scripts/post-restore-secrets --no-accounts # skip the account probes (faster, no ACCOUNT column)
POST_RESTORE_ONLY=claude ~/.dotfiles/scripts/post-restore-secrets   # one step
```

Every mode shows an ACCOUNT column: which GitHub user, email or account each
step is currently logged in as, so having a personal and a work machine (or
account) never leaves you guessing which one is active. `--menu` adds a
numbered prompt to run a pending step or, for one already configured, offer
to switch its account.

| Step | What you do |
|---|---|
| `gh` | Open the printed URL on any browser and type the one-time code |
| `ssh:<host>` | One row per key in `ssh/config` (e.g. `ssh:github.com`); creates it and uploads the GitHub one with `gh` |
| `pi` | In Pi: `/login` → OpenAI ChatGPT → paste the final redirect URL → `/quit` |
| `claude` | Browser login; then it registers the CodeGraph MCP server |
| `codex` | Device code, like `gh` |
| `opencode` | Log in to the provider you use |
| `engram-cloud` | Optional: server URL and token (the token is never echoed) |
| `tailscale` | Linux servers only: install, `sudo tailscale up`, operator; then disable key expiry in the admin console |
| `zerotier` | Optional fallback to Tailscale; defaults to no |
| `sshd` | Keys-only SSH. Keep a second session open until a new login still works |
| `shell` | Sets the login shell to Homebrew's zsh if it is not yet |
| `moshi` | Optional: pairing commands for the Moshi phone app |

GitHub and Bitbucket only allow one account signed in per machine at a time,
so keep one SSH key per host and label each with its account (`personal`,
`work`) when `--menu` asks for a label -- that label is how the ACCOUNT
column tells your keys apart later. Run a single key with
`POST_RESTORE_ONLY=ssh:bitbucket.org`. `--menu` never logs Tailscale out by
itself: switching tailnets drops every Tailscale connection, including an
SSH session running over one, so that switch has to happen from the
machine's console or a LAN session instead.

For Moshi terminal access from outside the office, register the host with its
Tailscale name, never a LAN IP:

```bash
moshi-hook host setup --host <machine>.<tailnet>.ts.net --user "$(id -un)" --port 22 --name <machine>
```

## Mac host for the VM

On the Mac itself (Monterey or later), once:

```bash
git clone https://github.com/hlclarog/.dotfiles-linux.git ~/.dotfiles
~/.dotfiles/scripts/setup-mac-vm-host --vm sandbox-imac-hclaro-vm           # applies what it can
~/.dotfiles/scripts/setup-mac-vm-host --vm sandbox-imac-hclaro-vm --check   # status only
```

It disables sleep, restarts after a power cut or a freeze, and loads a
LaunchAgent watchdog that starts or resumes the VM every 5 minutes. Then, by
hand: **System Preferences → Users & Groups → Login Options → Automatic
login** (FileVault must be off). Test with `sudo reboot`: about 3 minutes later
`ssh sandbox-imac` should work. `touch ~/.utm-autostart-disabled` pauses the
watchdog; the log is `~/Library/Logs/utm-autostart.log`.

## Keep a machine current

```bash
cd ~/.dotfiles && git pull
dot self install                                     # re-run every restoration script; safe to repeat
~/.dotfiles/scripts/post-restore-secrets --check     # anything left to do by hand
~/.dotfiles/scripts/bootstrap-linux --check          # Linux servers: system-level settings
up                                                   # update every package manager (brew, npm, cargo...)
upall                                                # packages, Pi core/extensions/models, local bridge patch, Pi profile models, agent integrations
```

`upall` runs updates serially and stops at the first failure; it does not pull
Git changes. Its `Pi profile models` stage runs `scripts/upgrade-pi-models
--if-present`, which moves superseded model ids in the local Pi profile
registry to their newest version (skipped when Pi profiles were never
restored); it only rewrites model ids and never adds profiles, so restart Pi and reapply the
active profile with `/gentle:profiles` afterwards. Pinned Pi extensions may not be upgraded
by `pi update --extensions`. The bridge patch is a local 1M-context
workaround, not an upstream fix; restart Pi after package updates to load
changes. After package updates, `upall` also warns if a Homebrew-managed Herdr
CLI differs from its running server. Homebrew intentionally leaves compatible
older servers running to preserve pane processes; the warning does not stop or
restart anything. If you choose to reconnect, first stop all agents, then run
`herdr server stop` and `herdr` as separate commands from a terminal outside
Herdr: stopping the server terminates pane processes, including an invoking
shell inside Herdr. Absent Herdr or unavailable status is ignored. Last,
`upall` reruns `restoration_scripts/12-agent-integrations.sh`, which brings
Herdr's integrations up to date for the agents installed on the machine and
then reinstalls moshi-hook's hooks and restarts its daemon, because any
agent-tool upgrade can leave them outdated without warning. The same script
adds Codex's engram plugin when it is missing. Its warnings do not fail `upall`.
`up` remains the package-manager-only shortcut.

`dot self install` also regenerates the agent assets from
`os/linux/gentle-ai/state.json`, reinstalls stale herdr and Moshi hooks, and
repairs anything the repository changed since the last run.

## Gentle Shell on new and existing VMs

New VMs get the `gentle-shell` command automatically during `dot self install`,
through `08-shell.sh` after Pi restoration. On an existing VM, after downloading
these dotfiles, run only the targeted migration:

```bash
~/.dotfiles/scripts/restore-gentle-shell
~/.dotfiles/scripts/restore-gentle-shell --check   # read-only readiness check
gentle-shell --version
gentle-shell                                    # start in your project
```

The dotfiles wrapper defaults to `--link`: it reuses your Pi sign-ins, sessions,
models and `~/.pi/gentle-ai` profiles. No second global npm installation, isolated
home setup, or credential copying is needed. Requirements are Node >=22.19.0,
Pi >=1.2.0 and an installed `gentle-pi` launcher. Migration updates an older
managed Pi and installs `npm:gentle-pi@latest` only when its launcher is missing;
a populated launcher is reused. Intentional npm package pins and an occupied
`~/.local/bin/gentle-shell` are rejected rather than overwritten. Rerunning is
safe. `--check` never installs, updates, or creates links.

The wrapper prefers fnm's default Node and your managed Pi; an explicit
`GENTLE_SHELL_PI` is respected. Launcher home flags (`--link`, `--isolated`,
`--home`) still work. Native `home`, `upgrade` and `self-uninstall` commands pass
through unchanged; do not use `upgrade`/`self-uninstall` for this Pi-managed
installation. Keep using `upall` or `pi update --extensions` for updates.
The command must be on PATH (`~/.local/bin`, already in these dotfiles).
Restart Pi yourself after package updates; migration never closes your sessions.

## ego lite browser on WSL

[ego lite](https://lite.ego.app/) is a Windows-only Chromium browser for
agents. On WSL, `dot self install` links `~/.local/bin/ego-browser`, a wrapper
around the newest installed `ego-browser.exe`, and the `ego-browser` Pi skill,
which teaches agents the WSL rules (Windows paths for script files, WSL dev
servers reachable as `localhost`). Install ego lite on Windows and finish its
onboarding once, then check with `ego-browser --version`.

ego lite rejects elevated callers. SSH sessions (herdr, Pi) inherit the distro's
boot session, which the S4U keepalive task starts with a full admin token, so
the wrapper switches to a non-elevated WSL interop session (a terminal tab,
Docker Desktop's proxy). If none exists it says so: open one WSL tab from a
non-elevated Windows Terminal profile. `EGO_BROWSER_KEEP_INTEROP=1` disables the
switch; `EGO_LITE_APP_DIR` overrides the install directory. There is no Linux
build, so Linux VMs need a headless browser instead.

## Pi inline images from Windows

Windows ConPTY drops Kitty graphics, so only WezTerm over SSH domains shows them
(Windows Terminal cannot). `config/wezterm/wezterm.lua` opens `SSH:sandbox-wsl`
(active) and `SSH:sandbox-imac` tabs at startup, and `+` (or CTRL+SHIFT+T) opens
`sandbox-wsl` from any tab; both domains reuse the Windows ssh config entries
behind the `vm-wsl` and `vm-imac` aliases. Those aliases themselves go through
ConPTY, so run `herdr` inside a WezTerm tab. Ctrl+click opens links in the
Windows browser, also inside herdr and Pi (Shift+click still selects text).
On WSL, a plain click on a Pi text hyperlink (fullscreen mode) opens the Windows
browser through `bin/xdg-open`; the iMac VM has no such route.

On WSL, the `pi` and `gentle-shell` (`pigs`) functions add `powershell.exe` to
`PATH` when it is missing and, when the inherited Windows interop is elevated,
switch to a non-elevated one, for Pi and what it starts only. Ctrl+V / Alt+V image paste then works over SSH while a
non-elevated `wsl.exe` is open on the Windows desktop (`PI_KEEP_INTEROP=1` opts
out). `scripts/setup-wsl-desktop-interop` registers a logon task that keeps one
open (`--check`, `--start`, `--remove`; run it by hand, not from `upall`).

Copy the file to `%USERPROFILE%\.wezterm.lua` (it overwrites an existing one);
details in
[doc/INSTALL.md](doc/INSTALL.md#inline-images-in-pi-from-windows-wezterm).

## Pi model profiles

Switch in Pi with `/gentle:profiles`. A fresh restore installs all six and
activates `claude-medium`.

| Profile | Use it for |
|---|---|
| `claude-low`, `codex-low` | Saving subscription quota |
| `claude-medium`, `codex-medium` | Everyday work |
| `claude-high`, `codex-high` | The last days before a quota reset: every role at max effort. Switch back afterwards |

To add missing profiles to an existing registry (it never changes the active
one and keeps a private backup): `~/.dotfiles/scripts/restore-pi-profiles`.
Add `--replace` only to overwrite a profile that differs from the repository.

## Troubleshooting

| Symptom | Fix |
|---|---|
| `.exe` files fail in WSL with `Exec format error` | Starting another WSL instance can drop the Windows interop registration. Run `wsl --shutdown` from PowerShell and open WSL again |
| Moshi hooks missing | `moshi-hook doctor` (0.4+) lists each agent; `dot self install` reinstalls them |
| New shells print `compinit: function definition file not found` after a `brew upgrade` | `.zshrc` repairs a stale `FPATH` by itself: open a new shell, or run `unset FPATH; exec zsh` in one that predates the fix |
| zim modules broken after a restore | In zsh: `rm -r "$DOTFILES_PATH/shell/zsh/.zim"`, then `dot self install` |
| The restorer said "restored" but a later script never ran | Check `~/dotly.log`: every script logs an `Executing afterinstall` line |

More: [`doc/INSTALL.md`](doc/INSTALL.md), especially
[Gotchas worth knowing](doc/INSTALL.md#gotchas-worth-knowing) and
[Verify](doc/INSTALL.md#verify).

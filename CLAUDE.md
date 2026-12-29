# Working on this repository

Notes for anyone changing these dotfiles, human or AI. Everything here has to
stay maintainable by hand: plain tools, no generated code nobody can read, and
checks that run the same locally and in CI.

## Code guidelines

`CODE_GUIDELINES.md` is binding for every source file: readability first,
Clean Code, explicit over implicit, vertical over horizontal code, blocks
always spelled out, formatters and tests. Follow
it, also where the surrounding code doesn't yet; only a review that explicitly
says otherwise overrides a rule, and only for that case.

## Layout

| Path | What it holds |
|---|---|
| `flake.nix` | The Home Manager configurations, `nix fmt`, and the devShell with the check tools |
| `home-manager/` | Nix modules: `headless`, `desktop`, `dev`, `theme` |
| `pkgs/` | Small packages; `pkgs/scripts/` are the scripts built into commands (`pkgs/default.nix`) |
| `config/` | Configuration files linked into `~/.config`; `config/quickshell/menus` holds the Quickshell UI and its helper scripts |
| `system/` | The root side on Arch Linux: package lists and `setup.sh` |
| `tests/` | Unit tests of the Python scripts |

## Shell or Python

New scripts and rewrites follow these rules:

- **Python** for anything that parses output, computes, keeps state, handles
  files or runs several processes at once. Examples: `screenshot.py`,
  `shutdown.py`, `backlight.py`, `monitor-caps.py`, `scan.py`,
  `pkgs/scripts/discord-call-logs.py`.
- **Shell** (Bash) for short glue that mostly runs one or two commands, e.g.
  `toggle.sh`, `ipc.sh`, `paste.sh`, `osk.sh`, `stay-awake.sh`.
- **Shell, always**, where Python can't be counted on:
  - `install.sh` bootstraps a fresh machine (`curl … | bash`) and
    `system/setup.sh` runs before the session packages, which bring Python, are
    installed.
  - `system/bluetooth-address.sh`, `system/power-saver-cpu.sh`,
    `system/fuse-before-sleep.sh` and
    `system/download-updates.sh` run as root from `/usr/local/lib`, outside
    of Nix.
  - `system/wireguard-dns.sh` runs as root from NetworkManager's
    dispatcher, outside of Nix, too.
    The exception is `system/touchpad-edge-motion.py`: it has to read binary
    input events, and its step in `setup.sh` runs after the session packages.
  - `pkgs/scripts/lock-screen.sh` is the lock screen: it stays as it is unless
    it can be tested on a real touch device.

## Python

- Only the standard library, apart from what a script's environment provides
  on purpose: PyGObject from the system (`python-gobject` in
  `system/packages/session.txt`), the calendar libraries from
  `quickshell-calendar-python` (`pkgs/default.nix`).
- Interpreter: the helpers in `config/quickshell/menus` run with the system's
  `python3` (`#!/usr/bin/env python3`). Commands in `pkgs/scripts` are built
  with `pkgs.writers.writePython3Bin` (no shebang in the file, `doCheck =
  false`: ruff and pyright check them here instead of flake8). Both are
  Python 3.14.
- Shape of a script, as in `backlight.py` or `screenshot.py`:
  - a module docstring with the usage lines and what the script is for;
    invalid arguments print it;
  - constants at the top, small functions, `main()` under
    `if __name__ == "__main__"`, so the tests can import the file;
  - `subprocess.run([...], check=False)` with a list of arguments, never
    `shell=True` (unless running a command the caller passed as a string, as
    `shutdown.py` does);
  - `pathlib.Path` for files, `os.environ.get(...) or default` for XDG paths.
- Every script starts with `# pyright: strict` and has type annotations
  (`CODE_GUIDELINES.md`); `pyrightconfig.json` checks in strict mode, too.
  Where pygobject-stubs leave a GLib/Gio function untyped, that one call
  gets `# pyright: ignore[reportUnknownMemberType]` with a comment above it.
- The GLib helpers share `portal.py` (the file chooser) and
  `notifications.py` (notifications with actions over D-Bus).
- Comments say why, not what, and the interface a script offers to QML or Lua
  (its arguments and output) stays documented in its docstring. When renaming
  a script, update every caller (`grep -rn name.sh`), including comments.

## Checks

`./check.sh` runs everything CI runs (`.github/workflows/install.yml`); the
tools come from the flake's devShell, so they have the versions in
`flake.lock`. `nix develop` gives a shell with the same tools.

| Step | Fix |
|---|---|
| nixfmt, statix, deadnix | `nix fmt`; statix and deadnix by hand |
| shellcheck | by hand |
| shfmt (`.editorconfig`) | `shfmt --write .` |
| ruff, ruff format (`ruff.toml`) | `ruff check --fix .`, `ruff format .` |
| stylua (`stylua.toml`) | `stylua .` |
| pyright (`pyrightconfig.json`) | by hand |
| Python tests (`tests/`) | by hand |
| qmlformat | `git ls-files -z '*.qml' \| xargs -0 qmlformat -i` |
| qmllint (syntax only) | by hand |

`.github/check-flake.sh` evaluates the flake and every Home Manager
configuration. `git config core.hooksPath .githooks` runs `check.sh` before
each commit.

## Tests

- `tests/test_<script>.py` with `unittest`, run by
  `python3 -m unittest discover -s tests -t tests` (in `nix develop`).
- `tests/helpers.py`'s `load("path/to/script.py")` imports a script by its
  path, also one with a dash in its name.
- Test the pure parts: parsing, arithmetic, file handling in a temporary
  directory. What needs the desktop (Hyprland, notifications, devices) is
  tried by hand.

## README

`README.md` is a short overview for visitors: what the setup is, how to
install and use it, the keybindings and the TODO list. Don't describe a new
feature or detail there for each change; comments and the pull request
document it. Change the README only when something in it becomes wrong, to
remove a TODO that's done, or when asked to.

## Commits and pull requests

The rules in `config/claude/CLAUDE.md` apply (branches and pull requests, PR
description, no private data). Write comments, docs and commit messages in
English, and don't name the owner's own apps, games or hardware in them.

Commit subjects and PR titles follow one schema, `Area: what changes`:

- **Area**: the part of the setup the change is about, as the user knows it,
  e.g. `Shell`, `Bar`, `Battery menu`, `Power menu`, `Calendar`, `Updates`,
  `Flatpak`, `Wake-on-LAN`, `README`, `Claude`. Not a file or command name
  (`Wake-on-LAN`, not `wake-pc`).
- **What changes**: a short phrase in lowercase (names keep their case),
  without a final period, that says what the change does or brings, e.g.
  `Shell: load the zsh plugins from compiled .zwc files`,
  `Battery menu: list wireless devices while they charge`.
- A pull request's title is the subject of its commit. Pull requests are
  squash-merged, and GitHub takes the subject of a single commit, not the
  title, so the commit has to have it already.

Exceptions: the weekly lock update (`🩹 Update flake.lock`), single
flake input updates (`Update the player's flake input to …`) and
Dependabot's `Bump …` keep their own form.

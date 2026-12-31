# sway98

**Windows 98 look for Arch Linux + Sway — installed by one command, removed by another.**

sway98 is not another theme: it is the orchestration layer around
[Chicago95](https://github.com/grassmunk/Chicago95) that turns a fresh Arch +
Sway install into a convincing Windows 98 workstation, and — the part most rice
guides skip — records every change in a manifest so `./uninstall.sh` puts your
system back exactly as it was.

```
git clone https://github.com/thweki/sway98 && cd sway98
./install.sh --dry-run          # see every change, touch nothing
./install.sh                    # pick modules, install, done
./uninstall.sh                  # roll everything back
```

## Screenshots

![sway98 desktop](docs/screenshots/desktop.png)

*The Win98 taskbar, the DOS-coloured terminal and Chicago95's icon theme in a GTK file manager — rendered by [`tests/screenshots.sh`](tests/screenshots.sh) in a throwaway headless session, so the pictures show what the modules actually ship.*

<p align="center">
  <img src="docs/screenshots/notification.png" width="49%" alt="Win98 notification popup">
  <img src="docs/screenshots/launcher.png" width="49%" alt="Win98 launcher">
</p>

**What it changes**

Every module is optional. Nothing is preselected: you choose, module by module.

| Module | What you get | Scope |
|---|---|---|
| `theme` | Chicago95 GTK theme, icon theme and Win95 cursors | user |
| `sway` | 3px grey window frames, `#000080` focused title bars, teal `#008080` desktop, Win95 cursor | user |
| `waybar` | A Win98 taskbar along the bottom edge: raised workspace buttons, recessed tray | user |
| `gtk` | GTK 3/4 theme, icons, cursors and fonts via `settings.ini` + gsettings | user |
| `qt` | Qt 5 **and** Qt 6 applications follow the GTK theme (`QT_QPA_PLATFORMTHEME=gtk3`) | user |
| `kitty` | The DOS/VGA 16-colour terminal palette | user |
| `wofi` | Launcher with grey dialog body and recessed input field | user |
| `mako` | Notification popups in dialog style, started with the session | user |
| `swaylock` | Lock screen in title-bar blue with a grey ring | user |
| `fcitx5` | Win98 input method panel + the D-Bus environment fcitx5 needs under sway | user |
| `firefox` | Blue gradient title bar, square tabs, recessed address bar (best effort) | user |
| `fonts` | The DOS/VGA fonts that ship with Chicago95 | user |
| `flatpak` | Lets sandboxed applications see `~/.themes` and `~/.icons` | user |
| `sounds` | Windows 98 system sounds, downloaded on request (see below) | user |
| `sddm` | Windows 98 login screen | system *(planned)* |
| `plymouth` | Windows 98 boot splash | system *(planned)* |

## How it stays reversible

* **Manifest.** Every file it touches is recorded in
  `~/.local/state/sway98/manifest/` with its old hash and a copy of the old
  contents. `./uninstall.sh` replays that in reverse: commands, files, then the
  directories that were created and left empty.
* **No clobbering.** Existing configuration is never overwritten silently. The
  sway window colours go into `~/.config/sway/conf.d/sway98.conf`, which is added
  to your config as a marker-delimited `include` block (`# >>> sway98 >>>`), so
  re-running the installer cannot stack duplicate lines.
* **Dry run.** `./install.sh --dry-run --all` prints every intended change and
  writes nothing at all — not even the manifest.
* **Idempotent.** Running the installer again only writes what actually differs.

## Microsoft assets

The repository contains **no** Microsoft artwork, sounds or fonts — only the
address and checksum of the Internet Archive item that holds them:

```
modules/sounds/sources.tsv     # freedesktop name, archive.org item, path, sha1
modules/sounds/fetch-ms-sounds.sh
```

The `sounds` module offers to download them to your machine; if you decline,
nothing is downloaded and the module installs nothing. The boot and shutdown
sounds, the error chimes and the theme's font are all Microsoft copyright — keep
that in mind before publishing screenshots that contain them.

One detail worth knowing: `fetch-ms-sounds.sh` does **not** use the obvious
`https://archive.org/download/<item>/<path>` URL. That redirects to storage
nodes which drop the TLS handshake on some networks (5 out of 5 attempts failed
for us, while the same file downloaded fine from the node the metadata API
reported). The script therefore resolves `server` and `dir` through
`https://archive.org/metadata/<item>` first and verifies the sha1 afterwards.

## Requirements

Arch Linux (or a derivative — anything with `pacman`) running **Sway on
Wayland**. The installer reports missing packages and never installs them behind
your back:

```
sudo pacman -S --needed sway waybar kitty wofi mako swaylock fcitx5 fcitx5-gtk \
    fcitx5-qt gtk3 gtk4 qt5-base qt6-base ttf-liberation noto-fonts-cjk \
    ttf-jetbrains-mono-nerd libcanberra sound-theme-freedesktop
```

Optional: `paru` or `yay` for the AUR copy of Chicago95, `gum` for a nicer
module picker, `grim`/`slurp` for screenshots.

The default Chicago95 checkout is managed. It must have no tracked changes and
its HEAD must match the full pinned commit. If necessary, the installer checks
out the cached commit without fetching. If that commit is missing, it stops
rather than fetching into an existing checkout. Fresh checkouts still fetch
the configured pin. Dry runs do not change the checkout.

Set `SWAY98_THEME_SRC=/path/to/Chicago95` to use a caller-managed tree that
already contains `Theme/Chicago95`. The installer uses a complete external
tree as-is (no Git metadata needed) and leaves incomplete existing trees
untouched. A missing path is cloned at the pin.

## Options

```
./install.sh --list                  list modules and exit
./install.sh --plan --recommended    summarize a proposed installation
./install.sh --plan --all --exclude sounds,flatpak
./install.sh --status                summarize recorded installation state
./install.sh --verify                check installed files without changing them
./install.sh --dry-run --all         full rehearsal, zero side effects
./install.sh --modules theme,gtk,sway
./install.sh --recommended           the set that gives you the look fastest
./install.sh --only waybar           add or refresh a single module
./uninstall.sh --preflight           inspect edits and original backup integrity
./uninstall.sh --preflight --only gtk  check the scope of one module
./uninstall.sh --dry-run             see the rollback first
./uninstall.sh --only firefox        roll back one module
```

`--status` reads the active manifest without creating state, writing logs,
running package checks, or accessing the network. It shows each recorded
module's latest result, installer version and run time, plus unique file/link
and directory counts and the number of rollback commands. Modules with changes
but no completion record appear as `records-only`; empty or missing manifests
report no active records. It respects `SWAY98_STATE` and `XDG_STATE_HOME`.

This is a record summary, not a check of current file contents or installation
health: a recorded `installed` result can include skipped modules, and partial
uninstalls currently retain records. Archived history is excluded. `--status`
cannot be combined with module selection or `--list`.

Run `--verify` as the normal installing user, not as root. It reads the active
file manifest and compares each path with its latest installed SHA-256 hash,
so edits or missing files can be spotted before a reinstall or rollback. It
reports each path and a summary without creating logs, prompting, downloading,
running modules or contacting the desktop. It cannot be combined with
`--status`, module selection or `--list`. Exit status is 1 for changed, missing,
wrong-type or unreadable files, or an invalid/unreadable manifest; otherwise 0.
An absent or empty file manifest reports nothing to verify. Symlinks are checked
for presence and type but reported as **UNVERIFIED**, since their targets are not
stored in the manifest. A symlinked manifest is refused. Permissions, backups
and desktop settings are not checked;
a successful exit does not certify those or the symlink targets.

### Inspect a rollback

Run `./uninstall.sh --preflight` before reverting changes. The report counts
planned removals and restorations and prints only flagged paths. Read the
**INSTALLED** and **ORIGINAL** columns separately. A changed installed file
may contain edits you want to save. A missing, changed or unreadable original
means you should locate a good backup before uninstalling.

The first record determines the owner and original backup. The latest record
determines the expected installed contents. With `--only MODULE`, a **shared**
path also affects another module and a **skipped** path belongs to another
first owner. Both need review. Backups outside the configured backup tree,
paths with linked parents and incomplete originals are flagged conservatively.

The command is read only, even with `--yes`. It returns 1 for flagged paths
or unreadable or malformed records, and 0 otherwise. Link targets are not
recorded, so the summary counts unverified installed links separately.
Commands and directory records are counted without displaying or running
commands. Permissions, desktop state and later changes are outside this
check. Ordinary uninstall still runs independently. Use `--dry-run` to see
individual actions. Use `--list` separately.

`--plan` accepts the same module selections as installation, including the
plain-text interactive picker. It shows each selected module's intended changes,
scope, declared Arch packages, and dependencies. Like `--dry-run`, it assumes
dependency prompts are accepted and labels added modules. It does not apply
modules, check installed packages, download assets, or write logs or manifests.
It cannot be combined with `--list`, `--status`, or `--verify`. The summary
uses module metadata from this checkout, not an exact file diff or a guarantee
that every module can run; installation can still skip unavailable components.

`--exclude` takes a comma-separated list of exact module IDs and can be
repeated. It filters presets, explicit selections and the interactive picker,
including in `--plan` and `--dry-run`. Dependency prompts never add an excluded
module back, even with `--yes`; the installer warns if a selection needs one.
Unknown IDs are rejected before installation starts. Excluding everything
does not uninstall anything or create installer state. Use `--exclude` only
with installation, `--dry-run` or `--plan`, not with `--list`, `--status` or
`--verify`.

## Honest limitations

| Looks | Applications |
|---|---|
| **Right** | GTK 3/4 apps with Chicago95 loaded, Sway decorations, Waybar, kitty, wofi, mako, swaylock, fcitx5, Qt apps via `QT_QPA_PLATFORMTHEME=gtk3` |
| **Partly** | Qt apps (colour scheme and widgets follow GTK, but not pixel for pixel), Firefox (userChrome.css breaks on Mozilla's DOM changes), Flatpak apps before the override takes effect |
| **Not at all** | libadwaita/GNOME 4x apps — they ignore `gtk-theme-name` by design; Electron apps unless they are told to use GTK 3; X11-only apps' decorations |

Also: this is a **Sway** project. There is no Hyprland/niri support, no
Debian/Fedora packaging, and `sddm`/`plymouth` (which touch system paths) are not
implemented yet.

## Troubleshooting

See [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md). The three that bite
everyone: GTK applications only read their theme at startup (restart them),
Firefox needs a full quit (`Ctrl+Shift+Q`) rather than a window reload, and Qt
applications need a new login before `QT_QPA_PLATFORMTHEME` reaches them.

## Development

Everything is Bash; there is no build step, and the installer's only runtime
dependencies are `curl`, `git` and coreutils.

```
make check              # shellcheck, dry run, install/uninstall roundtrip
make check-upstream     # verify the exact pin with local Git fixtures
make check-real         # the same against a real Chicago95 checkout
tests/screenshots.sh    # regenerate the images in docs/screenshots/
```

`make check` needs `shellcheck` (`pacman -S shellcheck` / `apt install shellcheck`).
Every test runs against a throwaway `$HOME` under `tests/sandbox/`, so nothing on
the machine running them is modified — including the screenshot generator, which
renders a private headless sway session instead of photographing your own desktop.
Dry-run checks compare the controlled home, state, cache and data trees,
including empty directories and home caches. They also exercise the standalone
sound fetcher with network commands blocked and preview uninstall against an
installed sandbox without changing its files or manifests.
The sandbox seeds [Firefox profile fixtures](tests/fixtures/firefox/README.md)
for native, Flatpak and Snap layouts, checking installation, reinstallation and
rollback without starting Firefox or accessing the network.

The module contract (one `modules/<id>/module.sh`, optionally with `files/`) and
the invariants the test suite enforces are written down in [AGENTS.md](AGENTS.md)
(in Chinese, like the rest of the working notes). The implementation plan and the
decision log stay local to the maintainer's machine and are not part of the
repository.

## Credits

sway98 is a thin layer on other people's work. The full list with licenses is in
[CREDITS.md](CREDITS.md); the short version: **Chicago95** by grassmunk and
contributors (theme, icons, cursors, Qt colour scheme, VGA fonts), **VileR /
int10h.org** (DOS VGA fonts), plus Sway, Waybar, wofi, mako, kitty, fcitx5,
Kvantum, and the Arch Wiki.

## License

GPL-3.0-or-later — matching Chicago95. See [LICENSE](LICENSE).

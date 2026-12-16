# Using Veneer

<!-- description: Install Veneer, run your Steam and other games through Proton, Wine or natively with gamescope, and find the logs when a launch fails. -->

Veneer runs the games in your Steam library, games installed through
Heroic, and games you add yourself, through Proton, Wine or natively. It
never changes a game's files.

## Install

A [release](https://github.com/Benehiko/veneer/releases) carries a
package for Fedora, Debian and Ubuntu, and Arch Linux, each for x86-64 and
ARM64. `<version>` is the release without its leading `v`, such as
`0.1.0`.

| Distribution | x86-64 | ARM64 | Install with |
| --- | --- | --- | --- |
| Fedora | `veneer-<version>-1.x86_64.rpm` | `veneer-<version>-1.aarch64.rpm` | `sudo dnf install ./<file>` |
| Debian, Ubuntu | `veneer_<version>-1_amd64.deb` | `veneer_<version>-1_arm64.deb` | `sudo apt install ./<file>` |
| Arch Linux | `veneer-<version>-1-x86_64.pkg.tar.zst` | `veneer-<version>-1-aarch64.pkg.tar.zst` | `sudo pacman -U <file>` |

Download your package, `SHA256SUMS` and `SHA256SUMS.sigstore.json` into
one directory, and check them before you install:

```sh
cosign verify-blob SHA256SUMS \
  --bundle SHA256SUMS.sigstore.json \
  --certificate-identity 18033717+Benehiko@users.noreply.github.com \
  --certificate-oidc-issuer https://github.com/login/oauth
sha256sum -c SHA256SUMS --ignore-missing
```

`cosign` must print `Verified OK`; if it does not, install nothing from
the download.

A package puts Veneer under `/usr` and brings in the Vulkan loader. On
Fedora, Debian and Ubuntu it also installs gamescope, unless you turned
off recommended packages; on Arch, install gamescope yourself. The `.deb`
needs glibc 2.29 or later: Debian 11, Ubuntu 20.04 or newer.

On another distribution, or without root, use
`veneer-<version>-linux-x86_64.tar.gz` or `-linux-aarch64.tar.gz` from the
same release. Check it as above, then:

```sh
tar -xzf veneer-<version>-linux-x86_64.tar.gz
./veneer-<version>-linux-x86_64/install.sh
```

Here `<version>` keeps its `v`, such as `v0.1.0`. `install.sh` copies
Veneer under `~/.local`, or under the directory you pass it. It points
the menu entry at that copy, so the menu starts Veneer even when the
desktop's `PATH` lacks `~/.local/bin`, as it often does. If an icon cache
exists there, it rebuilds it, so the menu can find Veneer's icon, and it
tells a running KDE Plasma to reload its icons, so the icon shows without
logging out.

With Nix on NixOS: run `nix run .` in a clone of the repository, or add
the flake's `packages.default` to your system. On other distributions,
use a release package or tarball, or `make install`, instead. A
Nix-built program finds GPU drivers only where NixOS puts them
(`/run/opengl-driver`), so there the window fails with "No supported
SDL_GPU backend found".

From source: `make install` puts Veneer, its desktop entry and its icon
under `~/.local` (set `PREFIX` to change that).

Veneer needs a Vulkan driver. gamescope, Steam and a `bsdtar`, `7zz` or
`7z` (for OptiScaler) are optional; Veneer tells you when one is missing.

## First run

Open **Veneer** from your desktop's menu, or run `veneer`. The window lists
every game installed through Steam or
[Heroic](https://heroicgameslauncher.com). **Add game** adds any other
executable.

Run `veneer doctor` once. It lists your kernel, GPU, Vulkan driver and
gamescope, and any known problem with them.

## Play a game

Pick a game. The page shows three choices:

| Choice | What it does |
| --- | --- |
| **Runner** | Proton for Windows games, native for Linux games. Pick another Proton, a Wine binary, or download GE-Proton. |
| **Display** | Normal, or gamescope fullscreen on the screen under your cursor. Pick the resolution under **Advanced**. |
| **Upscaling** | Off, FSR or NIS (through gamescope, at a render scale you pick), or OptiScaler. |

Press **Play**. If Veneer knows the game will fail with these choices, it
says why and how to fix it beside the button, and does not start the game.
While the game starts and runs, the button shows the step (Starting,
Waiting for Steam, Running), and the line below it the runner. When the
game ends, that line says whether it closed or failed, why, and where its
log is.

**Stop** ends a game that hangs or will not close. A crashed game can leave
Wine processes running; after a launch ends, **Stop leftover processes**
ends them. `veneer stop <game>` does the same from the command line.

Choices save as you change them. Everything else sits under **Advanced**:
the resolution gamescope uses (by default, your largest screen's own),
environment variables, game arguments and gamescope arguments, and two
switches:

- **Frame rate overlay** draws DXVK's frame rate and frame-time graph
  over a DirectX 8 to 11 game, so you can see stutter as spikes. A
  `DXVK_HUD` you set yourself wins.
- **Vulkan thunk** shows only in an arm64 VM that reaches the GPU through
  Venus and has FEX's thunks installed. It lets x86 games call the native
  Vulkan driver, which is often faster, but some games fail with it:
  Onimusha: Way of the Sword never finishes loading a save. With the
  thunk on, the frame rate overlay closes the game, so Veneer refuses the
  two together. FEX has no thunk for 32-bit programs, so Veneer hides the
  switch for a game whose executable is 32-bit and leaves the thunk off.

## Proton

If no Proton is installed, the game page offers **Install Proton
Experimental**. Steam downloads it; the button shows its progress, and the
game page updates when Steam finishes. Keep Steam open meanwhile.

**Download GE-Proton** in the Runner menu fetches the latest GE-Proton,
checks it against GitHub's checksum, and installs it where Steam finds it
too. Restart Steam to see it there.

## Heroic games

Games you installed through Heroic, from Epic, GOG, Amazon or added by hand,
show beside your Steam games. Install, update and remove them in Heroic.

With **Runner** on auto, Veneer starts a game with the Proton or Wine and
the prefix you chose in Heroic, so your saves carry over. It also keeps the
game's arguments, environment variables and alternative executable from
Heroic. Change any of these in Heroic, or override them for Veneer alone on
the game's page.

Epic games sign in with the account you use in Heroic. If that fails, the
game starts offline; sign in to Epic again in Heroic to fix it.

Veneer does not sync cloud saves. Let Heroic sync them before and after you
play. Do not run one game from both launchers at once: they share a prefix.

## Wine

Choose **Choose a Wine binary…** in the Runner menu and pick a `wine`
executable. The game gets a Wine prefix of its own. Before its first launch
Veneer downloads DXVK and VKD3D-Proton, checks them, and installs them into
that prefix, so DirectX games run through Vulkan. This takes a minute once.

## OptiScaler

Set **Upscaling** to OptiScaler, then press **Download OptiScaler**, or
choose a release you extracted yourself. Press Insert in the game to open
OptiScaler's menu. See the [OptiScaler guide](optiscaler.md).

Do not use OptiScaler in online games: anti-cheat may ban you. Veneer
refuses to layer files into games that ship EasyAntiCheat or BattlEye.

## Jobs

Downloads, unpacking, setup and running games show in the jobs panel.
Press **Jobs** in the header to slide it in from the right; the button
shows how many jobs are running. Each job shows its step and, when Veneer
knows the size, a progress bar. A failed job says why. **Clear finished**
empties the list, and **Logs** opens the folder of launch logs
(`$XDG_STATE_HOME/veneer/logs`) in your file manager. Once a game has
closed or failed, its page has an **Open log** button for that game's log.

## The command line

Every feature works without the window. `veneer help` lists them all.

```sh
veneer                                   # the window
veneer list                              # every game found
veneer run "ELDEN RING" --dry-run        # print the launch; change nothing
veneer set sekiro display=gamescope upscaling=fsr scale=67
veneer set "Hell is Us" upscaling=optiscaler
veneer install-proton                    # Proton Experimental, through Steam
veneer doctor                            # what this system supports
veneer exec -- ./my-launcher --play      # another launcher, with the hooks Veneer adds
veneer set "ELDEN RING" vulkan-thunk=on  # arm64 VM: FEX's native Vulkan thunk
veneer set "ELDEN RING" hud=on           # DXVK's frame rate and frame times
```

## When something goes wrong

Each launch writes a log to `~/.local/state/veneer/logs/<game>.log`; the
launch before it is in `<game>.log.prev`. The first lines show the exact
command Veneer ran.

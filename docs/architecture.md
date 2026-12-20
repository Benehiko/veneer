# Architecture

Repository rules live in [AGENTS.md](../AGENTS.md); the roadmap in
[plan.md](plan.md).

## One binary

`veneer` is one native Linux executable, written in Zig 0.17. With no
arguments it opens the window; with a command it runs headless, so every
feature can be tested and scripted without the GUI (`veneer help`).

The build also produces `veneer-inject.exe`, a Windows PE that runs inside
Proton or Wine to start a game suspended and load DLLs into it. It is the
only code that runs under Wine.

```mermaid
flowchart LR
    UI[window / CLI] --> Lib[library + cache]
    UI --> Cfg[per-game choices]
    UI --> Compat[probes + rules]
    UI --> L[launcher]
    L --> C[compose]
    C --> Runner[Proton / Wine / native]
    C --> GS[gamescope argv]
    C --> Hooks[env, overlay, inject, OptiScaler]
    C --> P[plan: argv + env + cwd]
    P --> X[execute: spawn, log, wait]
```

`compose` gathers what a launch needs from the system (Proton builds,
gamescope's flags, the screen size, staged files). `plan.build` turns that
into argv, environment and working directory. It is pure and carries most
of the launch tests. `execute` spawns the result and logs it.
`--dry-run` stops after `plan.build` and writes nothing.

## Layout

| Path | What |
| --- | --- |
| `src/main.zig`, `src/cli.zig`, `src/commands.zig` | entry point, argument parsing, one function per command |
| `src/paths.zig` | XDG directories |
| `src/library/vdf.zig` | text VDF/ACF parser |
| `src/library/appinfo.zig` | Steam's binary app info: the 256 shards in `appcache/appinfo/appinfo_XX.vdf` (v42), or the older single `appcache/appinfo.vdf` (v27–v29): names, app types, launch entries |
| `src/library/steam.zig` | Steam roots, `libraryfolders.vdf`, app manifests, compat-tool mapping, cover art |
| `src/library/heroic.zig` | games installed through Heroic: its stores' lists, per-game settings and cached cover art |
| `src/library/manual.zig` | games the player adds, in `library.zon` |
| `src/library/cache.zig` | the last scan, so the window opens at once |
| `src/runner/proton.zig` | Proton discovery and Steam's tool aliases |
| `src/runner/ge_proton.zig` | GE-Proton download, digest check and safe unpacking of `.tar.gz` and `.tar.zst` |
| `src/runner/steam_install.zig` | following an install Steam runs, through its app manifest |
| `src/runner/steam_runtime.zig` | the Steam Linux Runtime a Proton build asks for, and its entry point |
| `src/runner/translators.zig` | DXVK and VKD3D-Proton in Veneer's own Wine prefixes |
| `src/jobs.zig` | the job board: each download, unpack, setup and launch, its step and progress |
| `src/download.zig` | HTTPS downloads that stream to a file, hash as they go, and report bytes |
| `src/launch/steam_overlay.zig` | the variables that load Steam's overlay |
| `src/gui/theme.zig` | the arcade theme, matching the website |
| `src/config/` | per-game choices, global settings, the ZON file helper |
| `src/launch/` | `compose`, `plan`, `gamescope`, `display`, `steam_client`, `execute`, `launcher` |
| `src/launch/legendary.zig` | an Epic game's sign-in arguments, from the Legendary that Heroic ships |
| `src/hooks/overlay.zig` | the private overlay mount (`veneer __overlay`) |
| `src/hooks/optiscaler.zig` | staging an OptiScaler release into a game's overlay |
| `src/hooks/anticheat.zig` | EasyAntiCheat and BattlEye detection |
| `src/hooks/localfs.zig` | finding a prefix on a network filesystem, and preloading the shim for it |
| `src/localfs/` | `libveneer-localfs.so`, which shows Wine a network filesystem as a local one |
| `src/hooks/preload.zig` | the per-architecture shim libraries beside `veneer`, and merging them into `LD_PRELOAD` |
| `src/hooks/venus.zig` | detecting a Venus guest, and its shim and Vulkan thunk hooks |
| `src/venus/` | `libveneer-venus.so`, which makes the Venus driver's mutexes spin before they sleep |
| `src/launch/ea_app.zig` | the EA app setup an EA launcher URL needs, from the game's install script |
| `src/optiscaler/` | pinned releases, download and checksum, unpacking with the host's `bsdtar`, `7zz` or `7z` |
| `src/inject/` | `veneer-inject.exe` and the variables it reads |
| `src/compat/` | system probes (`facts`, `vulkan`) and the rule engine |
| `src/gui/` | the dvui window (`app.zig`), its pure model (`model.zig`), and the libc environment copy it makes before SDL starts (`libc_environ.zig`) |
| `data/compat.tsv` | compatibility rules, each with its source |
| `data/optiscaler.tsv` | OptiScaler releases Veneer will install, with their SHA-256 |
| `data/translators.tsv` | DXVK and VKD3D-Proton releases Veneer will install, with their SHA-256 |
| `patches/dxvk/`, `patches/vkd3d-proton/` | Veneer's changes to DXVK and VKD3D-Proton for Venus on MoltenVK; see [translators.md](translators.md) |
| `tools/build-translators.sh` | builds the patched releases (`make translators`) |
| `tools/install-veneer-proton.sh` | installs them in a copy of Proton named `veneer-proton` (`make veneer-proton`) |
| `data/veneer.desktop`, `data/veneer.svg` | the desktop entry and icon |
| `data/veneer.png` | the icon at 256 px, embedded as the window icon; `make icon` renders it from the SVG |
| `packaging/nfpm.yaml` | the RPM, `.deb` and Arch packages `make release` builds |

## Where Veneer keeps its files

Nothing goes in a game's install.

| Path | Holds |
| --- | --- |
| `$XDG_CONFIG_HOME/veneer/settings.zon` | global settings: the OptiScaler release folder |
| `$XDG_CONFIG_HOME/veneer/library.zon` | games added by hand |
| `$XDG_CONFIG_HOME/veneer/games/<id>.zon` | each game's choices |
| `$XDG_DATA_HOME/veneer/prefixes/<id>` | Wine prefixes for games that have none from Steam or Heroic |
| `$XDG_DATA_HOME/veneer/translators/<name>-<tag>` | unpacked DXVK and VKD3D-Proton releases |
| `$XDG_DATA_HOME/veneer/overlay/<id>/{upper,work}` | each game's overlay layer |
| `$XDG_DATA_HOME/veneer/fex-vulkan-thunk.json` | the FEX config that turns on the Vulkan thunk in a Venus guest |
| `$XDG_CACHE_HOME/veneer/library.zon` | the last library scan |
| `$XDG_STATE_HOME/veneer/logs/<id>.log` | the last launch, and `.prev` before it |
| `$XDG_STATE_HOME/veneer/logs/<id>.ea-setup.log` | the last EA app setup, and `.prev` before it |

Config files are ZON: `std.zon` reads and writes them, so they cost no
dependency.

## Library

- **Steam roots:** `~/.local/share/Steam`, `~/.steam/steam` and Flatpak's
  `~/.var/app/com.valvesoftware.Steam/data/Steam`. Each root's
  `steamapps/libraryfolders.vdf` lists its libraries; libraries named twice
  are scanned once.
- **Games:** every `appmanifest_*.acf` whose `StateFlags` has the installed
  bit. Steam's app info supplies the name, the app type (only games,
  applications, demos and betas are listed) and the launch entry for the
  platform, skipping beta-branch entries. An entry that is a launcher URL,
  such as EA's `steam2ea://launchgame/<appid>?…` or `link2ea://…`, is kept
  as the URL and runs in the install directory: Proton's `steam.exe` opens
  it with `ShellExecute` only when the command line starts with the URL.
- **Platform:** an explicit compat-tool mapping means Windows (a Steam Linux
  Runtime mapping means Linux); otherwise a Linux entry in `oslist` means
  native; otherwise Windows.
- **Cover art:** under `appcache/librarycache`, the first of
  `library_600x900.jpg`, `library_capsule.jpg`, `library_header.jpg` and
  `header.jpg` found in `<appid>/`, the older flat `<appid>_<name>`, or a
  hashed subfolder of `<appid>/`, which newer Steam clients use.
- **Heroic:** `$XDG_CONFIG_HOME/heroic` and Flatpak's
  `~/.var/app/com.heroicgameslauncher.hgl/config/heroic`. Epic, GOG and
  Amazon games come from each store's `installed.json`, and games the
  player added from `sideload_apps/library.json`. A game whose folder is
  gone, a DLC or a macOS build is left out. The executable comes from
  Legendary's list for Epic, the primary task in `goggame-<id>.info` (or
  `start.sh` on Linux) for GOG, and `fuel.json` for Amazon; Veneer finds it
  on disk whatever its case. Cover art is the copy Heroic cached, named by
  the SHA-256 of its URL. Ids are `epic:`, `gog:`, `amazon:` or `sideload:`
  and the store's own id.
- **Added games:** the executable's header decides the platform (`MZ` is
  Windows; ELF or `#!` is Linux). The id is a hash of the path.

## Runners

| Choice | Meaning |
| --- | --- |
| `auto` | for a Heroic game, the Proton or Wine Heroic uses for it; otherwise Steam's mapping for the app (`CompatToolMapping` in `config/config.vdf`), then the global default, then the newest official numbered Proton; Linux games run natively |
| a Proton name | a directory name or internal name from `compatibilitytools.d`, `/usr/share/steam/compatibilitytools.d`, any library's `steamapps/common` or Heroic's `tools/proton` |
| `native` | Linux games only; Steam games run through the scout runtime's `run.sh` when present |
| a path to `wine` | Wine with a prefix of the game's own, or Heroic's when Heroic runs the game with Wine |

Steam games run as Steam runs them: the `proton` script with
`waitforexitandrun` and the `STEAM_COMPAT_*` variables, in the game's own
`compatdata` prefix. `STEAM_COMPAT_SHADER_PATH` and
`STEAM_COMPAT_TRANSCODED_MEDIA_PATH` name the library's
`shadercache/<appid>`, and `STEAM_COMPAT_MEDIA_PATH` its `fozmediav1`, so
Proton plays the game's videos from Steam's transcoded copies. A Proton
build whose `toolmanifest.vdf` sets `require_tool_appid` runs inside that
Steam Linux Runtime: Veneer finds the runtime's app manifest in any
library, prefixes the runtime manifest's `commandline` (such as
`_v2-entry-point --verb=waitforexitandrun --`), and sets
`STEAM_COMPAT_TOOL_PATHS` to Proton's directory and the runtime's. If the
runtime is not installed, Veneer warns and runs Proton without it. Veneer also sets what Steam sets for its overlay:
both `gameoverlayrenderer.so` builds in `LD_PRELOAD` (after any the player
already has), `SteamOverlayGameId`, and
`ENABLE_VK_LAYER_VALVE_steam_overlay_1=1` for Steam's Vulkan overlay layer. Games you add get a prefix under
`$XDG_DATA_HOME/veneer/prefixes`. Steam games need the client, signed in,
for their DRM, so Veneer starts `steam -silent` first if `~/.steam/steam.pid`
names no running Steam. It then waits, up to 3 minutes, until a line Steam
adds to `logs/connection_log.txt` reports `Logged On`, since Steam may
update itself first and a game started before sign-in reports you signed
out. If Steam is already running but its last state is not `Logged On`, as
while it reconnects, Veneer waits up to a minute. Past either limit it warns
and starts the game anyway, which keeps offline mode working. `veneer install-proton` and the window's button send
`steam://install/1493710` (Proton Experimental) to Steam, then follow the
install every two seconds through `appmanifest_1493710.acf` in any
library: `BytesDownloaded` of `BytesToDownload` while it downloads,
`BytesStaged` of `BytesToStage` while it installs, and paused while
`StateFlags` has the update-paused bit (512). The install is done when
`StateFlags` has the installed bit (4) and none of update-required (2),
update-running (256), update-paused (512) or update-started (1024). The
window then rescans; if no manifest appears within five minutes, Veneer
says so and stops following.

### Heroic games

Veneer reads a game's settings from Heroic's `GamesConfig/<id>.json`, with
`config.json` for what that leaves out: the Wine prefix, the Proton or Wine
build, another executable, arguments and environment variables. The game
thus keeps the saves it made under Heroic. Heroic's prefix serves only the
kind of runner Heroic keeps there: a game Heroic runs with Proton gets a
prefix of Veneer's own if you pick a Wine binary, and the reverse. If the
build Heroic names is gone, Veneer warns and picks one as it would for
Steam. Veneer never writes Heroic's settings; Legendary renews its own login
as it does under Heroic.

Under Proton these games get `STEAM_COMPAT_APP_ID=0`, `SteamAppId=0` and
`SteamGameId=heroic-<id>`, as Heroic sets them; GE-Proton otherwise guesses
an app id from the prefix path.

Epic games expect a one-time sign-in code. At launch Veneer runs
`legendary launch <id> --json --skip-version-check` with Heroic's account
(`LEGENDARY_CONFIG_PATH`) and adds the arguments it prints. It looks for
Legendary at Heroic's `altLegendaryBin`, inside the Heroic install, then on
`PATH`. If the sign-in fails, Veneer warns and starts the game offline. The
code is hidden in the log. `--dry-run` asks Legendary with `--offline`, so
it signs in to nothing.

Heroic's wrappers, scripts and cloud-save sync do not run.

### Custom Wine

A game whose runner is a path to `wine` gets a prefix under
`$XDG_DATA_HOME/veneer/prefixes`, unless Heroic already runs it with Wine.
In a prefix Heroic has set up, Veneer leaves DXVK and VKD3D-Proton to
Heroic. Plain Wine draws DirectX through WineD3D, so before the first launch Veneer:

1. downloads the DXVK and VKD3D-Proton releases pinned in
   `data/translators.tsv`, checks each against its SHA-256, and unpacks it
   (`std.compress.flate` or `std.compress.zstd`, then `std.tar`, with the
   same refusals as GE-Proton) into `$XDG_DATA_HOME/veneer/translators`;
2. creates the prefix with `wine wineboot --init`, with Mono and Gecko
   turned off (`WINEDLLOVERRIDES=mscoree,mshtml=`);
3. copies the 64-bit DLLs into `system32` and the 32-bit ones into
   `syswow64`, or the 32-bit ones into `system32` in a 32-bit prefix;
4. writes `.veneer-translators` in the prefix, naming the releases, so later
   launches skip steps 2 and 3 until the pins change.

Each launch then sets `WINEDLLOVERRIDES` to every copied DLL as native,
then builtin (`d3d10core,d3d11,d3d12,d3d12core,d3d8,d3d9,dxgi=n,b`). If
any step fails, Veneer warns and launches anyway. Proton needs none of
this: it ships both.

`veneer install-proton ge` and the Runner menu's **Download GE-Proton**
ask GitHub's API for the latest GE-Proton release, pick the build for this
CPU, download it, and check it against the SHA-256 digest GitHub publishes;
a release without a digest is refused. Veneer unpacks the `.tar.gz` itself
(`std.compress.flate` and `std.tar`), refusing entries that climb out,
symlinks that point outside the build, and writes through a symlink, then
renames the build into Steam's `compatibilitytools.d`.

## gamescope

Two choices reach gamescope: **Display** (normal or gamescope fullscreen)
and **Upscaling** (FSR 1 or NIS, with a render scale of 100, 77, 67, 59 or
50 %). FSR and NIS imply gamescope. Only they shrink the game's window;
with OptiScaler the game gets the full output size and OptiScaler alone
upscales. Veneer lists each connected output and
its modes from `/sys/class/drm/card*-*/`. By default the output size is the
preferred mode of the largest output; the advanced **Resolution** choice
sets it outright, and `--size` overrides both. Veneer does not choose the
screen: nested gamescope ignores `-O` and `--display-index`, and the
compositor places its window. Veneer reads `gamescope --help` once: builds
with `--filter` get `-F fsr|nis`, older ones get `-U` or `-Y`, and
`--hdr-enabled` is passed only when offered.

## Hooks without touching the game

### Environment

Variables only: the player's own (`env=` settings), and one
`WINEDLLOVERRIDES` naming every DLL that must load native first:
OptiScaler's `dxgi`, and DXVK's and VKD3D-Proton's in a custom Wine
prefix. With **Frame rate overlay** (`hud=on`), `DXVK_HUD=fps,frametimes`.
The player's value wins.

### Overlay

`veneer __overlay <lower> <upper> <work> <cwd> -- <argv>` wraps the
runner and the game. gamescope runs outside it, as its parent: inside the
user namespace only the player's uid is mapped, so root's
`/tmp/.X11-unix` looks owned by nobody and gamescope's Xwayland refuses to
start. The overlay then:

1. `unshare(CLONE_NEWUSER | CLONE_NEWNS)`, then map the player's uid and gid
   onto themselves.
2. Make the mount tree private, and mount overlayfs (`userxattr`) on the
   game directory's own path: the install is the read-only lower layer,
   `$XDG_DATA_HOME/veneer/overlay/<id>/upper` the upper.
3. `chdir` into the working directory again, because the old handle still
   points below the mount, then exec the launch.

Only that process tree sees the merged directory. Steam, its updater and
its file check see the install unchanged. Files the game writes beside its
exe land in the upper layer and stay with the game.

This needs Linux 5.11 or later and unprivileged user namespaces; the compat
rules check both, and each refused step has its own error message.

### OptiScaler

OptiScaler's own `setup_linux.sh` renames `OptiScaler.dll` to `dxgi.dll`
beside the game's exe and asks for `WINEDLLOVERRIDES=dxgi=n,b`. Veneer does
the same in the overlay: it links every file of the chosen release into the
upper layer, under the name `dxgi.dll` for the DLL, and copies
`OptiScaler.ini` once so each game keeps its own edits. The release's setup
scripts and notes are left out. The target is the exe's directory, or, for
Unreal Engine games, `<Project>/Binaries/Win64` beside the `-Shipping.exe`.

The release comes from one of two places
([guide](guides/optiscaler.md)):

- a folder the player extracted (`veneer optiscaler <folder>`);
- `veneer optiscaler install [tag]`, which downloads a release pinned in
  `data/optiscaler.tsv` with `std.http.Client`, checks its SHA-256, lists it
  with the first of `bsdtar`, `7zz`, `7z` on `PATH` and refuses absolute or
  `..` paths, unpacks it into a temporary folder, refuses symlinks, and
  renames the folder to `$XDG_DATA_HOME/veneer/optiscaler/<tag>`. Veneer has
  no 7z code of its own.

### Injection

`veneer run <game> --inject <dll>` starts `veneer-inject.exe` in place of the
game. Proton or Wine runs it; it reads the game from `VENEER_GAME_EXE` and
`VENEER_GAME_ARGS`, and the DLLs from `VENEER_INJECT_DLLS` (Windows paths on
`Z:`), because environment variables cross Wine unmangled. It creates the
game suspended, loads each DLL with a remote `LoadLibraryW`, and resumes it.

### Network prefixes

Wine marks a drive as remote when `fstatfs` reports NFS, smbfs, cifs or
smb2 (`dlls/ntdll/unix/file.c`), and `GetDriveTypeW` then answers
`DRIVE_REMOTE` before it reads any drive type set in the registry. The EA
app's installer checks `C:\Program Files\EA Games` that way and refuses a
network drive, so a prefix on a NAS cannot install it.

When the prefix (`compatdata/<appid>`, or the nearest parent that exists)
is on such a filesystem, Veneer puts `lib/veneer/i386` and
`lib/veneer/x86_64` `libveneer-localfs.so` first in `LD_PRELOAD`, ahead of
Steam's overlay and the player's own libraries. Each process loads the
build that matches it; the dynamic linker skips the other. The shim wraps
`statfs`, `fstatfs` and their `64` forms, calls glibc's, and reports those
four types as ext4. Nothing else changes: the files stay where they are,
and the prefix works the same from Steam.

### Venus guests

A Linux guest on an Apple Silicon Mac reaches the GPU through Venus: the
guest's Mesa driver (`libvulkan_virtio.so`) writes Vulkan commands into a
ring that the host reads. Every call that goes to the host takes the
ring's mutex. A DirectX 12 game recording on many threads makes hundreds of
thousands of such calls a second, so the threads queue on that mutex; each
one that finds it taken sleeps in a futex and needs another CPU to wake
it, which a VM makes slow. In Elden Ring the render workers spent a third
of their time in the kernel's wakeup path, with the GPU a quarter busy.

When a render node in `/sys/class/drm` belongs to the `virtio_gpu` driver,
Veneer adds the first two hooks below to every launch, and the third to a
launch whose game has `vulkan-thunk=on` (`veneer exec --vulkan-thunk` for
another launcher):

| Hook | What it does |
| --- | --- |
| `libveneer-venus.so` in `LD_PRELOAD` | wraps `pthread_mutex_init`; a mutex the Venus driver creates without attributes becomes an adaptive one, which spins briefly before it sleeps. Other mutexes are untouched. Builds for `i386`, `x86_64` and `aarch64` sit in `lib/veneer/<arch>`; each process loads the one that matches it. |
| `DXVK_CONFIG` | sets `dxvk.enableAsyncPipelines`, which Veneer's DXVK build ([translators.md](translators.md)) reads and stock DXVK ignores: a new shader compiles in the background instead of freezing the game. The last complete frame stays on screen for up to 0.3 seconds meanwhile; after that the object is missing until its shader is ready. |
| Vulkan thunk | on an `aarch64` system with FEX's `libvulkan-guest.so`, `FEX_APP_CONFIG` names `$XDG_DATA_HOME/veneer/fex-vulkan-thunk.json`, which turns on FEX's Vulkan thunk: x86 games then call the native `aarch64` Venus driver instead of an emulated one. Proton keeps its own FEX config only when `FEX_APP_CONFIG` is unset. The thunked driver needs `VKD3D_FEATURE_LEVEL=12_1` and `VKD3D_SHADER_MODEL=6_6`, or VKD3D-Proton rejects the device. |

The thunk is off unless asked for, because it does not suit every game:
under it, Onimusha: Way of the Sword never finishes loading a save. A
variable the player sets, in the environment or with `env=`, wins; a
player's own `FEX_APP_CONFIG` turns the thunk hook off, and their own
`DXVK_CONFIG` replaces Veneer's. Elden Ring in a
vee VM on an M4 Max went from 19.6 to 25.6 frames a second with the shim
and the thunk, though repeated runs of the same scene vary by about five.

FEX ships the Vulkan thunk only for 64-bit programs; `GuestThunks_32` has
no `libvulkan-guest.so`. When a game's executable is a 32-bit PE file
(machine `0x014c`), Veneer leaves the thunk off for it and the game page
hides the switch. Veneer cannot tell for a game whose executable it does
not know, such as a Steam game, and leaves the choice to the player.

The shim carries no thread-local storage. A preloaded library's
thread-local storage comes out of every thread's stack, and Zig's default
panic handler brings 256 KiB of it, enough that FEX could not start its
own small-stack threads; both shims therefore use `std.debug.no_panic`.

`veneer exec -- <command>` runs another launcher, such as a mod launcher
that starts Proton itself, with the same hooks. `--dry-run` prints the
command and variables instead, and `--vulkan-thunk` adds the thunk.

gamescope does not run on an Apple GPU through Venus. Its compositor's
compute pipelines fail with `VK_ERROR_INITIALIZATION_FAILED`, and the
guest driver then aborts in `vn_ring_submit_locked` while gamescope creates
a texture, so the game closes before its first frame. Venus passes on the
host's vendor ID, `0x106b` for Apple, so a compatibility rule refuses
gamescope, and FSR or NIS upscaling with it, when the primary Vulkan
device reports that ID. Seen with gamescope 3.16.31 and Mesa 26.2.8 on an
M4 Max.

DXVK's overlay (`DXVK_HUD`, even `fps` alone) and the Vulkan thunk do not
mix: the game closes about ten seconds after it starts, with no error in
its log and no core dump. Either one alone runs. Tomb Raider: Underworld
(Direct3D 9) showed it, before Veneer left the thunk off for 32-bit games.
The host log reads `DrawIndex is not supported in MSL`: MoltenVK cannot
compile a vertex shader that reads `gl_DrawID`, though Venus reports
`shaderDrawParameters`. The guest then binds a pipeline the host never
built, and its driver aborts. A compatibility rule refuses the pair when the
thunk applies on this system, through the `hud_thunk` feature, which is in
play when a game has both `hud=on` and `vulkan-thunk=on`.

### EA app setup

A launch entry of `link2ea://` or `steam2ea://` starts the game through
the EA app, which Steam installs from the game's install script before the
first launch. Veneer starts Proton itself, so it runs that step too: it
reads the `Run Process` entry whose `HasRunStringKey` names
`Electronic Arts` from any `*installscript.vdf` in the install, and runs
its `process 1` with `command 1` unless the prefix's `system.reg` already
holds the `HasRunStringValue` under that key, in either registry view. The
setup uses the game's Proton and environment, without gamescope, the
overlay or injection, and logs to `<id>.ea-setup.log`. The game starts
only if the setup exits with 0.

OptiScaler cannot follow a launcher URL to the exe, so for one it targets
the install's root, after the Unreal `-Shipping.exe` check.

### Anti-cheat

The overlay and injection refuse any game with EasyAntiCheat or BattlEye
files in its install or one directory down.

## Compatibility checks

| Probe | Source |
| --- | --- |
| Kernel | `uname` |
| GPU vendor and kernel driver | `/sys/class/drm/card*/device/{vendor,driver}` |
| Vulkan devices, their Vulkan version, driver name and version (Mesa or NVIDIA) | a Vulkan 1.1 instance through `libvulkan.so.1`, `VkPhysicalDeviceProperties.apiVersion`, `VkPhysicalDeviceDriverProperties` |
| ROCm | `/opt/rocm`, `/opt/rocm/.info/version` |
| User namespaces | `kernel.unprivileged_userns_clone`, `user.max_user_namespaces`, `kernel.apparmor_restrict_unprivileged_userns` |
| gamescope | `gamescope --help` |
| Display | `/sys/class/drm/*/modes` |

`data/compat.tsv` holds the rules: feature, check, operator, value,
severity, message, source URL. A test refuses a row without a source.
`rules.evaluate` keeps the rules for the features a launch uses and sorts
them worst first. The `wine` feature is in use whenever the game runs
through Proton or Wine; version checks on the Vulkan driver read the
discrete GPU, else the first one. `veneer doctor` prints every probe and every rule that
fires; `veneer run` and the window refuse to launch on an error unless the
player passes `--force`.

## The window

**Stack:** [dvui](https://github.com/david-vanderson/dvui), pinned in
`build.zig.zon`, on its `sdl3gpu` backend: SDL3, built from source, renders
through SDL's GPU API (Vulkan on Linux). FreeType draws text; `stb_image`
decodes cover art. The theme matches the website's dark arcade look: its
colors, square corners, Chakra Petch for text, Press Start 2P for titles
and VT323 for monospace. The window is always dark. Each font comes from an
upstream archive pinned in `build.zig.zon` and is embedded in the binary.

**Wayland first.** Veneer sets `SDL_HINT_VIDEO_DRIVER` to `wayland,x11`
before SDL starts, so it runs natively on Wayland and uses X11 only when no
Wayland compositor answers.

**A private libc environment.** A desktop launcher passes
`XDG_ACTIVATION_TOKEN`, and SDL's Wayland backend removes it with
`unsetenv`. glibc removes a variable by shifting the rest of the `environ`
array down in place. Zig's standard library keeps a slice of that same
array from startup, so after the shift the slice ends in a null pointer,
and the next scan of it, such as the first write to stderr, panics.
Before SDL starts, `libc_environ.detach` points libc's `environ` at a copy,
so SDL edits the copy and Zig's slice stays whole.

**Fast:**

- The loop sleeps in `waitEventTimeout` and draws only when an event,
  animation or worker asks for a frame, so an idle window costs no CPU.
- The window opens on the cached library and cover art. A worker thread
  rescans Steam, reads the art, finds Proton builds and probes the system,
  then swaps the result in.
- Launches run on worker threads and report back with toasts. Closing the
  window waits for the workers.
- Every launch sets `VENEER_GAME=<id>`, and every process it starts
  inherits it, Wine's detached ones too. **Stop** finds the game's
  processes by that variable in `/proc/*/environ`, and by the game's
  overlay upper layer in `/proc/*/mountinfo`, which also catches processes
  from launches older than the variable. It sends `SIGTERM`, and `SIGKILL`
  to any still running 3 seconds later. A launch that needs the overlay
  refuses to start while any process still holds it, since overlayfs
  would refuse the mount with `EBUSY`.

**Pages:** a grid of cards (cover art or a named placeholder) with search,
Add game and Rescan; and a game page with Play, the compatibility verdicts,
Runner, Display, Upscaling, render scale, HDR, and a collapsed Advanced
section (resolution under gamescope, environment, game arguments,
gamescope arguments, the frame rate overlay, and the Vulkan thunk where
`venus.thunkAvailable` finds it and the game is not a 32-bit program).
Choices save as they change.

**Jobs:** the header's **Jobs** button (with the count of running jobs)
slides a panel in from the right over 220 ms. It lists every job, running
ones first: the library scan, GE-Proton and OptiScaler installs, Steam's
Proton install, and each launch, including DXVK and VKD3D-Proton setup for a
custom Wine prefix. Each shows its step (downloading, verifying, unpacking,
installing, running), a detail line, and a bar with megabytes when the size
is known: the response's `Content-Length` for downloads, the position in
the compressed archive while unpacking, Steam's byte counts for its own
installs. OptiScaler's unpack, done by an outside tool, has no bar.
Finished jobs stay as Done or Failed, with the reason, until **Clear
finished**. `jobs.Board` holds up to 32 jobs behind a mutex, drops the
oldest finished one when full, and wakes the window only when a step
changes or progress moves a tenth of a percent. The command line passes no
job and prints as before.

**Known limits of dvui:** text is laid out one glyph per code point, so
complex scripts (Arabic, Hebrew, ligatures) do not render correctly.

## Release

`zig build install` puts in place everything a package needs: `bin/veneer`,
`bin/veneer-inject.exe`, `lib/veneer/{i386,x86_64}/libveneer-localfs.so`,
`lib/veneer/{i386,x86_64,aarch64}/libveneer-venus.so`,
the desktop entry, the icon under
`share/icons/hicolor/scalable/apps`, and the licenses under
`share/licenses/veneer`.

The desktop entry's `Exec=` comes from `-Ddesktop-exec`, by default
`veneer`. A desktop session's `PATH` often lacks `~/.local/bin`, so a bare
name fails there: `make install` passes `$(PREFIX)/bin/veneer`, the Nix
package `$out/bin/veneer`. The Nix package patches only `bin/`: the shim
must use the glibc of the process it loads into. A release tarball keeps
the default and carries `install.sh`, which copies `bin/`, `lib/` and
`share/` to a prefix, rewrites `Exec=`
to that prefix's binary, and rebuilds `share/icons/hicolor/icon-theme.cache`
if one exists, since a cache built before the icon was installed can hide
it. Both `install.sh` and `make install` then send KDE's
`org.kde.KIconLoader.iconChanged` signal on the session bus: Plasma caches
a failed icon lookup until that signal or a new login, and it looks up
`veneer` as soon as an uninstalled Veneer opens a window.

`make bundle` packs the same layout as a release tarball, with
`install.sh`, for testing a build on another machine. It builds for the
Linux of the machine's own CPU, so `linux-aarch64` on an Apple Silicon Mac,
or for `HOST`. Its version comes from `git describe`; it keeps the debug
info, drops the `.pdb`, and signs nothing.

A release is three commands, `make tag`, `make release` and
`make publish`, run on one machine with no CI;
[releasing.md](releasing.md) says how. `make release` refuses unless `HEAD`
carries the tag it names. For each of `RELEASE_HOSTS` (default
`linux-x86_64 linux-aarch64`) it builds with `-Doptimize=safe`, moves the
debug info into a separate symbols archive, and packs the install,
`README.md` and `CHANGELOG.md` into `dist/veneer-<version>-<host>.tar.gz`
with sorted names, owner 0 and the last commit's time. From the same
install, [nfpm](https://nfpm.goreleaser.com) builds an RPM for Fedora, one
`.deb` for both Debian and Ubuntu, and an Arch package, as
`packaging/nfpm.yaml` describes. They install under `/usr`, keeping the
layout Veneer expects: `veneer-inject.exe` beside the binary and the shims
in `../lib/veneer/<arch>`. Each package depends on the distribution's
Vulkan loader; the RPM and the `.deb` recommend gamescope. The `.deb` asks
for glibc 2.29, the newest symbol version either binary uses. A host
`nfpm` wins; without one, `make release` runs a pinned nfpm image in the
first of `nerdctl`, `podman` or `docker`. It writes `dist/SHA256SUMS` over
every archive and package and signs it keylessly with cosign into
`SHA256SUMS.sigstore.json`.

The flake's `packages.default` builds in two steps. `deps` is a
fixed-output derivation that runs
`zig build --pkg-dir $out -Doptimize=safe --help`. That runs the build
script, so it fetches dvui, SDL3, the fonts and the lazy packages this build
asks for, ahead of the build. `--fetch=all` would also fetch lazy packages
Veneer never uses, and some of those carry broken hashes upstream. The package then copies them to a writable folder and builds with
`zig build --pkg-dir` pointing there; Nix's sandbox has no network, so
nothing more is fetched. (`--system` would not do: it also turns on every
system-library integration, and dvui then looks for SDL3 and FreeType on
the host instead of building them.) Then `autoPatchelfHook` adds every
library SDL and Veneer may open at run time: the Vulkan loader, libglvnd,
Wayland, libxkbcommon, libdecor, X11, DRM, udev, dbus, PipeWire,
PulseAudio, ALSA, fribidi, libthai, libusb and liburing. Steam's API,
sndio, JACK and `libGLES_CM` are left out. The package suits NixOS only:
Nix's Vulkan loader looks for drivers in `/run/opengl-driver`, and a host
driver such as Arch's `/usr/lib/libvulkan_radeon.so` cannot load its own
libraries under Nix's dynamic loader, so SDL finds no GPU backend. Wrapping
Veneer in `nixGL` would fix the window, but its `LD_LIBRARY_PATH` and
Vulkan variables would pass on to every game Veneer starts, and
`veneer doctor` would report Nix's Mesa, not the host's. When
`build.zig.zon` changes, `depsHash` in `flake.nix` must change too: set it
to `lib.fakeHash`, run `nix build`, and copy the hash Nix reports.

Nixpkgs patches Zig to detect the native target from Nix's `env`, so a
build in `nix develop` would ask for Nix's dynamic loader. That loader does
not search `/usr/lib`, and SDL then finds neither Wayland nor X11. When
`IN_NIX_SHELL` is set, the native loader lies under `/nix/store` and
`/etc/NIXOS` is absent, `build.zig` resolves the target as an explicit
`<arch>-linux-gnu`, as `make release` does, which uses the host's
standard loader.

## Website

<https://benehiko.github.io/veneer/> is built from `docs/guides/` alone;
the rest of `docs/`, planning and this page included, stays off it.
`make site` writes it to `_site/` with pandoc and pagefind from
`nix develop`:

1. `index.html`, `search.html`, `style.css`, `theme.js` and
   `data/veneer.svg` are copied as they are.
2. pandoc renders each guide into `guide.template.html`; `README.md`
   becomes `guides.html`. A guide's first line must be its `# Title`, which
   becomes the page title. An optional
   `<!-- description: ... -->` line, invisible on GitHub, fills the page's
   `<meta name="description">`.
3. Links are rewritten: `guide.md` to `guide.html`, and links that leave
   `docs/guides/` to the file on GitHub, so a link that works on GitHub
   works on the site.
4. `sitemap.xml` lists every page but search, and pagefind indexes the
   pages for `search.html`.

`make serve` builds and serves it on <http://localhost:1414>; search needs
a server. `.github/workflows/pages.yml` runs `make site` on each push to
`main` that touches the site and deploys `_site/` to GitHub Pages. The
repository's Pages source must be set to GitHub Actions.

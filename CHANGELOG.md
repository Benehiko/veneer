# Changelog

What Veneer does, in the words of someone using it. Each release is on the
[Releases page](https://github.com/Benehiko/veneer/releases); `make publish`
takes its notes from the section that names the version, or from
`## Unreleased`.

## Unreleased

- Steam games launch again after Steam's December 2026 client update.
  Steam now keeps its app info in `appcache/appinfo/` as 256 smaller
  files, and Veneer could no longer find any Steam game's executable
  ("Veneer does not know this game's executable").
- When Veneer starts Steam for a game, it waits until Steam has finished
  updating and signed in, so the game no longer reports you signed out.
  If Steam is reconnecting, Veneer waits for that too.

## v0.2.0

- The Vulkan thunk stays off for 32-bit games, which FEX cannot thunk,
  and the game page hides its switch for them.
- The game page refuses the frame rate overlay together with the Vulkan
  thunk, which closed the game within seconds, and says to turn one off.
- The game page's Advanced section has a **Frame rate overlay** switch,
  which shows DXVK's frame rate and frame times, and, in an arm64 VM on
  Venus, a **Vulkan thunk** switch.
- Each release carries packages for Fedora (`.rpm`), Debian and Ubuntu
  (`.deb`) and Arch Linux (`.pkg.tar.zst`), for x86-64 and ARM64, beside
  the tarballs, which now come for ARM64 too.
- On a Mac VM, where the GPU is reached through Venus, the game page
  refuses gamescope, FSR and NIS before Play. gamescope crashed there, and
  took the game with it.
- Veneer starts from the application menu on Wayland. Before, it crashed
  and left a frozen process behind.
- Games installed through Heroic (Epic, GOG, Amazon and games you added
  there) show in the library, native or Flatpak. They start with the Proton
  or Wine, the prefix and the settings you chose in Heroic, so saves carry
  over. Epic games sign in with your Heroic account.
- `make veneer-proton` installs the Venus translators as a Proton build
  named `veneer-proton`, which Steam, Heroic and Veneer all list.
- Veneer installs VKD3D-Proton 3.2 instead of 3.0.1.
- The VKD3D-Proton build for Venus on MoltenVK handles pixel shaders
  that write to integer render targets, sparse buffers, and 10:10:10:2
  integer vertex inputs. Recent Capcom RE Engine games, such as
  Onimusha: Way of the Sword, use all three.
- The DXVK build for Venus on MoltenVK compiles shaders in the background,
  so DirectX 8 to 11 games freeze far less when something new comes into
  view. The picture can hold still for a moment instead, and an object
  whose shader takes longer can appear late. Run `make translators`
  and `make veneer-proton` again to get it.
- The menu entry starts Veneer even when `~/.local/bin` is not on the
  desktop's `PATH`. Install a release with the new `install.sh`, which
  also rebuilds a stale icon cache, or with `make install`.
- EA games that start through the EA app (`steam2ea://`) launch from
  Veneer. Veneer installs the EA app into the game's prefix before the
  first launch, as Steam does.
- A Steam library on a NAS (NFS or SMB) no longer stops the EA app from
  installing with "Unable to install to a network path". Veneer shows Wine
  the prefix as a local disk; your files stay where they are.

## v0.1.0

The first release. Veneer is pre-alpha: it finds and plans launches
reliably, but most of what it does in a running game has not yet been
checked on a real desktop. Report what breaks.

- **Library.** Lists every installed Steam game, native or Flatpak, with
  cover art. **Add game** adds any other executable.
- **Three choices per game.** Runner, Display and Upscaling, each with a
  working default. Everything else sits under **Advanced**.
- **Runners.** Proton, Proton Experimental installed through Steam,
  GE-Proton downloaded and checked, or a Wine binary of your own with DXVK
  and VKD3D-Proton set up for you.
- **gamescope.** Fullscreen at your screen's resolution, with FSR or NIS
  at a render scale you pick.
- **OptiScaler.** Downloaded, checked and layered over the game at launch,
  never copied into it. Games with EasyAntiCheat or BattlEye are refused.
- **Warnings before Play.** Veneer checks your kernel, GPU, Vulkan driver
  and gamescope, and says why a launch would fail and how to fix it.
  `veneer doctor` shows the same checks.
- **Jobs and logs.** Downloads and launches show their progress in the
  jobs panel. Each launch keeps a log, one click away.
- **Command line.** Every feature works without the window; `veneer help`
  lists them.
- **Desktop.** A menu entry and icon, and the window groups under them in
  the dock.
- **Signed releases.** Each download is pinned in `SHA256SUMS`, signed
  with cosign.

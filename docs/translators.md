# Translators for Venus on MoltenVK

A Linux guest on an Apple Silicon Mac can reach the Mac's GPU through Venus:
the guest's Mesa driver sends Vulkan to the host, where MoltenVK turns it
into Metal. MoltenVK lacks a few features that stock DXVK and VKD3D-Proton
require, so they stop before a game renders. Veneer keeps the changes that
make them run in `patches/`, one patch per change, each explaining why in
its header:

| Patch | Change |
| --- | --- |
| `dxvk/0001-depth-clip-fallback` | A device without `VK_EXT_depth_clip_enable` uses depth clamp instead |
| `dxvk/0002-async-pipelines` | With `dxvk.enableAsyncPipelines`, pipelines compile in the background instead of freezing the game |
| `vkd3d-proton/0001-optional-xfb-queries` | A device without transform feedback queries loses stream output instead of failing |
| `vkd3d-proton/0002-coarse-texel-alignment` | Without descriptor buffers, a device without single-texel alignment is accepted |
| `vkd3d-proton/0003-query-resolve-words` | The query resolve shader loads plain words, which MoltenVK compiles |
| `vkd3d-proton/0004-decompression-count-array` | The NV decompression shaders store their region count as an array, which MoltenVK compiles |
| `vkd3d-proton/0005-render-target-output-type` | A pixel shader output takes its render target's base type, which Metal requires |
| `vkd3d-proton/0006-sparse-buffer-without-address` | A sparse buffer the driver gives no address becomes a committed buffer instead of failing |
| `vkd3d-proton/0007-unpack-1010102-vertex-input` | A 10:10:10:2 integer vertex input, which Metal cannot fetch, is read as one word and unpacked in the shader |

The patches apply to the releases pinned in `data/translators.tsv`.

## Build

```sh
nix develop .#translators
make translators
```

The `translators` shell (x86_64 Linux only) carries Meson, Ninja, glslang,
Wine's `widl`, and MinGW-w64 GCC for 64-bit and 32-bit Windows with the
win32 thread model, so the DLLs need no threading DLL beside them.
`tools/build-translators.sh` clones each pinned tag with its submodules,
applies the patches in order, and runs the project's own
`package-release.sh`. It writes `dist/translators/dxvk-<version>-venus.tar.gz`,
`vkd3d-proton-<version>-venus.tar.zst` and `SHA256SUMS`. Each archive has
the upstream layout: `x64/` and `x32/` (DXVK) or `x86/` (VKD3D-Proton).

## Use

```sh
make veneer-proton
```

This copies Proton Experimental to **veneer-proton** in
`~/.local/share/Steam/compatibilitytools.d/` and puts the DLLs from
`dist/translators/` in the copy. The original is untouched. Name another
unpacked Proton build with `PROTON=<dir>`. Run it again to replace the copy,
such as after Proton Experimental updates; the name stays the same, so
games stay mapped to it.

The name is the same everywhere. Steam and Heroic list it after a restart,
Steam as "Veneer Proton". In Veneer, pick it as the game's runner:

```sh
veneer set "ELDEN RING" runner=veneer-proton
```

Veneer does not pick it on its own. To move the archives to another machine,
run `tools/install-veneer-proton.sh <translators-dir>` there.

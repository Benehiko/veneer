#!/usr/bin/env bash
set -euo pipefail

name=veneer-proton
steam=${XDG_DATA_HOME:-$HOME/.local/share}/Steam

if [ $# -lt 1 ] || [ $# -gt 3 ]; then
  echo "usage: $0 <translators-dir> [<proton-dir>] [<compatibilitytools.d>]" >&2
  echo "Copies a Proton build to $name and puts the DXVK and VKD3D-Proton" >&2
  echo "builds from 'make translators' in it." >&2
  exit 2
fi

translators=$(cd "$1" && pwd)
base=${2:-$steam/steamapps/common/Proton - Experimental}
tools=${3:-$steam/compatibilitytools.d}

if [ ! -f "$base/proton" ] || [ ! -d "$base/files/lib/wine" ]; then
  echo "$base is not an unpacked Proton build" >&2
  exit 1
fi

mkdir -p "$tools"
work=$(mktemp -d "$tools/.$name.XXXXXX")
trap 'rm -rf "$work"' EXIT

unpack() {
  local archive
  archive=$(find "$translators" -maxdepth 1 -name "$1-*-venus.tar.*" | sort -V | tail -n 1)
  if [ -z "$archive" ]; then
    echo "$translators has no $1 archive; run 'make translators' first" >&2
    exit 1
  fi
  echo "$(basename "$archive")"
  mkdir "$work/$1"
  tar -xf "$archive" -C "$work/$1" --strip-components=1
}

place() {
  local dll
  for dll in "$work/$1/$2"/*.dll; do
    install -m 644 "$dll" "$work/tool/files/lib/wine/$1/$3/"
  done
}

unpack dxvk
unpack vkd3d-proton
cp -a --reflink=auto "$base" "$work/tool"
place dxvk x64 x86_64-windows
place dxvk x32 i386-windows
place vkd3d-proton x64 x86_64-windows
place vkd3d-proton x86 i386-windows

cat > "$work/tool/compatibilitytool.vdf" <<VDF
"compatibilitytools"
{
  "compat_tools"
  {
    "$name"
    {
      "install_path" "."
      "display_name" "Veneer Proton"
      "from_oslist" "windows"
      "to_oslist" "linux"
    }
  }
}
VDF

if [ -e "$tools/$name" ]; then
  mv "$tools/$name" "$work/old"
fi
mv "$work/tool" "$tools/$name"
echo "installed $tools/$name, from $(basename "$base") ($(cut -d' ' -f2 "$base/version"))"
echo "restart Steam and Heroic to see it there"

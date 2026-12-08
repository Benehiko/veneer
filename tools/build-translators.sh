#!/usr/bin/env bash
set -euo pipefail

if [ $# -ne 1 ]; then
  echo "usage: $0 <out-dir>" >&2
  echo "Run inside 'nix develop .#translators'." >&2
  exit 2
fi

root=$(cd "$(dirname "$0")/.." && pwd)
out=$(mkdir -p "$1" && cd "$1" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

declare -A repo=(
  [dxvk]=https://github.com/doitsujin/dxvk.git
  [vkd3d-proton]=https://github.com/HansKristian-Work/vkd3d-proton.git
)

for dir in "$root"/patches/*/; do
  name=$(basename "$dir")
  url=${repo[$name]:-}
  if [ -z "$url" ]; then
    echo "no upstream repository for patches/$name" >&2
    exit 1
  fi
  tag=$(awk -F'\t' -v n="$name" '$1 == n { print $2 }' "$root/data/translators.tsv")
  if [ -z "$tag" ]; then
    echo "data/translators.tsv has no tag for $name" >&2
    exit 1
  fi
  version="${tag#v}-venus"

  echo "==> $name $tag with $(ls "$dir"/*.patch | wc -l) patches"
  src="$work/$name"
  git clone --quiet --depth 1 --branch "$tag" --recurse-submodules --shallow-submodules "$url" "$src"
  for p in "$dir"/*.patch; do
    git -C "$src" apply --whitespace=nowarn "$p"
  done
  (cd "$src" && ./package-release.sh "$version" "$work/build-$name")

  archive=$(find "$work/build-$name" -maxdepth 1 -name "$name-$version.tar.*" -print -quit)
  if [ -z "$archive" ]; then
    echo "package-release.sh made no archive for $name" >&2
    exit 1
  fi
  mv "$archive" "$out/"
done

(cd "$out" && sha256sum -- *.tar.* > SHA256SUMS && cat SHA256SUMS)

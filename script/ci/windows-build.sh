#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
# windows-build.sh <tag> <upstream-dir> <out-dir>
#
# Runs in an MSYS2 UCRT64 shell on a Windows runner (see build.yml): installs
# the build packages, builds the bundled virglrenderer (if the release has
# one) and QEMU natively, packs, collects the library sources and finishes
# the tree at <out-dir>/tree/x86_64. Every library comes from a signed MSYS2
# package, except virglrenderer, which is built from its pinned archive.
set -euo pipefail
. "$(dirname "$0")/../lib.sh"

tag=${1:?usage: windows-build.sh <tag> <upstream-dir> <out-dir>}
upstream=${2:?}
out=${3:?}
load_release "$tag"
[ "${MSYSTEM:-}" = UCRT64 ] || die "run this in an MSYS2 UCRT64 shell"
mkdir -p "$out"
out=$(cd "$out" && pwd)

p=mingw-w64-ucrt-x86_64
pkgs=("$p-gcc" "$p-binutils" "$p-pkgconf" "$p-meson" "$p-ninja" "$p-python"
      "$p-glib2" "$p-pixman" "$p-libslirp" "$p-dtc" "$p-zlib"
      make patch diffutils bzip2 curl gnupg git)
if [ -n "$VIRGL_VERSION" ]; then
  pkgs+=("$p-python-yaml" "$p-libepoxy" "$p-angleproject")
fi
pacman -S --needed --noconfirm --noprogressbar "${pkgs[@]}"
pacman -Q | tr ' ' '\t' | sort > "$out/build-packages.txt"

dll_dirs=""
runtime_dlls=""
if [ -n "$VIRGL_VERSION" ]; then
  virgl="$out/deps/virglrenderer"
  # The source job verified the archive into the upstream artifact.
  "$PVMQ_ROOT/script/ci/windows-virglrenderer.sh" "$tag" "$upstream" "$virgl"
  printf 'virglrenderer (built)\t%s\n' "$VIRGL_VERSION" >> "$out/build-packages.txt"
  export PKG_CONFIG_PATH="$virgl/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
  export PVMQ_VIRGL=1
  dll_dirs="$virgl/bin"
  # ANGLE: libepoxy opens these at run time, so no import names them.
  runtime_dlls="libEGL.dll libGLESv2.dll"
fi

src=$("$PVMQ_ROOT/script/prepare-source.sh" "$tag" "$upstream" "$out/src")
prefix="$out/prefix"
"$PVMQ_ROOT/script/build.sh" windows-amd64 "$src" "$prefix"
tree="$out/tree/x86_64"
PVMQ_DLL_DIRS="$dll_dirs" PVMQ_RUNTIME_DLLS="$runtime_dlls" "$PVMQ_ROOT/script/pack-windows.sh" "$prefix" "$tree"
"$PVMQ_ROOT/script/collect-dep-sources.sh" windows-amd64 "$tree" "$out/deps-source/$(basename "$(deps_asset "$tag" windows-amd64)" .tar)"
cp "$out/build-packages.txt" "$tree/doc/build-packages.txt"
python3 "$PVMQ_ROOT/script/finish-tree.py" --tree "$tree" --tag "$tag" --host windows-amd64 \
  --src "$src" --configure "$prefix.configure" \
  --env "msys_runtime=$(pacman -Q msys2-runtime | awk '{print $2}')" \
  --env "run_id=${GITHUB_RUN_ID:-local}" --env "commit=${GITHUB_SHA:-local}"
"$PVMQ_ROOT/script/check-closure.sh" windows-amd64 "$tree"

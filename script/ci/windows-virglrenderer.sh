#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
# windows-virglrenderer.sh <tag> <download-dir> <prefix>
#
# Builds the virglrenderer that the Windows QEMU uses for virtio-gpu 3D,
# in the MSYS2 UCRT64 environment: the release archive is fetched and checked
# against the pinned digest and commit (script/verify-virglrenderer.sh), the
# tag's patches from patches/<tag>/virglrenderer/ are applied with no fuzz,
# and the library is installed into <prefix>. The archive, the patches and
# the license go to <prefix>/pvm-source/ for the deps-source asset.
set -euo pipefail
. "$(dirname "$0")/../lib.sh"

tag=${1:?usage: windows-virglrenderer.sh <tag> <download-dir> <prefix>}
downloads=${2:?}
prefix=${3:?}
load_release "$tag"
[ -n "$VIRGL_VERSION" ] || die "releases/$tag.env bundles no virglrenderer"
[ ! -e "$prefix" ] || die "$prefix already exists"

"$PVMQ_ROOT/script/verify-virglrenderer.sh" "$tag" "$downloads"
archive="$downloads/$(virgl_archive "$VIRGL_VERSION")"
work=$(mktemp -d "${TMPDIR:-/tmp}/pvmq-virgl.XXXXXX")
trap 'rm -rf "$work"' EXIT
tar -xjf "$archive" -C "$work"
src="$work/virglrenderer-$VIRGL_VERSION"
[ -d "$src" ] || die "the archive did not contain virglrenderer-$VIRGL_VERSION/"
# shellcheck disable=SC2086 # VIRGL_PATCHES is a list
"$PVMQ_ROOT/script/apply-patches.sh" --virglrenderer "$PVMQ_ROOT/patches/$tag/virglrenderer" "$src" $VIRGL_PATCHES

meson setup --prefix="$prefix" --buildtype=release --wrap-mode=nodownload "$work/build" "$src"
meson compile -C "$work/build"
meson install -C "$work/build"

mkdir -p "$prefix/pvm-source/licenses" "$prefix/pvm-source/patches"
cp "$archive" "$prefix/pvm-source/"
for p in $VIRGL_PATCHES; do cp "$PVMQ_ROOT/patches/$tag/virglrenderer/$p" "$prefix/pvm-source/patches/"; done
cp "$src/COPYING" "$prefix/pvm-source/licenses/"
n=$(echo $VIRGL_PATCHES | wc -w)
printf '%s\t%s\t%s\t%s\n' virglrenderer "$VIRGL_VERSION" MIT \
  "built from the release archive (commit $VIRGL_COMMIT) with $n patches" > "$prefix/pvm-source/PACKAGE"
echo "built virglrenderer $VIRGL_VERSION with $n patches into $prefix"

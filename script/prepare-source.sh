#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
# prepare-source.sh <tag> <upstream-dir> <work-dir>
#
# Extracts the verified tarball into <work-dir>/qemu-<version> and applies
# the tag's patches with no fuzz. Prints the source directory.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

tag=${1:?usage: prepare-source.sh <tag> <upstream-dir> <work-dir>}
upstream=${2:?}
work=${3:?}
load_release "$tag"
"$PVMQ_ROOT/script/verify-upstream.sh" --offline "$tag" "$upstream" >&2

mkdir -p "$work"
src="$work/qemu-$QEMU_VERSION"
[ ! -e "$src" ] || die "$src already exists"
tarball="$upstream/qemu-$QEMU_VERSION.tar.xz"
if [ "$(uname -o)" = Msys ]; then
  # MSYS2 makes a symlink by copying its target, so the target must exist
  # first: extract the links in a second pass, and leave out the few whose
  # target is outside the tarball (they cannot be copied). None of the links
  # is in a part the Windows build compiles (roms/, tests/, rust/, the
  # Linux-only subprojects).
  links=$(mktemp "${TMPDIR:-/tmp}/pvmq-links.XXXXXX")
  keep=$(mktemp "${TMPDIR:-/tmp}/pvmq-keep.XXXXXX")
  trap 'rm -f "$links" "$keep"' EXIT
  # (MSYS2's Python is a native Windows one and ends lines with CRLF.)
  python3 - "$tarball" "$keep" <<'PY' | tr -d '\r' > "$links"
import posixpath, sys, tarfile
with tarfile.open(sys.argv[1]) as t:
    members = t.getmembers()
names = {m.name.rstrip("/") for m in members}
syms = {m.name.rstrip("/") for m in members if m.issym()}
dirs = {posixpath.dirname(n) for n in names}
with open(sys.argv[2], "w", newline="\n") as keep:
    for m in members:
        if not m.issym():
            continue
        print(m.name)
        target = posixpath.normpath(posixpath.join(posixpath.dirname(m.name), m.linkname))
        # Chained symlinks (e.g. roms/hexagon-hypervisor) fail on MSYS2's copy-mode
        # extraction when extracted before their symlink targets.
        if not m.linkname.startswith("/") and target not in syms and (target in names or target in dirs):
            keep.write(m.name + "\n")
        else:
            print(f"leaving out {m.name} -> {m.linkname}: target missing or is a symlink", file=sys.stderr)
PY
  tar -xJf "$tarball" -C "$work" --no-wildcards -X "$links"
  tar -xJf "$tarball" -C "$work" --no-wildcards -T "$keep"
else
  tar -xJf "$tarball" -C "$work"
fi
[ -d "$src" ] || die "the tarball did not contain qemu-$QEMU_VERSION/"
"$PVMQ_ROOT/script/apply-patches.sh" "$PVMQ_ROOT/patches/$tag" "$src" $PATCHES >&2
echo "$src"

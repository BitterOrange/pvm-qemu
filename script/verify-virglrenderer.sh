#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
# verify-virglrenderer.sh [--offline] <tag> <dir>
#
# Puts the virglrenderer release archive that GitLab serves for the
# VIRGL_VERSION tag into <dir> (unless --offline, which only checks a file
# already there) and requires both of these:
#   - its SHA-256 equals VIRGL_SHA256 in releases/<tag>.env;
#   - the commit git archive recorded in it equals VIRGL_COMMIT.
# virglrenderer publishes no signed tarballs, so the pinned digest and commit
# are the whole check; MSYS2 pins the same archive by the same digest.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

offline=0
if [ "${1:-}" = --offline ]; then offline=1; shift; fi
tag=${1:?usage: verify-virglrenderer.sh [--offline] <tag> <dir>}
dir=${2:?usage: verify-virglrenderer.sh [--offline] <tag> <dir>}
load_release "$tag"
[ -n "$VIRGL_VERSION" ] || die "releases/$tag.env bundles no virglrenderer"

name=$(virgl_archive "$VIRGL_VERSION")
archive="$dir/$name"
mkdir -p "$dir"
if [ "$offline" = 0 ] && [ ! -f "$archive" ]; then
  curl --fail --show-error --silent --location --proto '=https' --proto-redir '=https' \
    --connect-timeout 20 --retry 5 --retry-all-errors \
    -o "$archive.part" "https://gitlab.freedesktop.org/virgl/virglrenderer/-/archive/$VIRGL_VERSION/$name"
  mv "$archive.part" "$archive"
fi
[ -f "$archive" ] || die "$archive is missing"

actual=$(sha256_of "$archive")
[ "$actual" = "$VIRGL_SHA256" ] || die "$name has SHA-256 $actual, releases/$tag.env pins $VIRGL_SHA256"

# git archive writes the commit into the pax global header's comment.
commit=$(python3 - "$archive" <<'PY'
import sys, tarfile
with tarfile.open(sys.argv[1], "r:bz2") as t:
    t.next()
    print(t.pax_headers.get("comment", ""))
PY
)
[ "$commit" = "$VIRGL_COMMIT" ] || die "$name was made from commit ${commit:-<none>}, releases/$tag.env pins $VIRGL_COMMIT"

echo "verified $name: sha256 $actual, commit $commit"

#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
# apply-patches.sh [--virglrenderer] <patch-dir> <source-dir> [patch...]
#
# Applies each patch in order with no fuzz. Every QEMU patch must name the
# upstream commit it comes from in an "Upstream: <40-hex sha>" line: this
# repository carries only changes that are already in QEMU.
#
# With --virglrenderer the patches are for the bundled virglrenderer, the one
# exception to that rule: a patch may also say "Upstream: <merge request URL>"
# or "Upstream: pending" while it waits to be merged (see AGENTS.md).
set -euo pipefail
. "$(dirname "$0")/lib.sh"

upstream_re='^Upstream: [0-9a-f]{40}$'
if [ "${1:-}" = --virglrenderer ]; then
  upstream_re='^Upstream: ([0-9a-f]{40}|https://gitlab\.freedesktop\.org/virgl/virglrenderer/-/merge_requests/[0-9]+|pending)$'
  shift
fi
pdir=${1:?usage: apply-patches.sh [--virglrenderer] <patch-dir> <source-dir> [patch...]}
src=${2:?}
shift 2
for p in "$@"; do
  f="$pdir/$p"
  [ -f "$f" ] || die "patch $f is missing"
  grep -Eq "$upstream_re" "$f" || die "$p has no valid 'Upstream:' line"
  patch -p1 --forward --fuzz=0 --batch --no-backup-if-mismatch -d "$src" < "$f" || die "$p does not apply cleanly"
  echo "applied $p"
done

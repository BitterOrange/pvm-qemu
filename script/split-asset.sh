#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
# split-asset.sh <file>
#
# GitHub release assets must be smaller than 2 GiB. A file larger than 1 GiB
# (in practice the Windows deps-source asset, which holds ANGLE's source with
# its Chromium dependencies) is replaced by <file>.part00, <file>.part01, ...
# of 1 GiB each; `cat <file>.part* > <file>` restores it. Smaller files are
# left alone. The parts are checked to concatenate back to the original.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

file=${1:?usage: split-asset.sh <file>}
[ -f "$file" ] || die "$file not found"
limit=$((1024 * 1024 * 1024))
size=$(wc -c < "$file")
if [ "$size" -le "$limit" ]; then
  echo "$(basename "$file"): $size bytes, kept whole"
  exit 0
fi
[ -z "$(find "$(dirname "$file")" -maxdepth 1 -name "$(basename "$file").part*" -print -quit)" ] ||
  die "parts of $(basename "$file") already exist"
want=$(sha256_of "$file")
split -b "$limit" -d -a 2 "$file" "$file.part"
got=$(cat "$file".part* | { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi; } | awk '{print $1}')
[ "$got" = "$want" ] || die "the parts of $(basename "$file") do not concatenate back to it"
rm -f "$file"
echo "$(basename "$file"): $size bytes, split into $(find "$(dirname "$file")" -maxdepth 1 -name "$(basename "$file").part*" | wc -l) parts"

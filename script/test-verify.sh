#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
# test-verify.sh <tag> <upstream-dir>
#
# Proves that the source checks fail when they should. Needs the verified
# tarball and signature in <upstream-dir>. Each case below must be refused;
# the script fails if any of them is accepted, or if the real files are not.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

tag=${1:?usage: test-verify.sh <tag> <upstream-dir>}
upstream=${2:?}
load_release "$tag"
verify="$PVMQ_ROOT/script/verify-upstream.sh"
name="qemu-$QEMU_VERSION.tar.xz"

work=$(mktemp -d "${TMPDIR:-/tmp}/pvmq-tamper.XXXXXX")
trap 'rm -rf "$work"' EXIT
failures=0

expect_refused() {
  local what=$1; shift
  if "$@" >"$work/out" 2>&1; then
    echo "FAIL: accepted $what" >&2
    cat "$work/out" >&2
    failures=$((failures + 1))
  else
    echo "ok: refused $what ($(tail -1 "$work/out"))"
  fi
}

# expect_refused_for <what> <reason> <command...>: refused, and for <reason>.
expect_refused_for() {
  local what=$1 reason=$2; shift 2
  if "$@" >"$work/out" 2>&1; then
    echo "FAIL: accepted $what" >&2
    cat "$work/out" >&2
    failures=$((failures + 1))
  elif ! grep -qF "$reason" "$work/out"; then
    echo "FAIL: refused $what, but not because of '$reason'" >&2
    cat "$work/out" >&2
    failures=$((failures + 1))
  else
    echo "ok: refused $what ($(tail -1 "$work/out"))"
  fi
}

"$verify" --offline "$tag" "$upstream" >/dev/null || die "the real tarball does not verify"
echo "ok: accepted the real tarball"

# One flipped byte in the middle of the tarball.
mkdir "$work/flip"
cp "$upstream/$name" "$upstream/$name.sig" "$work/flip/"
python3 - "$work/flip/$name" <<'PY'
import os, sys
path = sys.argv[1]
with open(path, "r+b") as f:
    f.seek(os.path.getsize(path) // 2)
    b = f.read(1)
    f.seek(-1, 1)
    f.write(bytes([b[0] ^ 0x01]))
PY
expect_refused "a tarball with one flipped byte" "$verify" --offline "$tag" "$work/flip"

# A valid signature, but by another key.
export GNUPGHOME="$work/gnupg"
mkdir "$GNUPGHOME"
chmod 700 "$GNUPGHOME"
gpg --batch --quiet --passphrase '' --quick-gen-key "pvm-qemu tamper test <test@example.com>" ed25519 sign never
other=$(gpg --batch --with-colons --list-keys | awk -F: '$1 == "fpr" {print $10; exit}')
mkdir "$work/othersig"
cp "$upstream/$name" "$work/othersig/"
gpg --batch --quiet --detach-sign -o "$work/othersig/$name.sig" "$work/othersig/$name"
expect_refused "a signature by another key" "$verify" --offline "$tag" "$work/othersig"

# The other key substituted as the release key, with its own fingerprint.
gpg --batch --armor --export "$other" > "$work/other.asc"
echo "$other" > "$work/other.fpr"
expect_refused "a key file that is not the pinned key" \
  env PVMQ_KEY="$work/other.asc" "$verify" --offline "$tag" "$work/othersig"
expect_refused "a pinned fingerprint that the key file does not hold" \
  env PVMQ_FINGERPRINT="$work/other.fpr" "$verify" --offline "$tag" "$upstream"
unset GNUPGHOME

# A correctly signed tarball whose digest differs from the pin.
mkdir -p "$work/root/releases" "$work/root/script" "$work/root/keys"
cp "$PVMQ_ROOT"/script/*.sh "$work/root/script/"
cp "$PVMQ_ROOT"/keys/* "$work/root/keys/"
[ ! -d "$PVMQ_ROOT/patches" ] || cp -R "$PVMQ_ROOT/patches" "$work/root/"
sed "s/^QEMU_SHA256=.*/QEMU_SHA256=$(printf '0%.0s' $(seq 64))/" "$PVMQ_ROOT/releases/$tag.env" > "$work/root/releases/$tag.env"
expect_refused_for "a digest that differs from releases/$tag.env" "has SHA-256" "$work/root/script/verify-upstream.sh" --offline "$tag" "$upstream"

# A patch whose context does not match exactly.
mkdir -p "$work/src" "$work/patches"
printf 'one\ntwo\nthree\nfour\nfive\n' > "$work/src/file.txt"
cat > "$work/patches/0001-test.patch" <<'EOF'
Upstream: 0123456789abcdef0123456789abcdef01234567
--- a/file.txt
+++ b/file.txt
@@ -1,5 +1,5 @@
 one
 two
-three
+THREE
 four
 changed
EOF
expect_refused "a patch whose context is off by one line" \
  "$PVMQ_ROOT/script/apply-patches.sh" "$work/patches" "$work/src" 0001-test.patch
grep -qx three "$work/src/file.txt" || { echo "FAIL: the refused patch changed the file" >&2; failures=$((failures + 1)); }

# A patch without its upstream commit.
sed '1d' "$work/patches/0001-test.patch" > "$work/patches/0002-test.patch"
expect_refused "a patch without an Upstream line" \
  "$PVMQ_ROOT/script/apply-patches.sh" "$work/patches" "$work/src" 0002-test.patch

# An Upstream line that names nothing upstream is refused for both.
cat > "$work/patches/0003-test.patch" <<'EOF'
Upstream: somewhere
--- a/file.txt
+++ b/file.txt
@@ -1,5 +1,5 @@
 one
 two
-three
+THREE
 four
 five
EOF
expect_refused_for "a QEMU patch with a bogus Upstream line" "no valid 'Upstream:' line" \
  "$PVMQ_ROOT/script/apply-patches.sh" "$work/patches" "$work/src" 0003-test.patch
expect_refused_for "a virglrenderer patch with a bogus Upstream line" "no valid 'Upstream:' line" \
  "$PVMQ_ROOT/script/apply-patches.sh" --virglrenderer "$work/patches" "$work/src" 0003-test.patch
# A pending patch applies, for QEMU as for virglrenderer.
sed 's/^Upstream: somewhere$/Upstream: pending/' "$work/patches/0003-test.patch" > "$work/patches/0004-test.patch"
if "$PVMQ_ROOT/script/apply-patches.sh" "$work/patches" "$work/src" 0004-test.patch >"$work/out" 2>&1 &&
   grep -qx THREE "$work/src/file.txt"; then
  echo "ok: applied a pending QEMU patch"
else
  echo "FAIL: a pending QEMU patch did not apply" >&2
  cat "$work/out" >&2
  failures=$((failures + 1))
fi

# The bundled virglrenderer archive, for releases that have one.
if [ -n "$VIRGL_VERSION" ]; then
  vverify="$PVMQ_ROOT/script/verify-virglrenderer.sh"
  vname=$(virgl_archive "$VIRGL_VERSION")
  "$vverify" --offline "$tag" "$upstream" >/dev/null || die "the real virglrenderer archive does not verify"
  echo "ok: accepted the real virglrenderer archive"

  mkdir "$work/vflip"
  cp "$upstream/$vname" "$work/vflip/"
  python3 - "$work/vflip/$vname" <<'PY'
import os, sys
path = sys.argv[1]
with open(path, "r+b") as f:
    f.seek(os.path.getsize(path) // 2)
    b = f.read(1)
    f.seek(-1, 1)
    f.write(bytes([b[0] ^ 0x01]))
PY
  expect_refused_for "a virglrenderer archive with one flipped byte" "has SHA-256" "$vverify" --offline "$tag" "$work/vflip"

  # The pinned digest, but a pinned commit the archive was not made from.
  mkdir -p "$work/vroot/releases" "$work/vroot/script"
  cp "$PVMQ_ROOT"/script/*.sh "$work/vroot/script/"
  cp -R "$PVMQ_ROOT/patches" "$work/vroot/"
  sed "s/^VIRGL_COMMIT=.*/VIRGL_COMMIT=$(printf 'a%.0s' $(seq 40))/" "$PVMQ_ROOT/releases/$tag.env" > "$work/vroot/releases/$tag.env"
  expect_refused_for "a virglrenderer archive from another commit than releases/$tag.env pins" "was made from commit" \
    "$work/vroot/script/verify-virglrenderer.sh" --offline "$tag" "$upstream"
fi

[ "$failures" = 0 ] || die "$failures tamper case(s) were accepted"
echo "all tamper cases refused"

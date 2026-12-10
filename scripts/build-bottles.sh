#!/usr/bin/env bash
# Rebuild bottles for every formula in this tap, from a clean slate.
#
# The formulae carry no bottle blocks. An unreachable bottle URL makes
# `brew install` fail with a 404 instead of building from source, so paste a
# block from bottles/bottle-blocks.txt into a formula only after its tarball
# is published.
#
# Usage: scripts/build-bottles.sh
# ROOT_URL_BASE defaults to this repository's GitHub releases; each formula's
# bottle goes to the release tagged with the formula name.
# Needs the tap to be trusted first (brew trust smeingast/astro).
set -euo pipefail

TAP=smeingast/astro
# Dependency order: psfex's test uses this tap's sextractor.
FORMULAE=(swarp sextractor psfex scamp skymaker stiff)
ROOT_URL_BASE="${ROOT_URL_BASE:-https://github.com/smeingast/homebrew-astro/releases/download}"
ROOT_URL_BASE="${ROOT_URL_BASE%/}"

here="$(cd "$(dirname "$0")" && pwd)"
# bottles/ holds only generated output and is git-ignored.
mkdir -p "${here}/../bottles"
cd "${here}/../bottles"

# Start clean so a stale tarball can never be published.
rm -rf serve
rm -f -- *.bottle.tar.gz *.bottle.json bottle-blocks.txt
mkdir -p serve

for f in "${FORMULAE[@]}"
do
  echo "==> ${f}"
  # Bare name on purpose: this also removes homebrew-core's sextractor, which
  # shares the Cellar rack with this tap's formula. Stop if the removal fails
  # (for example because something depends on it); `brew install` would then
  # skip the rebuild and package the old keg.
  if brew list --versions "${f}" >/dev/null
  then
    brew uninstall --force "${f}"
  fi
  brew install --build-bottle "${TAP}/${f}"
  brew bottle --json --no-rebuild --root-url="${ROOT_URL_BASE}/${f}" "${TAP}/${f}"
done

# `brew bottle` writes name--version.tag.bottle.tar.gz, but the file must be
# served as name-version.tag.bottle.tar.gz. root_url ends in /<formula>, so
# serve/<formula>/ holds exactly what to upload to that formula's release.
for f in *.bottle.tar.gz
do
  name="${f%%--*}"
  mkdir -p "serve/${name}"
  cp "${f}" "serve/${name}/${f/--/-}"
done

# Let Homebrew render the bottle blocks from the JSON it just wrote.
brew bottle --merge -- *.bottle.json >bottle-blocks.txt

echo
echo "Bottles:     bottles/serve/"
echo "Paste-ready: bottles/bottle-blocks.txt"
echo "Upload the tarballs to their releases before adding any bottle block."

#!/usr/bin/env bash
# Rebuild bottles for every formula in this tap.
#
# Bottles are NOT referenced by the formulae by default: an unreachable
# bottle URL makes `brew install` fail outright (Homebrew does not fall back
# to a source build). Only paste a block from bottles/bottle-blocks.txt into
# a formula after the matching tarball is actually published.
set -euo pipefail

TAP=stefan/astro
ROOT_URL_BASE="${ROOT_URL_BASE:-https://github.com/<youruser>/homebrew-astro/releases/download}"
cd "$(dirname "$0")/../bottles"

for f in swarp psfex scamp
do
  echo "==> ${f}"
  brew uninstall --force "${f}" >/dev/null 2>&1 || true
  brew install --build-bottle "${TAP}/${f}"
  brew bottle --json --no-rebuild --root-url="${ROOT_URL_BASE}/${f}" "${TAP}/${f}"
done

# Bottles are produced as name--version.tag.bottle.tar.gz but must be served
# as name-version.tag.bottle.tar.gz. serve/ holds the upload-ready names.
mkdir -p serve
for f in *.bottle.tar.gz; do cp "${f}" "serve/${f/--/-}"; done

echo
echo "Upload the files in bottles/serve/ to the matching GitHub release,"
echo "then paste the corresponding block from bottles/bottle-blocks.txt."

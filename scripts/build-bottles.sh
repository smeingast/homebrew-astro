#!/usr/bin/env bash
# Rebuild bottles for every formula in this tap, from a clean slate.
#
# Bottles are deliberately NOT referenced by the formulae. An unreachable
# bottle URL makes `brew install` fail outright with a 404 -- Homebrew does not
# fall back to a source build. Only paste a block from bottles/bottle-blocks.txt
# into a formula after the matching tarball is actually published.
#
# Usage:
#   ROOT_URL_BASE=https://github.com/OWNER/homebrew-astro/releases/download \
#     scripts/build-bottles.sh
# where OWNER is your actual GitHub account.
set -euo pipefail

TAP=smeingast/astro
# Dependency order: psfex's test uses this tap's sextractor.
FORMULAE=(swarp sextractor psfex scamp skymaker stiff)

if [[ -z ${ROOT_URL_BASE:-} ]]
then
  echo "ROOT_URL_BASE is not set." >&2
  echo "Set it to the base URL the bottles will actually be served from, e.g." >&2
  echo "  ROOT_URL_BASE=https://github.com/OWNER/homebrew-astro/releases/download \\" >&2
  echo "    scripts/build-bottles.sh" >&2
  exit 1
fi

# Lowercased via tr: ${VAR,,} needs bash 4, and macOS still ships bash 3.2.
root_url_lc="$(printf '%s' "${ROOT_URL_BASE}" | tr '[:upper:]' '[:lower:]')"
if [[ ${ROOT_URL_BASE} == *"<"*">"* ||
  ${root_url_lc} == *youruser* ||
  ${root_url_lc} == *//github.com/you/* ||
  ${root_url_lc} == *//github.com/owner/* ||
  ${root_url_lc} == *example.com* ]]
then
  echo "ROOT_URL_BASE still contains a placeholder: ${ROOT_URL_BASE}" >&2
  exit 1
fi

here="$(cd "$(dirname "$0")" && pwd)"
# bottles/ holds only generated output and is git-ignored, so a fresh clone
# will not have it yet.
mkdir -p "${here}/../bottles"
cd "${here}/../bottles"

# Start clean so stale tarballs from an earlier version can never be published.
rm -rf serve
rm -f -- *.bottle.tar.gz *.bottle.json bottle-blocks.txt
mkdir -p serve

for f in "${FORMULAE[@]}"
do
  echo "==> ${f}"
  # Bare name on purpose: this also removes homebrew-core's sextractor, which
  # shares the Cellar rack with this tap's formula.
  brew uninstall --force "${f}" >/dev/null 2>&1 || true
  brew install --build-bottle "${TAP}/${f}"
  brew bottle --json --no-rebuild --root-url="${ROOT_URL_BASE}/${f}" "${TAP}/${f}"
done

# `brew bottle` writes name--version.tag.bottle.tar.gz, but the file must be
# served as name-version.tag.bottle.tar.gz. root_url ends in /<formula>, so
# serve/<formula>/ mirrors exactly what to upload to that formula's release.
for f in *.bottle.tar.gz
do
  name="${f%%--*}"
  mkdir -p "serve/${name}"
  cp "${f}" "serve/${name}/${f/--/-}"
done

# Regenerate the paste-ready blocks from the receipts just produced, so
# bottle-blocks.txt can never describe an older build than serve/ holds.
"${here}/bottle-blocks.py" "${ROOT_URL_BASE}" "${FORMULAE[@]}" >bottle-blocks.txt

echo
echo "Bottles:     bottles/serve/"
echo "Paste-ready: bottles/bottle-blocks.txt"
echo "Upload the tarballs to their releases BEFORE adding any bottle block."

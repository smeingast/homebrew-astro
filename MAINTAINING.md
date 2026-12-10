# Maintaining the tap

## Local setup

Homebrew loads formulae only from a tap, so link this checkout into place and
trust it:

```sh
mkdir -p "$(brew --repository)/Library/Taps/smeingast"
ln -sfn "$PWD" "$(brew --repository)/Library/Taps/smeingast/homebrew-astro"
brew trust smeingast/astro
```

Check a formula with the same commands CI runs. The `--include-test` flag
matters for `psfex`, whose test runs this tap's `sextractor`.

```sh
brew install --build-from-source --include-test smeingast/astro/<formula>
brew test smeingast/astro/<formula>
brew audit --strict --online smeingast/astro/<formula>
brew linkage --test smeingast/astro/<formula>
brew style smeingast/astro
python3 -m unittest discover -s scripts/tests
```

All formula tests run offline (`deny_network_access!`).

## Snapshot pins

Each formula pins one upstream commit with three lines (`url` pointing at the
commit archive, `version`, and `sha256`), and its `head` line names the
repository and branch to follow. The version has the form
`<base>.<YYYYMMDD>`, with a trailing `.<N>` only for a second commit on the
same day. The base is the numeric part of `AC_INIT` in that commit's
`configure.ac`, padded or cut to three components (`2.15.1dev` becomes
`2.15.1`), and the date is the committer date in UTC. A snapshot never gets a
lower version than the one before it. If upstream lowers `AC_INIT` or a commit
carries an older date, the script keeps the previous base or date and says so
in its summary.

`scripts/bump-snapshots.py` moves the pins. For each formula it asks the
GitHub API for the tip of the `head` branch. When the tip has moved, it
downloads the archive, hashes it, reads `AC_INIT`, and rewrites the three
lines. It also drops a `bottle` block or a `revision` line, since neither
applies to a new version.

```sh
scripts/bump-snapshots.py --check      # exit status 2 if a bump is pending
scripts/bump-snapshots.py --dry-run    # print the changes without writing
scripts/bump-snapshots.py [formula...] # rewrite the formulae
```

Without a token the GitHub API allows 60 requests per hour. If the script
reports HTTP 403, set `GH_TOKEN`, for example with `GH_TOKEN=$(gh auth token)`.

## CI and the weekly bump

`.github/workflows/ci.yml` runs on every pull request, on pushes to `main`,
and on manual dispatch, using a `macos-26` runner. It runs the script tests
and `brew style`, then builds, tests, audits, and checks the linkage of every
formula a pull request touches (all six on `main`). A change to `sextractor`
also rebuilds `psfex`.

`.github/workflows/bump-snapshots.yml` runs every Monday at 05:23 UTC. It runs
the bump script, pushes the result to the branch `automation/master-snapshots`,
and opens one pull request, or updates the open one. It never merges. If one
formula fails to bump, the others still go into the pull request and the job
is marked as failed, so GitHub sends a notification.

The workflow can open its pull request only when "Allow GitHub Actions to
create and approve pull requests" is enabled under Settings > Actions >
General. With the default `GITHUB_TOKEN`, the CI runs on that pull request
wait until someone with write access clicks "Approve workflows to run". A
`BUMP_TOKEN` secret avoids this click. It is a fine-grained personal access
token for this repository with read and write access to contents and pull
requests, and the workflow uses it whenever it exists.

GitHub disables scheduled workflows after 60 days without activity in the
repository. If that happens, re-enable the workflow in the Actions tab.

## Build fixes

| Formula | Fix | Reason |
|---|---|---|
| swarp, psfex, skymaker | `-std=gnu17` | The bundled WCS code (`src/wcs/lin.c`) still uses K&R function definitions, which C23 removed; autoconf 2.72 and later select `-std=gnu23`. |
| skymaker | libomp via `-Xpreprocessor -fopenmp` and `-lomp` | Apple clang has no OpenMP runtime, and Homebrew's compiler shim strips a bare `-fopenmp`. |
| skymaker | add a missing `;` in `src/rasters.c` | The fallback for systems without `sincos()`, which includes macOS, does not compile. |
| stiff | `-fcommon`, `autoreconf`, and a fix for `$with_libz_libdir` in `configure.ac` | The 2018 headers define globals in several translation units, the bundled `config.guess` from 2008 does not know arm64 macOS, and the zlib option sets the wrong variable. |
| sextractor, swarp, skymaker | initialize `status` to 0 in `open_cfitsio()` (`src/fits/fitscat.c`) | CFITSIO expects a zero status on entry. Without it, reading tile-compressed (`.fz`) images fails at random. |
| all but skymaker | point the default `XSL_URL` at `opt_pkgshare` | `configure.ac` sets the stylesheet path after parsing `--with-xsl_url`, so the flag has no effect and the binaries would carry the versioned Cellar path. |

sextractor and scamp need no `-std=gnu17`, since their `master` branches
replaced the old WCS code. The pin also applies to `--HEAD` builds; drop it
once upstream modernizes the code. The source patches match loosely and do
nothing once upstream fixes the problem, except the zlib fix in stiff, which
fails loudly instead because stiff has not changed since 2018.

sextractor still cannot read tile-compressed images with 8-bit pixels (for
example an fpacked WeightWatcher weight map). `readbintabparam_head()` in
`src/fits/fitshead.c` takes the compressed table for a binary table and stops
with "Malformed FITS binary-table header". This is not patched here.

## Bottles

The formulae have no bottles. Every bump changes the version, which
invalidates any bottle, and a bottle URL that does not resolve makes
`brew install` fail instead of building from source.

`scripts/build-bottles.sh` builds bottles for all six formulae into
`bottles/` (git-ignored) and writes the matching `bottle do` blocks to
`bottles/bottle-blocks.txt`. `bottles/serve/<formula>/` holds the file to
upload to the GitHub release tagged with the formula name. Add a formula's
block, after its `livecheck` block, only once the tarball is online. The
script uninstalls each formula by its bare name first, which for `sextractor`
removes whichever version is installed, core or tap.

Design decisions and earlier test results are recorded in
[PLAN.md](PLAN.md).

# smeingast/astro — Homebrew tap for Astromatic software

Formulae for the [Astromatic](https://www.astromatic.net) astronomical toolchain.
Every formula builds a pinned commit of the upstream **master** branch, not the
last release.

| formula | stable (snapshot) | pinned master commit | installs |
|---|---|---|---|
| `swarp` | 2.42.0.20260902 | [`2f7e8b6`](https://github.com/astromatic/swarp/commit/2f7e8b62a2ff78fa1dbd5d964cca7467f6e1966e) | `swarp` |
| `sextractor` | 2.29.0.20260916 | [`90296de`](https://github.com/astromatic/sextractor/commit/90296de1a23607f2501864d4d6c1f757755f0ee7) | `sex`, `ldactoasc` |
| `psfex` | 3.24.2.20250327 | [`25a586d`](https://github.com/astromatic/psfex/commit/25a586d16ba02d7ac06956e64d4e60ab85ed276c) | `psfex` |
| `scamp` | 2.15.1.20261130 | [`8347530`](https://github.com/astromatic/scamp/commit/83475300f2ce5a1647c78d2899c92b10f8a61c4d) | `scamp` |
| `skymaker` | 4.3.0.20250402 | [`534967b`](https://github.com/astromatic/skymaker/commit/534967bae04f1bdd305836f04eea1d3ae1d59d9c) | `sky` |
| `stiff` | 2.7.1.20180527 | [`6f74922`](https://github.com/astromatic/stiff/commit/6f74922a43adc892cec26233ad3560807d01d422) | `stiff` |

## Install

```sh
brew tap smeingast/astro                 # or symlink this repo, see below
brew trust smeingast/astro               # Homebrew >= 7 refuses untrusted taps
brew install smeingast/astro/swarp
brew install smeingast/astro/sextractor  # see "SExtractor" below first
brew install smeingast/astro/psfex
brew install smeingast/astro/scamp
brew install smeingast/astro/skymaker
brew install smeingast/astro/stiff
```

Always use the fully qualified `smeingast/astro/<formula>` name. For
`sextractor` this matters: a bare `brew install sextractor` installs
homebrew-core's release build instead.

## Master snapshots

Each formula's stable `url` is the GitHub archive of one master commit, with
its checksum and an explicit version:

```
<base>.<YYYYMMDD>        e.g. 2.15.1.20261130
<base>.<YYYYMMDD>.<N>    only for another commit on the same date
```

- `base` is the numeric part of upstream's `AC_INIT` version on that commit
  (`2.15.1dev` becomes `2.15.1`), padded to three components. A fourth
  component is dropped (`2.7.1.1` becomes `2.7.1`) and the bump summary says
  so: `2.7.1.1.<date>` would sort below the `2.7.1.<date>` pin before it.
- `YYYYMMDD` is the commit's committer date in UTC.

Homebrew sorts every snapshot above the release it is based on
(`2.15.1.20261130 > 2.15.0`), so `brew upgrade` moves from a release keg to a
snapshot and from one snapshot to the next. The version never goes backwards:
if upstream lowers `AC_INIT`, the previous base is kept, and an older commit
date keeps the previous date.

`scripts/bump-snapshots.py` moves the pins: it asks the GitHub API for each
repository's master tip and, when it moved, downloads the archive, hashes it,
reads `AC_INIT` from its `configure.ac`, and rewrites `url`, `version` and
`sha256`. A weekly GitHub Action runs it and opens a pull request (see below).
By hand:

```sh
scripts/bump-snapshots.py --check      # exit 2 if a bump is pending
scripts/bump-snapshots.py --dry-run    # show what would change
scripts/bump-snapshots.py [formula...] # rewrite the formulae
```

Unauthenticated, the GitHub API allows 60 requests per hour. If the script
reports `HTTP 403`, export `GH_TOKEN` (for example `GH_TOKEN=$(gh auth token)`).

### Live master instead of the pinned snapshot

```sh
brew install --HEAD smeingast/astro/scamp
brew upgrade --fetch-HEAD smeingast/astro/scamp   # refresh it later
```

A formula's stable and HEAD builds both live in the Cellar, but only one can be
linked at a time. To switch:

```sh
brew unlink scamp && brew install --HEAD smeingast/astro/scamp
brew unlink scamp && brew install smeingast/astro/scamp
```

`--HEAD` is never automatic; a plain `brew install`/`brew upgrade` stays on the
pinned snapshot. Right after a bump the two are the same commit.

## SExtractor

This tap's `sextractor` has the same name as homebrew-core's. Both use the
Cellar rack `$(brew --cellar)/sextractor`, so only one of them can be installed
at a time. To switch from core to this tap:

```sh
brew uses --installed sextractor          # see what depends on it
brew uninstall homebrew/core/sextractor
brew install smeingast/astro/sextractor
```

Switching back is the mirror image (`brew uninstall smeingast/astro/sextractor`,
then `brew install sextractor`). The install receipt records which tap the keg
came from, so `brew upgrade` follows that provider afterwards. Do not use
`--force` to get both.

`psfex` declares `depends_on "smeingast/astro/sextractor" => :test`: its test
feeds a SExtractor catalogue into PSFEx, and it uses this tap's build.

## Build fixes per formula

| formula | `-std=gnu17` | other |
|---|---|---|
| swarp | yes: K&R definitions in `src/wcs/lin.c:201` | |
| sextractor | no: master's `src/wcs` is ANSI C | |
| psfex | yes: K&R definitions in `src/wcs/lin.c:201` | |
| scamp | no: master's `src/wcs` is ANSI C | |
| skymaker | yes: `src/wcs/lin.c:201`, `src/random.c:49` | libomp via `-Xpreprocessor -fopenmp` and `-lomp`; adds a missing `;` at `src/rasters.c:155` |
| stiff | no | `-fcommon` for the 2018 headers; `autoreconf` to refresh the 2008 `config.guess`/`config.sub`; fixes the `$with_libz_libdir` typo in `configure.ac` |

The `-std=gnu17` pin exists because autoconf >= 2.72 selects `-std=gnu23`, and
C23 removed K&R function definitions. It is unconditional, so it also applies
to `--HEAD` builds; drop it once upstream modernises the code.

## A note on PLPlot

`scamp` and `psfex` depend on `plplot`, which is what produces their diagnostic
check-plots (`CHECKPLOT_TYPE`). Those plots are the normal way to inspect an
astrometric solution or a PSF model, so they are treated as core functionality
here rather than an extra.

The cost is install weight: `plplot` drags in cairo/pango/glib/X11 and friends,
about 35 packages in total. Homebrew no longer supports per-formula build
options, so this is all-or-nothing. If you never look at check-plots, drop
`depends_on "plplot"` and the `--enable-plplot`/`--with-plplot-*` configure
flags from the formula and rebuild; SCAMP and PSFEx both build and run fine
without it (configure just reports "Plotting deactivated").

## Developing this tap locally

Homebrew only loads formulae from a tap, so symlink this repo into place:

```sh
mkdir -p "$(brew --repository)/Library/Taps/smeingast"
ln -sfn "$PWD" "$(brew --repository)/Library/Taps/smeingast/homebrew-astro"
brew trust smeingast/astro
```

Then the usual loop:

```sh
brew install --build-from-source smeingast/astro/<formula>
brew test smeingast/astro/<formula>
brew audit --strict --online smeingast/astro/<formula>
brew linkage --test smeingast/astro/<formula>
python3 -m unittest discover -s scripts/tests -v   # bump script tests
```

All tests run offline (`deny_network_access!`).

## CI and the bump bot

- `.github/workflows/ci.yml` runs on pull requests, pushes to `main` and manual
  dispatch, on a `macos-26` (arm64) runner. It taps the checkout, runs
  `brew trust` on it, runs the script tests and `brew style`, then builds,
  tests, audits and checks linkage of the changed formulae (all six on `main`).
  A change to `sextractor` also rebuilds `psfex`.
- `.github/workflows/bump-snapshots.yml` runs every Monday at 05:23 UTC and on
  manual dispatch. It runs the bump script, force-pushes the result to the
  branch `automation/master-snapshots`, and opens or updates one pull request.
  It never merges. If a formula fails to bump, the others are still in the PR
  and the job fails so that you get a notification.

Repository settings this needs (not changed by anything in this repo):

- Settings -> Actions -> General -> "Allow GitHub Actions to create and approve
  pull requests" must be enabled, or the bot cannot open its PR.
- With the default `GITHUB_TOKEN`, GitHub does not start CI on its own for a
  PR the bot opened or updated: the runs wait until someone with write access
  clicks "Approve workflows to run". To avoid that, add a `BUMP_TOKEN` secret
  (a fine-grained personal access token for this repository with Contents and
  Pull requests read/write, or a GitHub App token). The workflow uses it
  automatically when it exists.
- GitHub disables scheduled workflows after 60 days without repository
  activity. Re-enable it in the Actions tab if that happens.

## Bottles

Bottles are out of scope for the snapshot formulae for now. Every bump changes
the version, so it invalidates any bottle, and an unreachable bottle URL makes
`brew install` fail outright: Homebrew does *not* fall back to building from
source. The bump script therefore removes a `bottle do` block when it rewrites a
formula. No formula has one today.

The tooling is still there:

```sh
ROOT_URL_BASE=https://github.com/smeingast/homebrew-astro/releases/download \
  scripts/build-bottles.sh
```

The script wipes `bottles/` first (so a stale tarball can never be published),
rebuilds each of the six formulae with `--build-bottle`, and regenerates
`bottles/bottle-blocks.txt` from the fresh receipts. It refuses to run without a
real `ROOT_URL_BASE`. It uninstalls each formula by its bare name first, which
for `sextractor` removes whichever provider (core or this tap) is installed.

`bottles/serve/<formula>/` mirrors the upload target: upload the file in
`serve/swarp/` to the release tagged `swarp`, and so on. Only once a tarball is
actually reachable, paste that formula's block from `bottles/bottle-blocks.txt`
into its `.rb`, after the `livecheck` block (`brew style` rejects a `bottle`
block above `head`).

Everything under `bottles/` is generated and git-ignored — it is tied to one
`ROOT_URL_BASE` and one build, so a checked-in copy would go stale silently.

The arm64_tahoe bottles built earlier (swarp 2.41.5, psfex 3.24.2, scamp
2.15.0) belong to the old release-tag formulae. They are not referenced and do
not match the snapshots or the current `arm64_golden_gate` tag.

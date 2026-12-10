# smeingast/astro — Homebrew tap for Astromatic software

Formulae for the [Astromatic](https://www.astromatic.net) astronomical toolchain.

| formula | stable | HEAD | notes |
|---|---|---|---|
| `swarp` | 2.41.5 | 2.42.0 (master) | stable release is from 2021; `--HEAD` is 28 commits newer |
| `psfex` | 3.24.2 | master | |
| `scamp` | 2.15.0 | 2.15.1dev (master) | |

SExtractor itself is **not** shipped here — it already exists in homebrew-core.

## Install

```sh
brew tap smeingast/astro                 # or symlink this repo, see below
brew trust smeingast/astro               # Homebrew >= 7 refuses untrusted taps
brew install smeingast/astro/swarp
brew install smeingast/astro/psfex
brew install smeingast/astro/scamp
```

### Latest git master instead of the tagged release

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
tagged release.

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
```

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

## Bottles

Bottle blocks are deliberately **not** present in the formulae. An unreachable
bottle URL makes `brew install` fail outright — Homebrew does *not* fall back to
building from source. So publish first, paste second.

```sh
ROOT_URL_BASE=https://github.com/smeingast/homebrew-astro/releases/download \
  scripts/build-bottles.sh
```

The script wipes `bottles/` first (so a stale tarball can never be published),
rebuilds each formula with `--build-bottle`, and regenerates
`bottles/bottle-blocks.txt` from the fresh receipts. It refuses to run without a
real `ROOT_URL_BASE`.

`bottles/serve/<formula>/` mirrors the upload target: upload the file in
`serve/swarp/` to the release tagged `swarp`, and so on. Only once a tarball is
actually reachable, paste that formula's block from `bottles/bottle-blocks.txt`
into its `.rb`, directly under the `license` line.

Everything under `bottles/` is generated and git-ignored — it is tied to one
`ROOT_URL_BASE` and one build, so a checked-in copy would go stale silently.
Run the script when you are ready to publish.

Currently built (arm64_tahoe / macOS 26 Tahoe on Apple silicon only): swarp 2.41.5,
psfex 3.24.2, scamp 2.15.0. Other platforms would need their own bottle runs.

## The C23 build fix

All Astromatic packages vendor an old WCS library (`src/wcs`) that uses K&R
function definitions. These were removed in C23, and autoconf >= 2.72 selects
`-std=gnu23` by default, so every one of these packages fails to compile on a
current Homebrew. Each formula pins the language back with:

```ruby
ENV.append "CFLAGS", "-std=gnu17"
```

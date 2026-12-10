# smeingast/astro

Homebrew formulae for the [Astromatic](https://www.astromatic.net) software
suite. Each formula builds a pinned commit of the upstream `master` branch on
GitHub, not the last tagged release, because several of these tools have not
seen a release in years while their `master` branches kept moving.

| Formula | Command | Purpose |
|---|---|---|
| `sextractor` | `sex`, `ldactoasc` | Extract source catalogs from astronomical images |
| `scamp` | `scamp` | Compute astrometric and photometric solutions |
| `swarp` | `swarp` | Resample and co-add FITS images |
| `psfex` | `psfex` | Model the point spread function |
| `skymaker` | `sky` | Simulate astronomical images |
| `stiff` | `stiff` | Convert FITS images to TIFF |

## Install

```sh
brew tap smeingast/astro
brew trust smeingast/astro    # Homebrew 7 and later refuse untrusted taps
brew install smeingast/astro/scamp
```

Always use the full name `smeingast/astro/<formula>`. The formulae build from
source; there are no prebuilt bottles. A build takes a few minutes, most of it
spent on dependencies. `scamp` and `psfex` need PLPlot and ImageMagick for
their diagnostic plots, which adds about 35 packages.

### SExtractor

homebrew-core also has a `sextractor` formula, built from the last release.
Both install into the same Cellar directory, so only one of them can be
installed at a time. To replace the core version with this one:

```sh
brew uninstall homebrew/core/sextractor
brew install smeingast/astro/sextractor
```

To switch back, uninstall `smeingast/astro/sextractor` and run
`brew install sextractor`. If other formulae depend on SExtractor,
`brew uses --installed sextractor` lists them. SExtractor reads
tile-compressed (`.fz`) images, except those with 8-bit pixels such as
compressed weight maps from WeightWatcher, which it rejects.

## Updates

A weekly job checks the upstream repositories and moves the pins when `master`
has new commits, so `brew upgrade` picks up new snapshots. The version of a
snapshot is the upstream version followed by the commit date, for example
`2.15.1.20261130` for the SCAMP commit of 30 November 2026. It always sorts
above the release it is based on.

To build the newest commit instead of the pinned one, install with `--HEAD`
and refresh it with `--fetch-HEAD`:

```sh
brew install --HEAD smeingast/astro/scamp
brew upgrade --fetch-HEAD smeingast/astro/scamp
```

Both builds can stay installed, but only one is linked. Switch between them
with `brew unlink scamp` followed by `brew link --HEAD smeingast/astro/scamp`
or `brew link smeingast/astro/scamp`.

## Platforms

The formulae are tested on macOS 27 (Apple silicon) and, in CI, on macOS 26
(Apple silicon). Intel Macs and Linux are untested.

## License

The Astromatic tools are GPL-3.0-or-later. Notes for maintaining this tap are
in [MAINTAINING.md](MAINTAINING.md).

# Astromatic Homebrew Tap — Implementation Plan

## 0. Verified findings (all empirically tested on macOS arm64, Homebrew 6.0.18, autoconf 2.73)

### sextractor (homebrew-core)
- **Version-current**: formula pins 2.28.2; latest upstream tag is 2.28.2 (2025-01-19). No newer release.
- **But broken from source**: `brew install --build-from-source sextractor` FAILS (exit 1).
  Root cause: autoconf 2.73 `AC_PROG_CC` selects `-std=gnu23`; the bundled `src/wcs/*.c`
  (cel.c, lin.c, proj.c, wcs.c) uses K&R function definitions, removed in C23.
  Users never notice because a prebuilt bottle exists for every current platform.
- Same root cause affects all three new targets.

### Upstream state of the three targets
| pkg | latest tag | tag date | master version | commits ahead | build deps |
|---|---|---|---|---|---|
| scamp | v2.15.0 | 2026-04-12 | 2.15.1dev | 2 | fftw, openblas, curl, plplot(opt) |
| psfex | 3.24.2 | 2023-04-13 | 3.24.2 | 3 | fftw, openblas, plplot(opt) |
| swarp | 2.41.5 | 2021-02-13 | 2.42.0 | 28 | cfitsio only |

All GPL-3.0-or-later. All autotools + `autogen.sh`, same layout as sextractor.
**All 6 variants (3 tags + 3 masters) were built successfully** with the C23 fix; binaries run.

### Proof of concept already green
`Formula/swarp/swarp.rb` written and verified:
- `brew install --build-from-source smeingast/astro/swarp` -> exit 0
- `brew test smeingast/astro/swarp` -> exit 0
- `brew audit --strict --online smeingast/astro/swarp` -> exit 0, no warnings
- `brew install --HEAD smeingast/astro/swarp` -> exit 0, builds 2.42.0 from master

## 1. Tap layout (verified working)
- The project folder itself IS the tap `smeingast/astro`, git-init'ed, and symlinked to
  `$(brew --repository)/Library/Taps/smeingast/homebrew-astro`. Homebrew follows the symlink.
- Homebrew REQUIRES formulae to live in a tap (installing a bare `./foo.rb` path is rejected).
- Per-package subfolders under `Formula/` are discovered fine: `Formula/swarp/swarp.rb` resolves.

## 2. The core fix
```ruby
# Bundled WCS library uses K&R definitions, removed in C23.
# autoconf 2.73 selects -std=gnu23 by default.
ENV.append "CFLAGS", "-std=gnu17"
```
CFLAGS lands after `CC=... -std=gnu23` on the command line, so the later `-std` wins. Verified.
`ENV.append "CFLAGS", ...` is the public SharedEnvExtension API and confines the override to C.
Alternatives considered and rejected: patching ~4 files of K&R source (invasive, breaks on upstream
bump); setting `ac_cv_prog_cc_c23=no` (relies on autoconf-internal cache variable names).

## 3. Per-formula specification

### swarp (DONE)
deps: cfitsio | build: autoconf, automake, libtool
configure: `--with-cfitsio-libdir/-incdir`
test: bundled `test/test.fits` -> resample -> assert `out.fits`

### psfex
deps: fftw, openblas, plplot | build: autoconf, automake, libtool
configure: `--enable-openblas --with-openblas-libdir/-incdir --with-fftw-libdir/-incdir
           --enable-plplot --with-plplot-libdir --with-plplot-incdir=<plplot>/include/plplot`
openblas include shim: reuse homebrew-core sextractor's `include/openblas` fallback logic.
test: **corrected** — no upstream fixtures, so the test generates one: `depends_on "sextractor" => :test`,
      run `sex` with a VIGNET/SNR_WIN parameter file to make a FITS_LDAC catalogue, then run psfex and
      assert `prepsfex.psf` plus a PNG check-plot. `config/*` is already installed to pkgshare by
      `make install` (`dist_pkgdata_DATA`) and must NOT be installed again.

### scamp
deps: fftw, openblas, plplot, curl (`uses_from_macos "curl"`) | build: autoconf, automake, libtool
configure: as psfex plus curl is auto-detected via `curl-config`.
test: **corrected** — upstream `tests/` is NOT network-dependent. `test_integration01.conf`
      sets `ASTREF_CATALOG FILE` and points at a bundled local GAIA catalogue, so it runs fully
      offline; only the pass/fail *validation* uses Python/astropy. The formula therefore installs
      the ~10MB subset of `tests/extra` the run needs (of 78MB total) and asserts the real outputs:
      `.head`, the XML, and a PNG check-plot. Runtime ~2s.

### sextractor
Two tracks:
1. ~~Upstream: open a homebrew-core PR adding `ENV.append "CFLAGS", "-std=gnu17"`.~~
   **RESOLVED UPSTREAM.** homebrew-core merged its own C23 backport (Homebrew/homebrew-core#311003,
   2026-09-15), then moved to sextractor 2.29.0. Our drafted PR was never sent and has been removed.
2. ~~Local tap formula~~ **DROPPED.** Tap-qualifying the name only disambiguates *lookup*; a tap
   `sextractor` shares the Cellar rack `/opt/homebrew/Cellar/sextractor` with the core formula and
   the two cannot be installed simultaneously. Not worth the footgun. The tap ships swarp/psfex/scamp
   only; sextractor stays in core.

## 4. `@latest` / git-master strategy
Chosen: a `head` block in each formula.
```ruby
head "https://github.com/astromatic/scamp.git", branch: "master"
```
- `brew install --HEAD smeingast/astro/scamp` builds current master.
- `brew upgrade --fetch-HEAD` refreshes it.
- Stable and HEAD kegs coexist in the Cellar; only one is linked at a time
  (`brew unlink` required to switch — verified).
Rejected alternative: separate `scamp@latest.rb`. It would allow both linked at once but both
install `bin/scamp`, so it needs `keg_only :versioned_formula` and manual PATH work. Only worth
it if simultaneous stable+master access is actually needed.
Note: swarp's stable release is from 2021 and master is 28 commits / one minor version ahead,
so `--HEAD` is the more useful default there.

## 5. Execution order
1. swarp — done, green.
2. psfex — add formula, verify install/test/audit, verify `--HEAD`.
3. scamp — same, plus confirm curl detection.
4. sextractor — homebrew-core PR. OBSOLETE: fixed upstream in Homebrew/homebrew-core#311003
   (2026-09-15) before ours was sent. Drafts under `upstream/homebrew-core/` removed; see git history.
5. Bottles: built locally for arm64_tahoe via `scripts/build-bottles.sh`, verified by pouring them
   from a local HTTP server (`brew install` -> "Pouring", `brew test` -> pass). Bottle blocks are
   staged in `bottles/bottle-blocks.txt` and deliberately NOT active in the formulae, because an
   unreachable bottle URL makes `brew install` fail with a 404 instead of falling back to source
   (verified). Paste them in only after publishing the tarballs.

## 6. Known risks
- ~~plplot detection is nondeterministic~~ **WITHDRAWN — this was wrong.** `acx_plplot.m4`
  guards the pkg-config branch with `if test x$2 = x && test x$1 = x`, so passing explicit
  `--with-plplot-libdir/-incdir` (as all formulae do) makes the pkg-config path unreachable.
  Detection is deterministic. PLPlot linkage is now verified *functionally* instead of assumed:
  both the psfex and scamp tests render a PNG check-plot and assert the file exists.
- **plplot dependency weight**: DECIDED — hard dependency. It enables the check-plots that are the
  normal way to inspect an astrometric solution or PSF model, and Homebrew no longer supports
  per-formula build options, so it is all-or-nothing. Cost: ~35 transitive packages
  (cairo/pango/glib/X11). Documented in README with instructions to strip it if unwanted.
- **openblas header migration**: homebrew-core currently ships headers in `include/`, not
  `include/openblas`. Keep the fallback shim so a future migration does not break the build.
- **No bottles**: every install compiles from source (~15 s each). Acceptable for a personal tap.
- **swarp/psfex/scamp upstream is low-activity**; pinned tags may go stale. `--HEAD` mitigates.
- The `-std=gnu17` pin is a workaround, not a fix, and it is **unconditional — including for
  `--HEAD` builds**. If upstream ever adopts C23 features the pin becomes the failure rather than
  the cure. Track upstream; drop or condition the pin once `src/wcs` is modernised.
- **Verification is single-platform**: everything below was tested only on macOS 26 Tahoe arm64 with one
  toolchain. Linux and Intel macOS are untested. The formulae carry no platform restriction, so
  that support is implied but unproven. CI would be needed to make the claim honest.

# Astromatic Homebrew Tap — Implementation Plan

## 2026-12 master-snapshot edition (macOS 27.2.1 arm64, Homebrew 7.0.20)

Toolchain: Apple clang 21.0.0, autoconf 2.73, automake 1.20, libtool 2.6.2.
Bottle tag is now `arm64_golden_gate`. Homebrew 7 refuses untrusted taps until
`brew trust smeingast/astro` has been run.

### Decisions
- **All six Astromatic tools** are shipped: swarp, sextractor, psfex, scamp, skymaker, stiff.
- **Master snapshots, not releases.** Each stable `url` is the GitHub archive of one master commit,
  with `version "<base>.<YYYYMMDD>[.<N>]"`: `base` = numeric prefix of `AC_INIT` padded to three
  parts, date = committer date (UTC), `.<N>` only for another commit on the same date. Checked with
  Homebrew 7.0.20 `Version`: every snapshot sorts above its release, and
  `X.D < X.D.1 < X.D.10`-style suffixes, `X.D.n < X.(D+1)` and `X.* < (X+1).*` all hold.
  `head` stays for live master. `livecheck` is `skip` (the bump script owns updates).
- **sextractor is shipped again, under the same name as homebrew-core's.** This reverses the
  earlier "DROPPED" decision below; it is the user's decision. The rack collision is accepted and
  documented in README.md ("SExtractor"): only one provider can be installed at a time.
  `depends_on "smeingast/astro/sextractor" => :test` in psfex selects this tap's formula;
  `brew deps --include-test smeingast/astro/psfex` lists `smeingast/astro/sextractor`, and the
  psfex test runs `/opt/homebrew/opt/sextractor/bin/sex`. Qualification does not create a separate
  rack.
- **Auto-bump**: `scripts/bump-snapshots.py` (stdlib only, offline unit tests in `scripts/tests/`)
  plus a weekly GitHub Action that opens one rolling PR. Monotonic by construction: a lower
  `AC_INIT` keeps the previous base, an older commit date keeps the previous date, and the PR body
  says so. A stale `bottle do` block is removed on bump.
- **CI** builds/tests/audits on `macos-26` and runs `brew trust` on its own checkout (the
  documented command; no trust bypass).
- Homebrew 7 idioms: `formula_opt_lib/include/bin/prefix` instead of `Formula["x"].opt_*`/`.lib`,
  `deny_network_access!` in all six (proves the tests are offline), and `version` between `url`
  and `sha256`.

### Initial pins (committer dates confirmed via the GitHub API on 2026-12-10)
| formula | commit | committed (UTC) | AC_INIT | version | last release |
|---|---|---|---|---|---|
| swarp | 2f7e8b62 | 2026-09-02 | 2.42.0 | 2.42.0.20260902 | 2.41.5 |
| sextractor | 90296de1 | 2026-09-16 | 2.29.0 | 2.29.0.20260916 | 2.29.0 (core) |
| psfex | 25a586d1 | 2025-03-27 | 3.24.2 | 3.24.2.20250327 | 3.24.2 |
| scamp | 83475300 | 2026-11-30 | 2.15.1dev | 2.15.1.20261130 | v2.15.0 |
| skymaker | 534967ba | 2025-04-02 | 4.3.0 | 4.3.0.20250402 | 3.10.5 |
| stiff | 6f74922a | 2018-05-27 | 2.7.1 | 2.7.1.20180527 | 2.4.0 |

### Per-repo findings on master
- **C23 / `-std=gnu17`** is no longer universal. Still needed for swarp and psfex
  (`src/wcs/lin.c:201` is K&R) and skymaker (same, plus `src/random.c:49 static double gammln();`).
  Not needed for sextractor and scamp: their `src/wcs` is ANSI on master; both build with the
  default `-std=gnu23`. stiff builds with `-std=gnu23` too.
- **sextractor** master configures CFITSIO through `ACX_CFITSIO`, so it now depends on cfitsio
  as well as fftw and openblas. Only the test fixtures are installed (the generated
  `tests/Makefile*` would carry shim paths). The test runs the model-fitting path
  (XMODEL/MAG_MODEL/SPREAD_MODEL, FFTW + OpenBLAS), checks that every XMODEL_IMAGE value is finite,
  and reads the FITS_LDAC output back with `ldactoasc`.
  Dropped stretch item: running `sex` on an `fpack`-compressed copy of `galaxies.fits` fails with
  `*Error* while reading galaxies.fits.fz` (exit 1, once an abort with exit 134). Before it, the
  output carries a `FITSIO status = N` line whose N changes from run to run on the same input
  (117, 118, 120, 122, 123 seen; texts such as "too many I/O drivers" or "unknown error status"),
  which suggests an uninitialised status in the `.fz` reader path; not diagnosed further. An fpacked
  weight map fails earlier with `Malformed FITS binary-table header`. Unrelated to linkage, so not
  part of the test.
- **psfex**: unchanged apart from the snapshot header. ImageMagick stays: PSFEx still shells out to
  `convert` (`src/cplot.c:128-137`) and ignores its exit status, so the test now checks that the
  check-plot is a PNG of 800x600 (`convert -geometry`); PLPlot alone writes 720x540.
- **scamp**: master tries `magick`, then `convert` (`src/prefs.c` `get_magick()`). Test now also
  asserts `CRVAL1` in the `.head` and that `fgroups_1.png` is an 800x600 PNG (only the ImageMagick
  resize gives 800x600).
- **skymaker** (binary `sky`): deps cfitsio, fftw (`libfftw3f_threads`), libomp on macOS. OpenMP via
  `-Xpreprocessor -fopenmp` (superenv strips a bare `-fopenmp` but keeps this form) plus `-lomp` in
  `LIBS`. `config.log` reports `checking for OpenMP flag of C compiler... none` (the flags are
  already in CFLAGS/LIBS, so no extra flag is needed), `config.h` has `HAVE_OPENMP 1` and
  `USE_THREADS 1`, and `otool -L bin/sky` lists `libomp.dylib` and `libfftw3f_threads.3.dylib`.
  **Upstream bug found:** `src/rasters.c:155` lacks a `;` in the `#else` branch of `HAVE_SINCOS`.
  macOS has no `sincos()`, so that branch is compiled and the build fails. Fixed with a tolerant
  `inreplace ... audit_result: false` so that an upstream fix does not break the build.
  The shipped `config/sample.list` references a raster file that is not distributed, so the test
  writes its own one-star/one-galaxy list. A 128x128 run gives a background of ~2900 ADU and a
  star peak of ~29000 ADU at (64,64), so the image is not degenerate.
- **stiff** (dead upstream since 2018): `configure.ac:186` passes the never-set `$with_libz_libdir`
  (the option at `:119` is `--with-z-libdir`), fixed by `inreplace`. The headers define globals
  without `extern`, so `-fcommon` is needed. `autoreconf --force --install` refreshes
  `autoconf/config.guess`/`config.sub` from 2008-01 to 2026-05-17. Only the `AC_HEADER_STDC` and
  `AC_TYPE_SIGNAL` obsolescence warnings remain. `acx_libtiff.m4` links `-ljpeg` directly, so
  jpeg-turbo is a direct dependency; zlib comes from macOS (`uses_from_macos`). The test writes a
  64x64 BITPIX=-32 FITS image in Ruby and converts it with LZW and JPEG compression, checked with
  libtiff's `tiffinfo`.

### Local verification (2026-12-10, sequential, HOMEBREW_MAKE_JOBS=8)
All six: `brew install --build-from-source`, `brew test`, `brew audit --strict --online`,
`brew linkage --test` -> exit 0. `brew style smeingast/astro` -> no offenses.
`--HEAD` (install, test, linkage) -> exit 0 for all six; HEAD equalled the pin in every case
(HEAD-2f7e8b6, -90296de, -25a586d, -8347530, -534967b, -6f74922). Afterwards the stable snapshot keg
was reinstalled and linked for every formula, all from `smeingast/astro`.
`brew linkage` highlights: stiff -> libtiff, jpeg-turbo, `/usr/lib/libz.1.dylib`;
skymaker -> cfitsio, fftw3f + fftw3f_threads, libomp; sextractor -> cfitsio, fftw3f(+threads), openblas.
Bump script: 23 offline unit tests pass (Python 3.14 and the system 3.9). `--check` against live
GitHub -> "All master snapshots are current", exit 0. A synthetic bump (swarp pinned to the parent
commit 84a68417 with a fake checksum, in a scratch copy) restored exactly the real pin, and a second
run changed nothing. Workflows: valid YAML, `actionlint` 1.7.12 clean; they cannot run locally.
Linux, Intel and the macOS 26 CI runner are not verified yet.

---

## Earlier history (Homebrew 6.0.18, macOS 26 Tahoe; release-tag formulae, up to 2026-09)

Everything below is kept as the record of the first round. Where a 2026-12 finding contradicts it,
the 2026-12 section above wins; the main corrections are marked inline.

## 0. Verified findings (all empirically tested on macOS arm64, Homebrew 6.0.18, autoconf 2.73)

### sextractor (homebrew-core)
- **Version-current**: formula pins 2.28.2; latest upstream tag is 2.28.2 (2025-01-19). No newer release.
- **But broken from source**: `brew install --build-from-source sextractor` FAILS (exit 1).
  Root cause: autoconf 2.73 `AC_PROG_CC` selects `-std=gnu23`; the bundled `src/wcs/*.c`
  (cel.c, lin.c, proj.c, wcs.c) uses K&R function definitions, removed in C23.
  Users never notice because a prebuilt bottle exists for every current platform.
- Same root cause affects all three new targets.
  *[2026-12: true for the release tags; on master, sextractor and scamp no longer need it.]*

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
*[2026-12: no longer needed for every package, see above.]*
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
   *[2026-12: reversed by user decision; the tap now ships its own `sextractor` despite the shared
   rack. See the 2026-12 section.]*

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
  (cairo/pango/glib/X11). The README states the cost.
- **openblas header migration**: homebrew-core currently ships headers in `include/`, not
  `include/openblas`. Keep the fallback shim so a future migration does not break the build.
- **No bottles**: every install compiles from source (~15 s each). Acceptable for a personal tap.
- **swarp/psfex/scamp upstream is low-activity**; pinned tags may go stale. `--HEAD` mitigates.
- The `-std=gnu17` pin is a workaround, not a fix, and it is **unconditional — including for
  `--HEAD` builds**. If upstream ever adopts C23 features the pin becomes the failure rather than
  the cure. Track upstream; drop or condition the pin once `src/wcs` is modernised.
  *[2026-12: now applies only to swarp, psfex and skymaker; scamp and sextractor dropped the pin.]*
- **Verification is single-platform**: everything below was tested only on macOS 26 Tahoe arm64 with one
  toolchain. Linux and Intel macOS are untested. The formulae carry no platform restriction, so
  that support is implied but unproven. CI would be needed to make the claim honest.

## 7. Review round (2026-12-10)

Codex and Gemini reviewed commit a0a98c1 independently. Neither found a blocker. The first CI run on
the `macos-26` runner passed for all six formulae in about 8 minutes, which also settles the
single-platform risk above for macOS 26 arm64.

Formula changes: an initialized CFITSIO status in sextractor, swarp and skymaker (before, reading
`.fz` input failed at random with status 117, 118, 120 or 122), and an `XSL_URL` default on the opt
path instead of the versioned keg. The tests are stricter: weighted extraction and an `.fz` run that
must match the uncompressed catalog in sextractor, PSF quality keywords in psfex, astrometric RMS in
scamp, a pixel check in skymaker, an `.fz` co-add in swarp, and decoded LZW, JPEG and DEFLATE output
in stiff. Tile-compressed 8-bit images still fail in sextractor (see MAINTAINING.md).

Script changes: the bump script now reports a malformed formula instead of skipping it, fails when
it finds no formulae, removes a `revision` line on a bump, and parses a two-argument `AC_INIT`
(33 unit tests). The bump workflow pushes only when the branch content differs and edits the pull
request only after a push. CI rejects unknown formula names on manual dispatch and no longer cancels
runs on `main`. `bottle-blocks.py` is gone; `build-bottles.sh` lets `brew bottle --merge` write the
blocks and stops if an uninstall fails.

One review claim did not hold: GitHub's documentation says pull requests opened with `GITHUB_TOKEN`
do get CI runs, which wait for approval, so the documented `BUMP_TOKEN` option stays as it is.

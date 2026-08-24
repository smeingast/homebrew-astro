# homebrew-core: sextractor C23 build fix

## Problem

`brew install --build-from-source sextractor` fails on current Homebrew.

SExtractor vendors an old WCS library (`src/wcs/{cel,lin,proj,wcs}.c`) that uses
K&R function definitions. C23 removed them, and autoconf >= 2.72 makes
`AC_PROG_CC` select `-std=gnu23` by default, so the build dies with:

```
proj.c:342:9: error: redefinition of 'phi' with a different type: 'double *' vs 'const double'
make[2]: *** [wcs.o] Error 1
```

This is invisible to almost everyone because a bottle exists for every
supported platform, so the source path is rarely exercised. It still breaks
`--build-from-source`, unsupported platforms, and any future bottle rebuild on
a machine with a newer autoconf.

Verified on macOS 26 Tahoe (arm64), Homebrew 6.0.18, autoconf 2.73.

## Fix

`sextractor-c23-fix.patch` — pin the language standard back to C17:

```ruby
ENV.append "CFLAGS", "-std=gnu17"
```

## Verification

Applied to the current formula and installed from a scratch tap:

- before: `brew install --build-from-source sextractor` -> exit 1
- after:  `brew install --build-from-source sextractor` -> exit 0
- `brew test sextractor` -> exit 0

The same fix is applied to swarp/psfex/scamp in this tap, which vendor the
same WCS code.

## Files

- `sextractor.rb.orig` — formula as fetched from homebrew-core main
- `sextractor.rb.patched` — patched formula (suffixed so it is not linted as a tap formula)
- `sextractor-c23-fix.patch` — the diff

## Not yet submitted

Nothing has been pushed or opened upstream. To submit:

```sh
brew tap --force homebrew/core
cd "$(brew --repository homebrew/core)"
git checkout -b sextractor-c23-fix
git apply /path/to/sextractor-c23-fix.patch   # paths are relative to Formula/s/
brew audit --strict --online sextractor
git commit -am "sextractor: fix build from source with autoconf >= 2.72"
gh pr create
```

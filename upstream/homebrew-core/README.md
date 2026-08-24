# homebrew-core: sextractor C23 build fix

## Problem

`brew install --build-from-source sextractor` fails on current Homebrew.

SExtractor vendors an old WCS library (`src/wcs/{cel,lin,proj,wcs}.c`) that uses
K&R function definitions. C23 removed them, and autoconf 2.73 makes `AC_PROG_CC`
probe for a C23 mode first, selecting `-std=gnu23` on every compiler that accepts
it, so the build dies with:

```
proj.c:342:9: error: redefinition of 'phi' with a different type: 'double *' vs 'const double'
make[2]: *** [wcs.o] Error 1
```

The trigger is autoconf 2.73, not 2.72. C23 probing lives in 2.73's `c.m4`
(`_AC_C_C23_OPTIONS` -> `-std=gnu23`); 2.72 stops at C11. homebrew-core bumped
autoconf to 2.73 on 2026-03-21, while the current sextractor bottles were built
on 2025-09-15 against 2.72, which is why the breakage went unnoticed. A bottle
exists for every supported platform, so the source path is rarely exercised. It
still breaks `--build-from-source`, unsupported platforms, and any future bottle
rebuild.

Verified on macOS 26.6.2 (arm64), Homebrew 6.0.18, Apple clang 21.0.0,
autoconf 2.73. A bare K&R definition errors under `-std=gnu23` and only warns
under `-std=gnu17`, confirming the compiler half of the mechanism directly.

## Fix

`sextractor-c23-fix.patch` adds one line to `def install`:

```ruby
ENV.append "CFLAGS", "-std=gnu17"
```

`CFLAGS` lands after the `-std=gnu23` that configure puts into `CC`, so the later
flag wins, and confining the pin to `CFLAGS` leaves C++ untouched. The pin is
deliberately unconditional. Nine core formulae already deploy the same remedy
(`abook`, `gnu-which`, `x11vnc`, and six others) behind a
`DevelopmentTools.clang_build_version >= 1700` guard, but that guard is wrong
here: the trigger is the autoconf version used for the build rather than the
compiler default, and GCC on Linux fails in the same way.

The patch carries no explanatory comment. The rationale belongs in the pull
request description instead. A reviewer may still ask about the bare `-std=`
flag.

## Verification

Applied to the current formula and installed from a scratch tap:

- before: `brew install --build-from-source sextractor` -> exit 1
- after:  `brew install --build-from-source sextractor` -> exit 0
- `brew test sextractor` -> exit 0

The same fix is applied to swarp/psfex/scamp in this tap, which vendor the
same WCS code.

## Files

- `sextractor.rb.orig` - formula as fetched from homebrew-core main, confirmed
  byte-identical to upstream `main` on 2026-08-24
- `sextractor.rb.patched` - patched formula (suffixed so it is not linted as a tap formula)
- `sextractor-c23-fix.patch` - the diff
- `commit-msg.txt` - drafted commit subject and body
- `pr-body.md` - drafted pull request description

## Status as of 2026-08-24

Nothing has been pushed or opened upstream. No fork of Homebrew/homebrew-core
exists yet. A search of upstream pull requests and issues found no prior or
open report of this breakage.

Commit message and pull request body are drafted and ready in this directory.

Two decisions are open before submission.

1. AI disclosure. The homebrew-core pull request template requires either a
   declaration that no AI was used or a disclosure of the tool, and it forbids
   attributing commits to AI. The recommendation is to omit the `Claude-Session`
   trailer from the upstream commit and to add a disclosure paragraph to the pull
   request body naming the model, stating that the change was reviewed and the
   results reproduced, and that review comments will be answered without AI.
   Note that non-maintainers may keep only one AI-assisted pull request open at
   a time. The disclosure requires first person singular, which departs from the
   usual style but cannot be avoided in a personal commitment.
2. Local verification. Ticking the template checkboxes honestly requires
   `brew tap --force homebrew/core` (a 1.2 GB clone, reversible with
   `brew untap`), followed by
   `HOMEBREW_NO_INSTALL_FROM_API=1 brew install --build-from-source sextractor`,
   `brew test sextractor`, and `brew audit --strict sextractor`.

Also open: `Formula/{swarp,psfex,scamp}/*.rb` in this tap still carry the
four-line rationale comment above their `-std=gnu17` line. Whether to strip
those as well is undecided, since the tap has no pull request description to
hold the reasoning.

## To submit

```sh
gh repo fork Homebrew/homebrew-core --clone=false
git clone --depth=1 https://github.com/smeingast/homebrew-core
cd homebrew-core
git checkout -b sextractor-c23-fix
git apply /path/to/sextractor-c23-fix.patch   # paths are relative to Formula/s/
brew audit --strict --online sextractor
git commit -aF /path/to/commit-msg.txt
gh pr create --repo Homebrew/homebrew-core --body-file /path/to/pr-body.md
```

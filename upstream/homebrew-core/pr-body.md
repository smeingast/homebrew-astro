Building `sextractor` from source currently fails. The vendored WCS library in `src/wcs` (`cel.c`, `lin.c`, `proj.c`, `wcs.c`) uses K&R function definitions, which were removed in C23. Since autoconf 2.73 landed in homebrew-core on 2026-03-21, `AC_PROG_CC` probes for a C23 mode first and selects `-std=gnu23` on every compiler that accepts it, so the vendored sources no longer compile:

```
proj.c:342:9: error: redefinition of 'phi' with a different type: 'double *' vs 'const double'
make[2]: *** [wcs.o] Error 1
```

The breakage is invisible in normal use, since a bottle exists for every supported platform and the current bottles were built in September 2025 against autoconf 2.72, which stops at C11. It affects `--build-from-source`, platforms without a bottle, and any future bottle rebuild.

Appending `-std=gnu17` to `CFLAGS` remedies this. The flag lands after the `-std=gnu23` that configure adds to `CC`, so the later option wins, and confining the pin to `CFLAGS` leaves C++ untouched. The pin is unconditional because the trigger is the autoconf version used for the build rather than the compiler default, and GCC on Linux fails in the same way. The same remedy is already deployed in nine formulae, among them `abook`, `gnu-which`, and `x11vnc`.

Verified on macOS 26.6.2 (arm64), Homebrew 6.0.18, Apple clang 21.0.0, autoconf 2.73: `brew install --build-from-source sextractor` exits 1 before the change and 0 after it, and `brew test sextractor` passes. Other platforms and toolchains are untested.

The pin is a workaround rather than a fix. Should upstream modernise `src/wcs`, it can be dropped.

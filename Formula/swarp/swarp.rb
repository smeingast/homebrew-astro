class Swarp < Formula
  desc "Resample and co-add FITS images with WCS support"
  homepage "https://www.astromatic.net/software/swarp/"
  url "https://github.com/astromatic/swarp/archive/2f7e8b62a2ff78fa1dbd5d964cca7467f6e1966e.tar.gz"
  version "2.42.0.20260902"
  sha256 "72118d9b08556335ce10b5b8b7d43b20b3ac6205bb2d98fd1276968b7f8cca66"
  license "GPL-3.0-or-later"
  head "https://github.com/astromatic/swarp.git", branch: "master"

  livecheck do
    skip "Pinned master snapshot; updated by scripts/bump-snapshots.py"
  end

  depends_on "autoconf" => :build
  depends_on "automake" => :build
  depends_on "libtool" => :build
  depends_on "cfitsio"

  deny_network_access!

  def install
    # The bundled WCS library still uses K&R function definitions on master
    # (src/wcs/lin.c:201), which were removed in C23. autoconf >= 2.72 selects
    # -std=gnu23 by default, so pin the language back to C17.
    ENV.append "CFLAGS", "-std=gnu17"

    system "./autogen.sh"
    system "./configure", "--disable-silent-rules",
                          "--with-cfitsio-libdir=#{formula_opt_lib("cfitsio")}",
                          "--with-cfitsio-incdir=#{formula_opt_include("cfitsio")}",
                          *std_configure_args
    system "make", "install"

    # Upstream installs a man-page *fragment* (swarp.x) into share/man/manx,
    # which is not a man page and confuses `man`.
    rm_r(man/"manx") if (man/"manx").exist?

    pkgshare.install "test/test.fits"
  end

  test do
    ENV["OMP_NUM_THREADS"] = "2"

    cp pkgshare/"test.fits", testpath
    system bin/"swarp", "test.fits", "-IMAGEOUT_NAME", "out.fits",
                        "-WEIGHTOUT_NAME", "out.weight.fits",
                        "-NTHREADS", "2",
                        "-VERBOSE_TYPE", "QUIET"
    assert_path_exists testpath/"out.fits"
    assert_path_exists testpath/"out.weight.fits"

    # Confirm the co-add and its weight map are standard-conforming FITS files.
    fitsverify = formula_opt_bin("cfitsio")/"fitsverify"
    system fitsverify, "-q", "-e", testpath/"out.fits"
    system fitsverify, "-q", "-e", testpath/"out.weight.fits"
  end
end

class Swarp < Formula
  desc "Resample and co-add FITS images with WCS support"
  homepage "https://www.astromatic.net/software/swarp/"
  url "https://github.com/astromatic/swarp/archive/refs/tags/2.41.5.tar.gz"
  sha256 "954cebb1e5b1b4f7791b9b38b4e0f07bb2233775a97d6254def5c24b6b5a7f31"
  license "GPL-3.0-or-later"

  head "https://github.com/astromatic/swarp.git", branch: "master"

  depends_on "autoconf" => :build
  depends_on "automake" => :build
  depends_on "libtool" => :build
  depends_on "cfitsio"

  def install
    # The bundled WCS library (src/wcs) uses K&R function definitions, which
    # were removed in C23. autoconf >= 2.72 selects -std=gnu23 by default, so
    # pin the language back to C17. Remove once upstream modernises src/wcs.
    ENV.append "CFLAGS", "-std=gnu17"

    system "./autogen.sh"
    system "./configure", "--disable-silent-rules",
                          "--with-cfitsio-libdir=#{Formula["cfitsio"].lib}",
                          "--with-cfitsio-incdir=#{Formula["cfitsio"].include}",
                          *std_configure_args
    system "make", "install"

    # Upstream installs a man-page *fragment* (swarp.x) into share/man/manx,
    # which is not a man page and confuses `man`.
    rm_r(man/"manx") if (man/"manx").exist?

    pkgshare.install "test/test.fits"
  end

  test do
    cp pkgshare/"test.fits", testpath
    system bin/"swarp", "test.fits", "-IMAGEOUT_NAME", "out.fits",
                        "-WEIGHTOUT_NAME", "out.weight.fits",
                        "-VERBOSE_TYPE", "QUIET"
    assert_path_exists testpath/"out.fits"
    assert_path_exists testpath/"out.weight.fits"

    # Confirm the co-add is a standard-conforming FITS file.
    system Formula["cfitsio"].bin/"fitsverify", "-q", "-e", testpath/"out.fits"
  end
end

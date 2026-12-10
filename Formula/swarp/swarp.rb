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

    # open_cfitsio() passes an uninitialised status to fits_open_file(), so
    # tile-compressed (.fz) input fails at random. No match once fixed upstream.
    inreplace "src/fits/fitscat.c", /^(\s*int status);$/, "\\1 = 0;", audit_result: false

    # configure.ac overwrites --with-xsl_url with a path in the versioned keg.
    # Point the default at the opt path; the flag covers an upstream fix.
    xsl_url = "file://#{opt_pkgshare}/swarp.xsl"
    inreplace "configure.ac", /^with_xsl_url=.*$/, "with_xsl_url=\"#{xsl_url}\"", audit_result: false

    system "./autogen.sh"
    system "./configure", "--disable-silent-rules",
                          "--with-xsl_url=#{xsl_url}",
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
    assert_match "file://#{opt_pkgshare}/swarp.xsl", shell_output("#{bin}/swarp -dd")

    # Pixel values of a single-HDU BITPIX = -32 FITS image.
    read_image = lambda do |file|
      data = File.binread(testpath/file)
      cards = data.scan(/.{80}/m)
      nend = cards.index { |c| c.start_with?("END ") }
      header = cards[0...nend]
      assert_match(/^BITPIX\s*=\s*-32\b/, header.grep(/^BITPIX/).first)
      nx, ny = %w[NAXIS1 NAXIS2].map { |k| header.grep(/^#{k}\s*=/).first[10, 20].to_i }
      pixels = data[((nend / 36) + 1) * 2880, 4 * nx * ny].unpack("g*")
      assert_equal nx * ny, pixels.size
      pixels
    end

    cp pkgshare/"test.fits", testpath
    system bin/"swarp", "test.fits", "-IMAGEOUT_NAME", "out.fits",
                        "-WEIGHTOUT_NAME", "out.weight.fits",
                        "-NTHREADS", "2",
                        "-VERBOSE_TYPE", "QUIET"

    # Confirm the co-add and its weight map are standard-conforming FITS files.
    fitsverify = formula_opt_bin("cfitsio")/"fitsverify"
    system fitsverify, "-q", "-e", testpath/"out.fits"
    system fitsverify, "-q", "-e", testpath/"out.weight.fits"
    assert(read_image.call("out.weight.fits").all? { |w| w.finite? && w.positive? })

    # Losslessly fpacked input is read through CFITSIO and must give the same
    # co-add.
    system formula_opt_bin("cfitsio")/"fpack", "-g", "-q", "0", "test.fits"
    system bin/"swarp", "test.fits.fz", "-IMAGEOUT_NAME", "fz.fits",
                        "-WEIGHTOUT_NAME", "fz.weight.fits",
                        "-NTHREADS", "2",
                        "-VERBOSE_TYPE", "QUIET"
    assert_equal read_image.call("out.fits"), read_image.call("fz.fits")
  end
end

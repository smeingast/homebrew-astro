class Sextractor < Formula
  desc "Extract catalogs of sources from astronomical images"
  homepage "https://www.astromatic.net/software/sextractor/"
  url "https://github.com/astromatic/sextractor/archive/90296de1a23607f2501864d4d6c1f757755f0ee7.tar.gz"
  version "2.29.0.20260916"
  sha256 "712834e9cbc50574a035a827cd5c89a441025523d1128a56d399e15891bd1b27"
  license "GPL-3.0-or-later"
  head "https://github.com/astromatic/sextractor.git", branch: "master"

  livecheck do
    skip "Pinned master snapshot; updated by scripts/bump-snapshots.py"
  end

  depends_on "autoconf" => :build
  depends_on "automake" => :build
  depends_on "libtool" => :build
  depends_on "cfitsio"
  depends_on "fftw"
  depends_on "openblas"

  deny_network_access!

  def install
    # Allow for OpenBLAS migrating its headers into an openblas/ subdirectory.
    openblas_incdir = formula_opt_include("openblas")/"openblas"
    openblas_incdir = formula_opt_include("openblas") unless openblas_incdir.exist?

    # open_cfitsio() passes an uninitialised status to fits_open_file(), so
    # tile-compressed (.fz) input fails at random. No match once fixed upstream.
    inreplace "src/fits/fitscat.c", /^(\s*int status);$/, "\\1 = 0;", audit_result: false

    # configure.ac overwrites --with-xsl_url with a path in the versioned keg.
    # Point the default at the opt path; the flag covers an upstream fix.
    xsl_url = "file://#{opt_pkgshare}/sextractor.xsl"
    inreplace "configure.ac", /^with_xsl_url=.*$/, "with_xsl_url=\"#{xsl_url}\"", audit_result: false

    system "./autogen.sh"
    system "./configure", "--disable-silent-rules",
                          "--with-xsl_url=#{xsl_url}",
                          "--enable-openblas",
                          "--with-openblas-libdir=#{formula_opt_lib("openblas")}",
                          "--with-openblas-incdir=#{openblas_incdir}",
                          "--with-fftw-libdir=#{formula_opt_lib("fftw")}",
                          "--with-fftw-incdir=#{formula_opt_include("fftw")}",
                          "--with-cfitsio-libdir=#{formula_opt_lib("cfitsio")}",
                          "--with-cfitsio-incdir=#{formula_opt_include("cfitsio")}",
                          *std_configure_args
    system "make", "install"

    # Upstream installs a man-page *fragment* (sex.x) into share/man/manx,
    # which is not a man page and confuses `man`.
    rm_r(man/"manx") if (man/"manx").exist?

    # Install only the fixtures; the generated tests/Makefile* would embed
    # Homebrew shim paths. config/* is already in pkgshare (dist_pkgdata_DATA).
    fixtures = %w[galaxies.fits galaxies.weight.fits default.sex default.param
                  default.psf gauss_4.0_7x7.conv]
    (pkgshare/"tests").install fixtures.map { |f| "tests/#{f}" }
  end

  test do
    ENV["OMP_NUM_THREADS"] = "2"
    ENV["OPENBLAS_NUM_THREADS"] = "2"

    assert_match "file://#{opt_pkgshare}/sextractor.xsl", shell_output("#{bin}/sex -dd")

    # default.sex, default.param and default.psf are picked up from the cwd.
    # default.param requests XMODEL_IMAGE, MAG_MODEL and SPREAD_MODEL, so the
    # model-fitting path (FFTW + OpenBLAS) runs. default.sex sets
    # WEIGHT_TYPE NONE, which would ignore the weight map.
    cp_r Dir[pkgshare/"tests/*"], testpath
    common = ["-WEIGHT_TYPE", "MAP_WEIGHT",
              "-WEIGHT_IMAGE", "galaxies.weight.fits",
              "-STARNNW_NAME", "#{pkgshare}/default.nnw",
              "-NTHREADS", "2",
              "-VERBOSE_TYPE", "QUIET"]
    ascii = ["-CATALOG_TYPE", "ASCII_HEAD", "-WRITE_XML", "N"]

    # Rows of an ASCII_HEAD catalogue, restricted to the named columns.
    read_cat = lambda do |file, names|
      lines = (testpath/file).read.lines
      cols = names.map { |n| lines.grep(/^#\s+\d+\s+#{n}\s/).first.split[1].to_i - 1 }
      lines.reject { |l| l.start_with?("#") || l.strip.empty? }
           .map { |l| l.split.values_at(*cols).map { |v| Float(v) } }
    end

    system bin/"sex", "galaxies.fits", *common, *ascii, "-CATALOG_NAME", "galaxies.txt"
    rows = read_cat.call("galaxies.txt", %w[X_IMAGE Y_IMAGE XMODEL_IMAGE YMODEL_IMAGE])
    refute_empty rows
    # Model positions must lie on the 1024x1024 image (a few objects at the
    # edge fall just outside) and close to the isophotal positions.
    assert(rows.flat_map { |r| r[2, 2] }.all? { |v| v.positive? && v < 1040 })
    offsets = rows.map { |x, y, xm, ym| Math.hypot(xm - x, ym - y) }.sort
    assert_operator offsets[offsets.size / 2], :<, 1.0

    # fpack-compressed input is read through CFITSIO. Rice compression of the
    # 16-bit image is lossless, so the detections must not change. The weight
    # map stays uncompressed: 8-bit tile-compressed images (ZBITPIX = 8) are
    # misread as binary tables upstream.
    system formula_opt_bin("cfitsio")/"fpack", "galaxies.fits"
    (testpath/"xy.param").write "X_IMAGE\nY_IMAGE\n"
    system bin/"sex", "galaxies.fits.fz", *common, *ascii,
           "-PARAMETERS_NAME", "xy.param",
           "-CATALOG_NAME", "fz.txt"
    assert_equal rows.map { |r| r[0, 2] }.sort, read_cat.call("fz.txt", %w[X_IMAGE Y_IMAGE]).sort

    # Default FITS_LDAC output plus the XML report, read back with ldactoasc.
    system bin/"sex", "galaxies.fits", *common, "-CATALOG_NAME", "galaxies.cat"
    assert_path_exists testpath/"sex.xml"
    ldac = shell_output("#{bin}/ldactoasc galaxies.cat").lines
    refute_empty ldac.reject { |l| l.start_with?("#") || l.strip.empty? }
  end
end

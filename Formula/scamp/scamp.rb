class Scamp < Formula
  desc "Compute astrometric and photometric solutions for astronomical images"
  homepage "https://www.astromatic.net/software/scamp/"
  url "https://github.com/astromatic/scamp/archive/83475300f2ce5a1647c78d2899c92b10f8a61c4d.tar.gz"
  version "2.15.1.20261130"
  sha256 "a1718853f7381e885c228b784ff11b0828f65348d3e1967c2659a5aaee7e5959"
  license "GPL-3.0-or-later"
  head "https://github.com/astromatic/scamp.git", branch: "master"

  livecheck do
    skip "Pinned master snapshot; updated by scripts/bump-snapshots.py"
  end

  depends_on "autoconf" => :build
  depends_on "automake" => :build
  depends_on "libtool" => :build
  depends_on "fftw"
  # PNG/JPEG check-plots are anti-aliased by shelling out to ImageMagick
  # (`magick`, falling back to `convert`; src/prefs.c get_magick()).
  # CHECKPLOT_ANTIALIAS defaults to Y, so this is a default-path runtime
  # dependency, not an optional extra.
  depends_on "imagemagick"
  depends_on "openblas"
  depends_on "plplot"

  uses_from_macos "curl"

  deny_network_access!

  def install
    # Allow for OpenBLAS migrating its headers into an openblas/ subdirectory.
    openblas_incdir = formula_opt_include("openblas")/"openblas"
    openblas_incdir = formula_opt_include("openblas") unless openblas_incdir.exist?

    # configure.ac overwrites --with-xsl_url with a path in the versioned keg.
    # Point the default at the opt path; the flag covers an upstream fix.
    xsl_url = "file://#{opt_pkgshare}/scamp.xsl"
    inreplace "configure.ac", /^with_xsl_url=.*$/, "with_xsl_url=\"#{xsl_url}\"", audit_result: false

    system "./autogen.sh"
    system "./configure", "--disable-silent-rules",
                          "--with-xsl_url=#{xsl_url}",
                          "--enable-openblas",
                          "--with-openblas-libdir=#{formula_opt_lib("openblas")}",
                          "--with-openblas-incdir=#{openblas_incdir}",
                          "--with-fftw-libdir=#{formula_opt_lib("fftw")}",
                          "--with-fftw-incdir=#{formula_opt_include("fftw")}",
                          "--enable-plplot",
                          "--with-plplot-libdir=#{formula_opt_lib("plplot")}",
                          "--with-plplot-incdir=#{formula_opt_include("plplot")}/plplot",
                          *std_configure_args
    system "make", "install"

    # Upstream installs a man-page *fragment* (scamp.x) into share/man/manx,
    # which is not a man page and confuses `man`.
    rm_r(man/"manx") if (man/"manx").exist?

    # Install only the fixtures the formula test needs. The full tests/extra
    # directory is ~78MB; this subset is ~10MB.
    (pkgshare/"tests/extra").install "tests/extra/744331p.cat",
                                     "tests/extra/GAIA-DR1_1334+3754_r46.cat",
                                     "tests/extra/megacam.ahead"
    (pkgshare/"tests").install "tests/test_integration01.conf"
  end

  test do
    ENV["OMP_NUM_THREADS"] = "2"
    ENV["OPENBLAS_NUM_THREADS"] = "2"

    assert_match "file://#{opt_pkgshare}/scamp.xsl", shell_output("#{bin}/scamp -dd")

    cp_r pkgshare/"tests/extra", testpath
    cp pkgshare/"tests/test_integration01.conf", testpath

    # The bundled fixtures make this a fully offline run: the configuration
    # sets ASTREF_CATALOG FILE and points at the local GAIA reference cat.
    # CHECKPLOT_DEV PNG additionally exercises the PLPlot linkage.
    # The fixture config hardcodes XSL_URL to /usr/share/scamp/scamp.xsl, which
    # does not exist under Homebrew; point it at the installed stylesheet so the
    # emitted XML is actually viewable. CHECKPLOT_ANTIALIAS is left at its
    # default (Y), so the plot also exercises the ImageMagick hand-off.
    system bin/"scamp", "extra/744331p.cat",
           "-c", "test_integration01.conf",
           "-XSL_URL", "file://#{opt_pkgshare}/scamp.xsl",
           "-CHECKPLOT_DEV", "PNG",
           "-CHECKPLOT_TYPE", "FGROUPS",
           "-CHECKPLOT_NAME", "fgroups",
           "-NTHREADS", "2",
           "-VERBOSE_TYPE", "QUIET"

    assert_path_exists testpath/"extra/744331p.head"
    # Every extension must be matched to the reference catalogue, with an
    # astrometric RMS above zero and below 1 arcsec.
    rms = (testpath/"extra/744331p.head").read.scan(/^ASTRRMS[12]\s*=\s*(\S+)/).flatten.map { |v| Float(v) }
    refute_empty rms
    assert(rms.all? { |v| v.positive? && v < 1.0 / 3600 })
    assert_path_exists testpath/"test_integration01.xml"
    assert_path_exists testpath/"fgroups_1.png"
    # SCAMP ignores the exit status of the ImageMagick hand-off, which rewrites
    # the PLPlot PNG in place. PLPlot alone leaves a 720x540 image; only the
    # `-geometry 800x600` (CPLOT_DEFRESX/Y) resize produces 800x600.
    png = File.binread(testpath/"fgroups_1.png", 24)
    assert_equal "\x89PNG\r\n\x1A\n".b, png[0, 8]
    assert_equal [800, 600], png[16, 8].unpack("NN")
  end
end

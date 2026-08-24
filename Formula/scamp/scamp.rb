class Scamp < Formula
  desc "Compute astrometric and photometric solutions for astronomical images"
  homepage "https://www.astromatic.net/software/scamp/"
  url "https://github.com/astromatic/scamp/archive/refs/tags/v2.15.0.tar.gz"
  sha256 "eac0b0f11d35c5f49109e1cad8911ffb45407a469ec3d25e6cbde457c194baca"
  license "GPL-3.0-or-later"

  head "https://github.com/astromatic/scamp.git", branch: "master"

  depends_on "autoconf" => :build
  depends_on "automake" => :build
  depends_on "libtool" => :build
  depends_on "fftw"
  depends_on "openblas"
  depends_on "plplot"

  uses_from_macos "curl"

  def install
    # The bundled WCS library (src/wcs) uses K&R function definitions, which
    # were removed in C23. autoconf >= 2.72 selects -std=gnu23 by default, so
    # pin the language back to C17. Remove once upstream modernises src/wcs.
    ENV.append "CFLAGS", "-std=gnu17"

    openblas = Formula["openblas"]
    # Allow for OpenBLAS migrating its headers into an openblas/ subdirectory.
    openblas_incdir = openblas.include/"openblas"
    openblas_incdir = openblas.include unless openblas_incdir.exist?

    plplot = Formula["plplot"]

    system "./autogen.sh"
    system "./configure", "--disable-silent-rules",
                          "--enable-openblas",
                          "--with-openblas-libdir=#{openblas.lib}",
                          "--with-openblas-incdir=#{openblas_incdir}",
                          "--with-fftw-libdir=#{Formula["fftw"].lib}",
                          "--with-fftw-incdir=#{Formula["fftw"].include}",
                          "--enable-plplot",
                          "--with-plplot-libdir=#{plplot.lib}",
                          "--with-plplot-incdir=#{plplot.include}/plplot",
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

  def caveats
    <<~EOS
      PNG and JPEG check-plots are anti-aliased by shelling out to ImageMagick's
      `convert`, which is not a dependency of this formula. Without it the plot
      is still written, but oversized and not anti-aliased. Either install it:
        brew install imagemagick
      or turn anti-aliasing off:
        -CHECKPLOT_ANTIALIAS N
    EOS
  end

  test do
    cp_r pkgshare/"tests/extra", testpath
    cp pkgshare/"tests/test_integration01.conf", testpath

    # The bundled fixtures make this a fully offline run: the configuration
    # sets ASTREF_CATALOG FILE and points at the local GAIA reference cat.
    # CHECKPLOT_DEV PNG additionally exercises the PLPlot linkage.
    # The fixture config hardcodes XSL_URL to /usr/share/scamp/scamp.xsl, which
    # does not exist under Homebrew; point it at the installed stylesheet so the
    # emitted XML is actually viewable. CHECKPLOT_ANTIALIAS defaults to Y, which
    # shells out to ImageMagick `convert`; turn it off so the test does not need
    # an undeclared tool.
    system bin/"scamp", "extra/744331p.cat",
           "-c", "test_integration01.conf",
           "-XSL_URL", "file://#{pkgshare}/scamp.xsl",
           "-CHECKPLOT_DEV", "PNG",
           "-CHECKPLOT_TYPE", "FGROUPS",
           "-CHECKPLOT_NAME", "fgroups",
           "-CHECKPLOT_ANTIALIAS", "N",
           "-VERBOSE_TYPE", "QUIET"

    assert_path_exists testpath/"extra/744331p.head"
    assert_path_exists testpath/"test_integration01.xml"
    assert_path_exists testpath/"fgroups_1.png"
  end
end

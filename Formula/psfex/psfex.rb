class Psfex < Formula
  desc "Model the point spread function of astronomical images"
  homepage "https://www.astromatic.net/software/psfex/"
  url "https://github.com/astromatic/psfex/archive/refs/tags/3.24.2.tar.gz"
  sha256 "e2c94bf60d90e0db52ad4b8baa5d5fceb483eff6a87b35c6fc5a881fccc04af9"
  license "GPL-3.0-or-later"

  head "https://github.com/astromatic/psfex.git", branch: "master"

  depends_on "autoconf" => :build
  depends_on "automake" => :build
  depends_on "libtool" => :build
  # PSFEx consumes FITS_LDAC catalogues produced by SExtractor.
  depends_on "sextractor" => :test
  depends_on "fftw"
  depends_on "openblas"
  depends_on "plplot"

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

    # Upstream installs a man-page *fragment* (psfex.x) into share/man/manx,
    # which is not a man page and confuses `man`.
    rm_r(man/"manx") if (man/"manx").exist?
    # config/* is already installed into pkgshare by `make install`
    # (dist_pkgdata_DATA), so it must not be installed a second time here.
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
    cp Dir[Formula["sextractor"].pkgshare/"tests/galaxies*.fits"], testpath
    cp pkgshare/"prepsfex.sex", testpath
    cp pkgshare/"default.conv", testpath

    # The shipped prepsfex.param predates PSFEx 3.24, which requires SNR_WIN.
    (testpath/"psfex.param").write <<~PARAM
      VIGNET(35,35)
      X_IMAGE
      Y_IMAGE
      FLUX_RADIUS
      FLUX_APER(1)
      FLUXERR_APER(1)
      SNR_WIN
      ELONGATION
      FLAGS
    PARAM

    system Formula["sextractor"].bin/"sex", "galaxies.fits",
           "-c", "prepsfex.sex",
           "-PARAMETERS_NAME", "psfex.param",
           "-CATALOG_NAME", "prepsfex.cat",
           "-VERBOSE_TYPE", "QUIET"
    assert_path_exists testpath/"prepsfex.cat"

    # This single run covers every linked dependency:
    #   - OpenBLAS via the PSF fit itself           -> prepsfex.psf
    #   - FFTW via the homogenisation kernel        -> prepsfex.homo.fits
    #     (HOMOBASIS_TYPE defaults to NONE, which never enters the FFT path)
    #   - PLPlot via the PNG check-plot             -> fwhm_prepsfex.png
    # CHECKPLOT_ANTIALIAS defaults to Y, which shells out to ImageMagick
    # `convert`; turn it off so the test does not need an undeclared tool.
    system bin/"psfex", "prepsfex.cat",
           "-CHECKIMAGE_TYPE", "NONE",
           "-CHECKPLOT_DEV", "PNG",
           "-CHECKPLOT_TYPE", "FWHM",
           "-CHECKPLOT_NAME", "fwhm",
           "-CHECKPLOT_ANTIALIAS", "N",
           "-HOMOBASIS_TYPE", "GAUSS-LAGUERRE",
           "-VERBOSE_TYPE", "QUIET"
    assert_path_exists testpath/"prepsfex.psf"
    assert_path_exists testpath/"prepsfex.homo.fits"
    # PSFEx names checkplots "<CHECKPLOT_NAME>_<catalogue>.png".
    assert_path_exists testpath/"fwhm_prepsfex.png"
  end
end

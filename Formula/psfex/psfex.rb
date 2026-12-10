class Psfex < Formula
  desc "Model the point spread function of astronomical images"
  homepage "https://www.astromatic.net/software/psfex/"
  url "https://github.com/astromatic/psfex/archive/25a586d16ba02d7ac06956e64d4e60ab85ed276c.tar.gz"
  version "3.24.2.20250327"
  sha256 "df599a6301b25c438bdadacf84823acc834968042a9e4ca23c3e4ce1b304417d"
  license "GPL-3.0-or-later"
  head "https://github.com/astromatic/psfex.git", branch: "master"

  livecheck do
    skip "Pinned master snapshot; updated by scripts/bump-snapshots.py"
  end

  depends_on "autoconf" => :build
  depends_on "automake" => :build
  depends_on "libtool" => :build
  # PSFEx consumes FITS_LDAC catalogues produced by SExtractor. Fully
  # qualified: a bare "sextractor" resolves to homebrew/core first.
  depends_on "smeingast/astro/sextractor" => :test
  depends_on "fftw"
  # PNG/JPEG check-plots are anti-aliased by shelling out to ImageMagick's
  # `convert`; CHECKPLOT_ANTIALIAS defaults to Y, so this is a default-path
  # runtime dependency, not an optional extra.
  depends_on "imagemagick"
  depends_on "openblas"
  depends_on "plplot"

  deny_network_access!

  def install
    # The bundled WCS library still uses K&R function definitions on master
    # (src/wcs/lin.c:201), which were removed in C23. autoconf >= 2.72 selects
    # -std=gnu23 by default, so pin the language back to C17.
    ENV.append "CFLAGS", "-std=gnu17"

    # Allow for OpenBLAS migrating its headers into an openblas/ subdirectory.
    openblas_incdir = formula_opt_include("openblas")/"openblas"
    openblas_incdir = formula_opt_include("openblas") unless openblas_incdir.exist?

    # configure.ac overwrites --with-xsl_url with a path in the versioned keg.
    # Point the default at the opt path; the flag covers an upstream fix.
    xsl_url = "file://#{opt_pkgshare}/psfex.xsl"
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

    # Upstream installs a man-page *fragment* (psfex.x) into share/man/manx,
    # which is not a man page and confuses `man`.
    rm_r(man/"manx") if (man/"manx").exist?
    # config/* is already installed into pkgshare by `make install`
    # (dist_pkgdata_DATA), so it must not be installed a second time here.
  end

  test do
    ENV["OMP_NUM_THREADS"] = "2"
    ENV["OPENBLAS_NUM_THREADS"] = "2"

    assert_match "file://#{opt_pkgshare}/psfex.xsl", shell_output("#{bin}/psfex -dd")

    # Only this tap's sextractor installs the test image.
    sx = formula_opt_prefix("smeingast/astro/sextractor")
    galaxies = sx/"share/sextractor/tests/galaxies.fits"
    assert_path_exists galaxies, "install smeingast/astro/sextractor (not homebrew/core's)"
    cp galaxies, testpath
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

    system sx/"bin/sex", "galaxies.fits",
           "-c", "prepsfex.sex",
           "-PARAMETERS_NAME", "psfex.param",
           "-CATALOG_NAME", "prepsfex.cat",
           "-NTHREADS", "2",
           "-VERBOSE_TYPE", "QUIET"
    assert_path_exists testpath/"prepsfex.cat"

    # This single run covers every linked dependency:
    #   - OpenBLAS via the PSF fit itself           -> prepsfex.psf
    #   - FFTW via the homogenisation kernel        -> prepsfex.homo.fits
    #     (HOMOBASIS_TYPE defaults to NONE, which never enters the FFT path)
    #   - PLPlot via the PNG check-plot             -> fwhm_prepsfex.png
    # CHECKPLOT_ANTIALIAS is left at its default (Y), so the check-plot also
    # exercises the ImageMagick `convert` hand-off.
    system bin/"psfex", "prepsfex.cat",
           "-CHECKIMAGE_TYPE", "NONE",
           "-CHECKPLOT_DEV", "PNG",
           "-CHECKPLOT_TYPE", "FWHM",
           "-CHECKPLOT_NAME", "fwhm",
           "-HOMOBASIS_TYPE", "GAUSS-LAGUERRE",
           "-NTHREADS", "2",
           "-VERBOSE_TYPE", "QUIET"
    # The PSF model must come from accepted stars and have a plausible FWHM.
    cards = File.binread(testpath/"prepsfex.psf").scan(/.{80}/m)
    keyword = ->(k) { cards.grep(/^#{k}\s*=/).first[10, 20].to_f }
    assert_operator keyword.call("ACCEPTED"), :>, 0
    assert_includes 1.0..10.0, keyword.call("PSF_FWHM")
    assert_path_exists testpath/"prepsfex.homo.fits"
    # PSFEx names checkplots "<CHECKPLOT_NAME>_<catalogue>.png".
    assert_path_exists testpath/"fwhm_prepsfex.png"
    # PSFEx ignores the exit status of the `convert` hand-off, which rewrites
    # the PLPlot PNG in place. PLPlot alone leaves a 720x540 image; only
    # `convert -geometry 800x600` (CPLOT_DEFRESX/Y) produces 800x600.
    png = File.binread(testpath/"fwhm_prepsfex.png", 24)
    assert_equal "\x89PNG\r\n\x1A\n".b, png[0, 8]
    assert_equal [800, 600], png[16, 8].unpack("NN")
  end
end

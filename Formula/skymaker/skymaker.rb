class Skymaker < Formula
  desc "Simulate astronomical images"
  homepage "https://www.astromatic.net/software/skymaker/"
  url "https://github.com/astromatic/skymaker/archive/534967bae04f1bdd305836f04eea1d3ae1d59d9c.tar.gz"
  version "4.3.0.20250402"
  sha256 "6d79ab2237d2abcf1031458d10473d1c4c88c325fe0482e090a206d9f37f1ee1"
  license "GPL-3.0-or-later"
  head "https://github.com/astromatic/skymaker.git", branch: "master"

  livecheck do
    skip "Pinned master snapshot; updated by scripts/bump-snapshots.py"
  end

  depends_on "autoconf" => :build
  depends_on "automake" => :build
  depends_on "libtool" => :build
  depends_on "cfitsio"
  depends_on "fftw"

  on_macos do
    depends_on "libomp"
  end

  deny_network_access!

  def install
    # K&R code that C23 rejects is still present on master: the bundled WCS
    # library (src/wcs/lin.c:201) and `static double gammln();`
    # (src/random.c:49). autoconf >= 2.72 selects -std=gnu23 by default, so
    # pin the language back to C17.
    ENV.append "CFLAGS", "-std=gnu17"

    # The non-sincos() fallback in src/rasters.c:155 is missing a semicolon.
    # macOS has no sincos(), so it is the branch that gets compiled. Tolerate an
    # upstream fix (no match then) so --HEAD and later snapshots keep building.
    inreplace "src/rasters.c", /^(\s*sang = sin\(obj->raster_posang \* DEG\))$/, "\\1;", audit_result: false

    # open_cfitsio() passes an uninitialised status to fits_open_file(), so
    # tile-compressed (.fz) input fails at random. No match once fixed upstream.
    inreplace "src/fits/fitscat.c", /^(\s*int status);$/, "\\1 = 0;", audit_result: false

    # src/noise.c and src/corr.c include <omp.h> when threads are enabled (the
    # default). Apple clang needs libomp, and superenv strips a bare -fopenmp
    # but keeps "-Xpreprocessor -fopenmp".
    if OS.mac?
      ENV.append "CFLAGS", "-Xpreprocessor -fopenmp"
      ENV.append "CPPFLAGS", "-I#{formula_opt_include("libomp")}"
      ENV.append "LDFLAGS", "-L#{formula_opt_lib("libomp")}"
      ENV.append "LIBS", "-lomp"
    end

    system "./autogen.sh"
    system "./configure", "--disable-silent-rules",
                          "--with-fftw-libdir=#{formula_opt_lib("fftw")}",
                          "--with-fftw-incdir=#{formula_opt_include("fftw")}",
                          "--with-cfitsio-libdir=#{formula_opt_lib("cfitsio")}",
                          "--with-cfitsio-incdir=#{formula_opt_include("cfitsio")}",
                          *std_configure_args
    system "make", "install"

    # Upstream installs a man-page *fragment* (sky.x) into share/man/manx,
    # which is not a man page and confuses `man`.
    rm_r(man/"manx") if (man/"manx").exist?
  end

  test do
    ENV["OMP_NUM_THREADS"] = "2"

    # One star and one bulge+disk galaxy. The shipped config/sample.list
    # references a raster image that is not distributed, so it is not used.
    (testpath/"test.list").write <<~EOS
      100 64.0 64.0 18.0
      200 32.0 80.0 19.5 0.4 1.2 0.8 30.0 2.5 0.3 45.0
    EOS

    # IMAGE_TYPE defaults to SKY. The PSF and the galaxy convolution use FFTW;
    # CORREL_TYPE NOISE adds the OpenMP correlated-noise filter (src/corr.c).
    system bin/"sky", "test.list",
           "-IMAGE_NAME", "sim.fits",
           "-IMAGE_SIZE", "128",
           "-PSF_MAPSIZE", "256",
           "-AUREOLE_RADIUS", "0",
           "-STARCOUNT_ZP", "0",
           "-CORREL_TYPE", "NOISE",
           "-SEED_MOTION", "1",
           "-SEED_STARPOS", "1",
           "-NTHREADS", "2",
           "-VERBOSE_TYPE", "QUIET"

    system formula_opt_bin("cfitsio")/"fitsverify", "-q", "-e", "sim.fits"
    data = File.binread(testpath/"sim.fits")
    cards = data.scan(/.{80}/m)
    nend = cards.index { |c| c.start_with?("END ") }
    header = cards[0...nend].join("\n")
    assert_match(/^BITPIX\s+=\s+-32\b/, header)
    assert_match(/^NAXIS1\s+=\s+128\b/, header)
    assert_match(/^NAXIS2\s+=\s+128\b/, header)

    # The noise is not reproducible, so only check that the image is finite,
    # that the brightest pixel is the star at (64, 64) and that it stands far
    # above the background noise (median absolute deviation).
    pixels = data[((nend / 36) + 1) * 2880, 4 * 128 * 128].unpack("g*")
    assert_equal 128 * 128, pixels.size
    assert(pixels.all?(&:finite?))
    peak = pixels.index(pixels.max)
    assert_in_delta 63, peak % 128, 2
    assert_in_delta 63, peak / 128, 2
    sorted = pixels.sort
    median = sorted[sorted.size / 2]
    mad = pixels.map { |v| (v - median).abs }.sort[pixels.size / 2]
    assert_operator mad, :>, 0
    assert_operator pixels.max - median, :>, 100 * mad

    types = (testpath/"sim.list").read.lines.map { |l| l.split.first }
    assert_includes types, "100"
    assert_includes types, "200"
  end
end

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

    system "./autogen.sh"
    system "./configure", "--disable-silent-rules",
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

    # default.sex, default.param and default.psf are picked up from the cwd.
    # default.param requests XMODEL_IMAGE, MAG_MODEL and SPREAD_MODEL, so the
    # model-fitting path (FFTW + OpenBLAS) runs.
    cp_r Dir[pkgshare/"tests/*"], testpath
    common = ["-WEIGHT_IMAGE", "galaxies.weight.fits",
              "-STARNNW_NAME", "#{pkgshare}/default.nnw",
              "-NTHREADS", "2",
              "-VERBOSE_TYPE", "QUIET"]

    system bin/"sex", "galaxies.fits", *common,
           "-CATALOG_TYPE", "ASCII_HEAD",
           "-CATALOG_NAME", "galaxies.txt",
           "-WRITE_XML", "N"
    lines = (testpath/"galaxies.txt").read.lines
    col = lines.grep(/\bXMODEL_IMAGE\b/).first.split[1].to_i - 1
    rows = lines.reject { |l| l.start_with?("#") || l.strip.empty? }
    refute_empty rows
    assert(rows.all? { |r| Float(r.split[col]).finite? })

    # Default FITS_LDAC output plus the XML report, read back with ldactoasc.
    system bin/"sex", "galaxies.fits", *common, "-CATALOG_NAME", "galaxies.cat"
    assert_path_exists testpath/"sex.xml"
    refute_empty shell_output("#{bin}/ldactoasc galaxies.cat").lines.reject { |l| l.start_with?("#") }
  end
end

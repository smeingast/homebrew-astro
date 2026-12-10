class Stiff < Formula
  desc "Convert astronomical FITS images to TIFF"
  homepage "https://www.astromatic.net/software/stiff/"
  url "https://github.com/astromatic/stiff/archive/6f74922a43adc892cec26233ad3560807d01d422.tar.gz"
  version "2.7.1.20180527"
  sha256 "3a55adb046051583d8c667aa2618d5030f8993f0d7c484db76036f9202b27e26"
  license "GPL-3.0-or-later"
  head "https://github.com/astromatic/stiff.git", branch: "master"

  livecheck do
    skip "Pinned master snapshot; updated by scripts/bump-snapshots.py"
  end

  depends_on "autoconf" => :build
  depends_on "automake" => :build
  # acx_libtiff.m4 links -ltiff -ljpeg -lz directly, so libjpeg is a direct
  # dependency of the binary, not only a transitive one through libtiff.
  depends_on "jpeg-turbo"
  depends_on "libtiff"

  uses_from_macos "zlib"

  deny_network_access!

  def install
    # configure.ac declares --with-z-libdir but passes the never-set
    # $with_libz_libdir to ACX_LIBTIFF (configure.ac:119 vs :186).
    inreplace "configure.ac", "$with_libz_libdir", "$with_z_libdir"

    # The 2018 headers define globals without `extern` (src/globals.h,
    # src/prefs.h, src/fits/fitscat_defs.h, ...), which fails to link under
    # the -fno-common default of modern compilers.
    ENV.append "CFLAGS", "-fcommon"

    # Regenerate the build system: the shipped configure and the 2008
    # autoconf/config.{guess,sub} predate arm64 macOS.
    system "autoreconf", "--force", "--install", "--verbose"

    args = %W[
      --disable-silent-rules
      --with-tiff-libdir=#{formula_opt_lib("libtiff")}
      --with-tiff-incdir=#{formula_opt_include("libtiff")}
      --with-jpeg-libdir=#{formula_opt_lib("jpeg-turbo")}
    ]
    args << "--with-z-libdir=#{formula_opt_lib("zlib")}" unless OS.mac?

    system "./configure", *args, *std_configure_args
    system "make", "install"

    # Upstream installs a man-page *fragment* (stiff.x) into share/man/manx,
    # which is not a man page and confuses `man`.
    rm_r(man/"manx") if (man/"manx").exist?
  end

  test do
    # A 64x64 BITPIX=-32 image: a smooth gradient plus one bright peak.
    n = 64
    cards = [
      ["SIMPLE", "T"], ["BITPIX", "-32"], ["NAXIS", "2"],
      ["NAXIS1", n.to_s], ["NAXIS2", n.to_s]
    ].map { |k, v| "#{k.ljust(8)}= #{v.rjust(20)}".ljust(80) }
    header = (cards.join + "END".ljust(80)).ljust(2880)
    pixels = Array.new(n * n) { |i| ((i % n) + (i / n)).to_f }
    pixels[(n / 2 * n) + (n / 2)] = 1000.0
    data = pixels.pack("g*")
    data += "\0" * ((2880 - (data.bytesize % 2880)) % 2880)
    (testpath/"in.fits").binwrite(header + data)

    # LZW exercises the libtiff/zlib path, JPEG the libjpeg one.
    system bin/"stiff", "in.fits", "-OUTFILE_NAME", "lzw.tif",
           "-COMPRESSION_TYPE", "LZW",
           "-XML_NAME", "stiff.xml",
           "-NTHREADS", "2",
           "-VERBOSE_TYPE", "QUIET"
    system bin/"stiff", "in.fits", "-OUTFILE_NAME", "jpeg.tif",
           "-COMPRESSION_TYPE", "JPEG",
           "-WRITE_XML", "N",
           "-NTHREADS", "2",
           "-VERBOSE_TYPE", "QUIET"

    { "lzw.tif" => "LZW", "jpeg.tif" => "JPEG" }.each do |file, compression|
      info = shell_output("#{formula_opt_bin("libtiff")}/tiffinfo #{testpath}/#{file}")
      assert_match(/Image Width: 64 Image Length: 64/, info)
      assert_match(/Compression Scheme: #{compression}/, info)
    end
    assert_path_exists testpath/"stiff.xml"
  end
end

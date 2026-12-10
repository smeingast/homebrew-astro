"""Offline tests for scripts/bump-snapshots.py (stdlib unittest only).

Run from the repository root:  python3 -m unittest discover -s scripts/tests -v
"""
import http.client
import importlib.util
import io
import json
import os
import sys
import tarfile
import tempfile
import unittest
from contextlib import redirect_stdout
from datetime import datetime, timezone
from pathlib import Path
from unittest import mock

SCRIPT = Path(__file__).resolve().parent.parent / "bump-snapshots.py"
_spec = importlib.util.spec_from_file_location("bump_snapshots", SCRIPT)
bump = importlib.util.module_from_spec(_spec)
# dataclasses resolve annotations through sys.modules.
sys.modules[_spec.name] = bump
_spec.loader.exec_module(bump)

OLD_SHA = "2f7e8b62a2ff78fa1dbd5d964cca7467f6e1966e"
NEW_SHA = "a" * 40
OLD_SUM = "72118d9b08556335ce10b5b8b7d43b20b3ac6205bb2d98fd1276968b7f8cca66"
NEW_SUM = "b" * 64

FORMULA = f'''class Swarp < Formula
  desc "Resample and co-add FITS images with WCS support"
  homepage "https://www.astromatic.net/software/swarp/"
  url "https://github.com/astromatic/swarp/archive/{OLD_SHA}.tar.gz"
  version "2.42.0.20260902"
  sha256 "{OLD_SUM}"
  license "GPL-3.0-or-later"
  head "https://github.com/astromatic/swarp.git", branch: "master"

  livecheck do
    skip "Pinned master snapshot; updated by scripts/bump-snapshots.py"
  end

  depends_on "cfitsio"

  resource "extra" do
    url "https://example.invalid/extra.tar.gz"
    sha256 "{"c" * 64}"
  end

  def install
    system "make", "install"
  end
end
'''

BOTTLE = '''  bottle do
    root_url "https://example.invalid/swarp"
    sha256 cellar: :any, arm64_tahoe: "{}"
  end

'''.format("d" * 64)

# Verbatim from the upstream configure.ac files (first line of each AC_INIT).
REAL_AC_INIT = {
    "swarp": ("AC_INIT(SWarp, 2.42.0, [astromatic@astromatic.net],\n"
              "\tswarp, [https://astromatic.net/software/swarp])\n", "2.42.0", (2, 42, 0)),
    "psfex": ("AC_INIT(PSFEx, 3.24.2, [astromatic@astromatic.net],\n"
              "\tpsfex, [https://astromatic.net/software/psfex])\n", "3.24.2", (3, 24, 2)),
    "sextractor": ("AC_INIT([SExtractor],[2.29.0],[astromatic@astromatic.iap.fr],\n"
                   "        [sextractor],[http://astromatic.net/software/sextractor])\n",
                   "2.29.0", (2, 29, 0)),
    "scamp": ("AC_INIT(SCAMP, 2.15.1dev, [astromatic@astromatic.net],\n"
              "\tscamp, [https://astromatic.net/software/scamp])\n", "2.15.1dev", (2, 15, 1)),
    "skymaker": ("AC_INIT([SkyMaker],[4.3.0], [https://github.com/astromatic/skymaker],\n"
                 "\tskymaker, [https://astromatic.net/software/skymaker])\n", "4.3.0", (4, 3, 0)),
    "stiff": ("AC_INIT(stiff, 2.7.1, [bertin@iap.fr])\n", "2.7.1", (2, 7, 1)),
}


def utc(text):
    return datetime.fromisoformat(text).replace(tzinfo=timezone.utc)


class AcInitTests(unittest.TestCase):
    def test_real_upstream_lines(self):
        for repo, (text, raw, base) in REAL_AC_INIT.items():
            with self.subTest(repo=repo):
                configure_ac = f"# comment AC_INIT(x, 9.9.9)\nAC_PREREQ(2.59)\n{text}AC_CONFIG_SRCDIR(src)\n"
                self.assertEqual(bump.parse_ac_init(configure_ac), raw)
                self.assertEqual(bump.base_version(raw), base)

    def test_two_argument_ac_init(self):
        self.assertEqual(bump.parse_ac_init("AC_INIT(SWarp, 2.42.0)\n"), "2.42.0")
        self.assertEqual(bump.parse_ac_init("AC_INIT([SWarp],[2.42.0])\n"), "2.42.0")
        self.assertEqual(bump.parse_ac_init("dnl AC_INIT(x, 9.9)\nAC_INIT(y, 1.2.3)\n"), "1.2.3")

    def test_dev_suffix_and_padding(self):
        self.assertEqual(bump.base_version("2.15.1dev"), (2, 15, 1))
        self.assertEqual(bump.base_version("3"), (3, 0, 0))
        self.assertEqual(bump.base_version("4.2"), (4, 2, 0))
        self.assertEqual(bump.base_version("1.2.3.4"), (1, 2, 3, 4))

    def test_malformed(self):
        for bad in ("AC_PREREQ(2.59)\n",
                    "AC_INIT(a, 1.0)\nAC_INIT(b, 2.0)\n",
                    "AC_INIT(onlyname)\n"):
            with self.subTest(bad=bad), self.assertRaises(bump.BumpError):
                bump.parse_ac_init(bad)
        with self.assertRaises(bump.BumpError):
            bump.base_version("dev")


class VersionTests(unittest.TestCase):
    def test_new_date(self):
        self.assertEqual(bump.next_version("2.42.0.20260902", (2, 42, 0), "20260915"),
                         ("2.42.0.20260915", []))

    def test_new_date_drops_suffix(self):
        self.assertEqual(bump.next_version("2.42.0.20260902.3", (2, 42, 0), "20260903")[0],
                         "2.42.0.20260903")

    def test_same_date_suffix(self):
        v1, notes = bump.next_version("2.42.0.20260902", (2, 42, 0), "20260902")
        self.assertEqual(v1, "2.42.0.20260902.1")
        self.assertEqual(notes, [])
        v2, _ = bump.next_version(v1, (2, 42, 0), "20260902")
        self.assertEqual(v2, "2.42.0.20260902.2")
        self.assertEqual(bump.next_version("2.42.0.20260902.9", (2, 42, 0), "20260902")[0],
                         "2.42.0.20260902.10")

    def test_backdated_commit(self):
        version, notes = bump.next_version("2.42.0.20260902", (2, 42, 0), "20260801")
        self.assertEqual(version, "2.42.0.20260902.1")
        self.assertEqual(len(notes), 1)
        self.assertIn("20260801", notes[0])

    def test_base_regression(self):
        version, notes = bump.next_version("2.42.0.20260902", (2, 41, 9), "20261001")
        self.assertEqual(version, "2.42.0.20261001")
        self.assertEqual(len(notes), 1)
        self.assertIn("2.41.9", notes[0])

    def test_base_regression_and_backdate(self):
        version, notes = bump.next_version("2.42.0.20260902.1", (2, 41, 0), "20260101")
        self.assertEqual(version, "2.42.0.20260902.2")
        self.assertEqual(len(notes), 2)

    def test_base_increase_resets_suffix(self):
        self.assertEqual(bump.next_version("2.42.0.20260902.4", (2, 43, 0), "20260902"),
                         ("2.43.0.20260902", []))
        # A higher base wins even with an older commit date.
        self.assertEqual(bump.next_version("2.42.0.20260902", (2, 43, 0), "20250101")[0],
                         "2.43.0.20250101")

    def test_short_previous_base_is_rejected(self):
        # "4.3.20250402" sorts above "4.3.0.20250402.1", so no safe successor.
        with self.assertRaises(bump.BumpError):
            bump.next_version("4.3.20250402", (4, 3, 0), "20250402")

    def test_four_part_base_is_cut_to_three(self):
        version, notes = bump.next_version("2.7.1.20180527", (2, 7, 1, 1), "20270101")
        self.assertEqual(version, "2.7.1.20270101")
        self.assertEqual(len(notes), 1)
        self.assertIn("2.7.1.1", notes[0])
        version, _ = bump.next_version("2.7.1.20180527", (2, 7, 2, 1), "20270101")
        self.assertEqual(version, "2.7.2.20270101")

    def test_previous_not_a_snapshot(self):
        with self.assertRaises(bump.BumpError):
            bump.next_version("2.41.5", (2, 42, 0), "20260902")


class FormulaTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        (self.root / "Formula" / "swarp").mkdir(parents=True)
        self.path = self.root / "Formula" / "swarp" / "swarp.rb"
        self.path.write_text(FORMULA)
        os.chmod(self.path, 0o644)

    def tearDown(self):
        self.tmp.cleanup()

    def result(self):
        pin = bump.parse_formula(self.path)
        return bump.Result(pin=pin, new_sha=NEW_SHA, new_version="2.42.0.20261001",
                           new_sha256=NEW_SUM)

    def test_parse(self):
        pin = bump.parse_formula(self.path)
        self.assertEqual((pin.name, pin.repo, pin.branch, pin.sha, pin.version, pin.sha256),
                         ("swarp", "swarp", "master", OLD_SHA, "2.42.0.20260902", OLD_SUM))

    def test_rewrite_preserves_other_bytes(self):
        new_text, notes = bump.rewrite_formula(FORMULA, self.result())
        self.assertEqual(notes, [])
        expected = (FORMULA
                    .replace(f"archive/{OLD_SHA}", f"archive/{NEW_SHA}")
                    .replace('version "2.42.0.20260902"', 'version "2.42.0.20261001"')
                    .replace(f'  sha256 "{OLD_SUM}"', f'  sha256 "{NEW_SUM}"'))
        self.assertEqual(new_text, expected)
        # The resource's url/sha256 (4-space indent) are untouched.
        self.assertIn("https://example.invalid/extra.tar.gz", new_text)
        self.assertIn("c" * 64, new_text)

    def test_bottle_block_removed(self):
        with_bottle = FORMULA.replace("  depends_on", BOTTLE + "  depends_on", 1)
        new_text, notes = bump.rewrite_formula(with_bottle, self.result())
        self.assertEqual(len(notes), 1)
        self.assertNotIn("bottle do", new_text)
        expected, _ = bump.rewrite_formula(FORMULA, self.result())
        self.assertEqual(new_text, expected)

    def test_revision_removed(self):
        with_revision = FORMULA.replace("  license", "  revision 2\n  license", 1)
        new_text, notes = bump.rewrite_formula(with_revision, self.result())
        self.assertNotIn("revision", new_text)
        self.assertIn("revision", notes[0])
        expected, _ = bump.rewrite_formula(FORMULA, self.result())
        self.assertEqual(new_text, expected)

    def test_malformed_formula_is_reported_not_skipped(self):
        self.path.write_text(FORMULA.replace(f"archive/{OLD_SHA}.tar.gz", "archive/refs/tags/2.41.5.tar.gz"))
        with mock.patch.object(bump, "fetch_head", side_effect=AssertionError("network")):
            code, out = self.run_main()
        self.assertEqual(code, 1)
        self.assertIn("swarp: url is not an astromatic commit archive", out)
        self.assertNotIn("current", out)

    def test_no_formulae_is_an_error(self):
        empty = Path(self.tmp.name) / "empty"
        empty.mkdir()
        out = io.StringIO()
        with redirect_stdout(out):
            code = bump.main(["--root", str(empty)])
        self.assertEqual(code, 1)
        self.assertIn("no formulae found", out.getvalue())

    def test_ambiguous_or_missing_stanzas(self):
        broken = {
            "two versions": FORMULA.replace('  license', '  version "1.0.0.20200101"\n  license'),
            "no sha256": FORMULA.replace(f'  sha256 "{OLD_SUM}"\n', ""),
            "no head": FORMULA.replace('  head "https://github.com/astromatic/swarp.git", branch: "master"\n', ""),
            "tag url": FORMULA.replace(f"archive/{OLD_SHA}.tar.gz", "archive/refs/tags/2.41.5.tar.gz"),
            "foreign head": FORMULA.replace("github.com/astromatic/swarp.git", "github.com/someone/swarp.git"),
            "head repo mismatch": FORMULA.replace("astromatic/swarp.git", "astromatic/scamp.git"),
        }
        for label, text in broken.items():
            with self.subTest(label=label):
                self.path.write_text(text)
                with self.assertRaises(bump.BumpError):
                    bump.parse_formula(self.path)

    def run_main(self, *args):
        out = io.StringIO()
        with redirect_stdout(out), mock.patch.dict(os.environ, {}, clear=False):
            os.environ.pop("GITHUB_OUTPUT", None)
            code = bump.main(["--root", str(self.root), *args])
        return code, out.getvalue()

    def test_no_change_downloads_nothing(self):
        with mock.patch.object(bump, "fetch_head", return_value=(OLD_SHA, utc("2026-09-02T09:47:21"))), \
             mock.patch.object(bump, "fetch_archive", side_effect=AssertionError("downloaded")):
            code, out = self.run_main("--check")
        self.assertEqual(code, 0)
        self.assertIn("current", out)
        self.assertEqual(self.path.read_text(), FORMULA)

    def test_bump_then_idempotent(self):
        configure_ac = REAL_AC_INIT["swarp"][0]
        head = mock.patch.object(bump, "fetch_head", return_value=(NEW_SHA, utc("2026-10-01T23:30:00")))
        archive = mock.patch.object(bump, "fetch_archive", return_value=(NEW_SUM, configure_ac))
        with head, archive:
            code, out = self.run_main("--check")
            self.assertEqual(code, 2)
            self.assertEqual(self.path.read_text(), FORMULA)

            code, out = self.run_main("--dry-run")
            self.assertEqual(code, 0)
            self.assertEqual(self.path.read_text(), FORMULA)

            summary = self.root / "summary.md"
            code, out = self.run_main("--summary-file", str(summary))
            self.assertEqual(code, 0)
            text = self.path.read_text()
            self.assertIn(f"archive/{NEW_SHA}.tar.gz", text)
            self.assertIn('version "2.42.0.20261001"', text)
            self.assertIn(f'sha256 "{NEW_SUM}"', text)
            self.assertEqual(os.stat(self.path).st_mode & 0o777, 0o644)
            self.assertIn(f"compare/{OLD_SHA}...{NEW_SHA}", summary.read_text())

        with mock.patch.object(bump, "fetch_head", return_value=(NEW_SHA, utc("2026-10-01T23:30:00"))), \
             mock.patch.object(bump, "fetch_archive", side_effect=AssertionError("downloaded")):
            code, _ = self.run_main()
        self.assertEqual(code, 0)
        self.assertEqual(self.path.read_text(), text)

    def test_failure_is_reported_and_others_continue(self):
        (self.root / "Formula" / "scamp").mkdir()
        other = self.root / "Formula" / "scamp" / "scamp.rb"
        other.write_text(FORMULA.replace("swarp", "scamp").replace("Swarp", "Scamp"))

        def head(repo, branch):
            if repo == "scamp":
                raise bump.BumpError("HTTP 500")
            return NEW_SHA, utc("2026-10-01T00:00:00")

        with mock.patch.object(bump, "fetch_head", side_effect=head), \
             mock.patch.object(bump, "fetch_archive", return_value=(NEW_SUM, REAL_AC_INIT["swarp"][0])):
            code, out = self.run_main()
        self.assertEqual(code, 1)
        self.assertIn("scamp: HTTP 500", out)
        self.assertIn(NEW_SHA, self.path.read_text())

    def add_scamp(self):
        (self.root / "Formula" / "scamp").mkdir()
        other = self.root / "Formula" / "scamp" / "scamp.rb"
        other.write_text(FORMULA.replace("swarp", "scamp").replace("Swarp", "Scamp"))

    def test_network_errors_become_failures(self):
        self.add_scamp()
        errors = {
            "timeout": TimeoutError("The read operation timed out"),
            "reset": ConnectionResetError(54, "Connection reset by peer"),
            "incomplete": http.client.IncompleteRead(b"x"),
            "bad json": json.JSONDecodeError("Expecting value", "<html>", 0),
        }
        for label, error in errors.items():
            with self.subTest(label=label):
                self.path.write_text(FORMULA)

                def fake_urlopen(request, timeout=None, error=error):
                    if "/scamp/" in request.full_url:
                        raise error
                    return io.BytesIO(json.dumps({
                        "sha": OLD_SHA,
                        "commit": {"committer": {"date": "2026-09-02T09:47:21Z"}},
                    }).encode())

                with mock.patch.object(bump.urllib.request, "urlopen", side_effect=fake_urlopen):
                    code, out = self.run_main("--dry-run")
                self.assertEqual(code, 1)
                self.assertIn("scamp: GET https://api.github.com/repos/astromatic/scamp/", out)
                self.assertIn(type(error).__name__, out)
                self.assertNotIn("All master snapshots are current", out)
                self.assertIn("No snapshot bumped: 1 of 2 formulae failed.", out)

    def test_unexpected_exception_does_not_stop_the_run(self):
        self.add_scamp()

        def head(repo, branch):
            if repo == "scamp":
                raise TimeoutError("The read operation timed out")
            return NEW_SHA, utc("2026-10-01T00:00:00")

        summary = self.root / "summary.md"
        with mock.patch.object(bump, "fetch_head", side_effect=head), \
             mock.patch.object(bump, "fetch_archive", return_value=(NEW_SUM, REAL_AC_INIT["swarp"][0])):
            code, out = self.run_main("--summary-file", str(summary))
        self.assertEqual(code, 1)
        self.assertIn("scamp: unexpected TimeoutError", out)
        self.assertIn(NEW_SHA, self.path.read_text())
        self.assertEqual(summary.read_text(), out)

    def test_truncated_archive(self):
        archive = self.root / "archive.tar.gz"
        with tarfile.open(archive, "w:gz") as tar:
            data = (b"AC_INIT(SWarp, 2.42.0)\n" + os.urandom(1 << 16))
            info = tarfile.TarInfo("swarp-x/configure.ac")
            info.size = len(data)
            tar.addfile(info, io.BytesIO(data))
        archive.write_bytes(archive.read_bytes()[: archive.stat().st_size // 2])
        with self.assertRaises(bump.BumpError):
            bump.read_configure_ac(archive)

    def test_all_failed_headline(self):
        self.add_scamp()
        with mock.patch.object(bump, "fetch_head", side_effect=bump.BumpError("HTTP 403")):
            code, out = self.run_main("--dry-run")
        self.assertEqual(code, 1)
        self.assertNotIn("current", out)
        self.assertIn("No snapshot bumped: 2 of 2 formulae failed.", out)

    def test_rate_limit_hint(self):
        error = bump.urllib.error.HTTPError("https://api.github.com/x", 403, "Forbidden", {}, None)
        with mock.patch.object(bump.urllib.request, "urlopen", side_effect=error), \
             self.assertRaisesRegex(bump.BumpError, "rate limit.*GH_TOKEN"):
            bump.http_get_json("https://api.github.com/x")

    def test_unknown_formula_name(self):
        with mock.patch.object(bump, "fetch_head", side_effect=AssertionError("network")):
            code, out = self.run_main("nosuch")
        self.assertEqual(code, 1)
        self.assertIn("nosuch", out)

    def test_github_output(self):
        gh_out = self.root / "gh_output"
        with mock.patch.object(bump, "fetch_head", return_value=(NEW_SHA, utc("2026-10-01T00:00:00"))), \
             mock.patch.object(bump, "fetch_archive", return_value=(NEW_SUM, REAL_AC_INIT["swarp"][0])), \
             mock.patch.dict(os.environ, {"GITHUB_OUTPUT": str(gh_out)}), \
             redirect_stdout(io.StringIO()):
            code = bump.main(["--root", str(self.root)])
        self.assertEqual(code, 0)
        self.assertEqual(gh_out.read_text(), "changed=true\nformulae=swarp\n")


class CommitDateTests(unittest.TestCase):
    def test_converted_to_utc(self):
        self.assertEqual(bump.parse_commit_date("2026-09-02T01:30:00+02:00").strftime("%Y%m%d"),
                         "20260901")
        self.assertEqual(bump.parse_commit_date("2026-09-02T09:47:21Z").strftime("%Y%m%d"),
                         "20260902")

    def test_invalid(self):
        for bad in (None, "yesterday", "2026-09-02T09:47:21"):
            with self.subTest(bad=bad), self.assertRaises(bump.BumpError):
                bump.parse_commit_date(bad)


if __name__ == "__main__":
    unittest.main()

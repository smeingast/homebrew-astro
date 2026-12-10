#!/usr/bin/env python3
"""Bump the pinned Astromatic master snapshots in Formula/*/*.rb.

Every formula in this tap pins one commit of an upstream master branch:

  url "https://github.com/astromatic/<repo>/archive/<sha>.tar.gz"
  version "<base>.<YYYYMMDD>[.<N>]"
  sha256 "<sha256 of that archive>"
  head "https://github.com/astromatic/<repo>.git", branch: "master"

For each formula this script asks the GitHub API for the current tip of the
`head` branch. If it moved, the script downloads the archive, hashes it, reads
AC_INIT from its configure.ac and rewrites those three lines in place.

The version is <AC_INIT numeric prefix, padded or cut to 3 parts>.<committer
date (UTC)>, plus .<N> only for another commit on the same date. It never goes
backwards: a lower AC_INIT keeps the previous base and an older committer date
keeps the previous date, and the summary says so.

Exit status: 0 on success (with or without changes), 2 with --check when a
bump is pending, 1 if any formula failed. Failures do not stop the others.
Python 3 standard library only.
"""
from __future__ import annotations

import argparse
import hashlib
import http.client
import json
import os
import re
import shutil
import sys
import tarfile
import tempfile
import urllib.error
import urllib.request
from dataclasses import dataclass, field
from datetime import datetime, timezone
from pathlib import Path

API_ROOT = "https://api.github.com"
ARCHIVE_URL = "https://github.com/astromatic/{repo}/archive/{sha}.tar.gz"
COMPARE_URL = "https://github.com/astromatic/{repo}/compare/{old}...{new}"
USER_AGENT = "homebrew-astro-bump-snapshots"
MIN_ARCHIVE_BYTES = 10 * 1024
HTTP_TIMEOUT = 60

SHA_RE = re.compile(r"^[0-9a-f]{40}$")
URL_LINE_RE = re.compile(r'^  url "(?P<value>[^"]*)"$', re.M)
VERSION_LINE_RE = re.compile(r'^  version "(?P<value>[^"]*)"$', re.M)
SHA256_LINE_RE = re.compile(r'^  sha256 "(?P<value>[^"]*)"$', re.M)
HEAD_LINE_RE = re.compile(r"^  head .*$", re.M)
ARCHIVE_URL_RE = re.compile(
    r"^https://github\.com/astromatic/(?P<repo>[A-Za-z0-9._-]+)"
    r"/archive/(?P<sha>[0-9a-f]{40})\.tar\.gz$"
)
HEAD_RE = re.compile(
    r'^  head "https://github\.com/(?P<owner>[A-Za-z0-9._-]+)/'
    r'(?P<repo>[A-Za-z0-9._-]+?)(?:\.git)?", branch: "(?P<branch>[^"]+)"$'
)
SNAPSHOT_VERSION_RE = re.compile(
    r"^(?P<base>\d+(?:\.\d+)*?)\.(?P<date>\d{8})(?:\.(?P<seq>\d+))?$"
)
AC_INIT_RE = re.compile(r"\bAC_INIT\(\s*\[?[^,\]]+\]?\s*,\s*\[?([^,\])\s]+)\]?")
NUMERIC_PREFIX_RE = re.compile(r"^\d+(?:\.\d+)*")
# A bottle block at formula top level: "  bottle do" up to the matching "  end",
# plus one following blank line so the layout stays tidy.
BOTTLE_BLOCK_RE = re.compile(r"^  bottle do\n(?:.*\n)*?  end\n(?:\n)?", re.M)
# A revision belongs to the version it was added for; a new version resets it.
REVISION_LINE_RE = re.compile(r"^  revision \d+\n", re.M)


class BumpError(Exception):
    """A per-formula failure; reported in the summary, not fatal to the run."""


# Transport and decode failures that end one formula, not the run. OSError
# covers socket timeouts and connection resets; HTTPException covers
# IncompleteRead and friends; ValueError covers JSONDecodeError.
NETWORK_ERRORS = (OSError, http.client.HTTPException, ValueError)


def _http_error(url: str, exc: urllib.error.HTTPError) -> BumpError:
    message = f"GET {url}: HTTP {exc.code}"
    if exc.code in (403, 429):
        message += (
            " (possibly the GitHub API rate limit; set GH_TOKEN to raise it)"
        )
    return BumpError(message)


@dataclass
class Pin:
    """The parsed snapshot stanzas of one formula."""

    name: str
    path: Path
    repo: str
    branch: str
    sha: str
    version: str
    sha256: str


@dataclass
class Result:
    """What happened to one formula."""

    pin: Pin
    new_sha: str = ""
    new_version: str = ""
    new_sha256: str = ""
    ac_init: str = ""
    commit_date: str = ""
    notes: list[str] = field(default_factory=list)

    @property
    def changed(self) -> bool:
        return bool(self.new_sha) and self.new_sha != self.pin.sha


# --------------------------------------------------------------------------
# Network (monkeypatched in the tests)
# --------------------------------------------------------------------------


def _token() -> str | None:
    return os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN") or None


def http_get_json(url: str) -> object:
    """GET a GitHub API URL and decode the JSON body."""
    headers = {
        "Accept": "application/vnd.github+json",
        "User-Agent": USER_AGENT,
        "X-GitHub-Api-Version": "2022-11-28",
    }
    token = _token()
    if token:
        headers["Authorization"] = f"Bearer {token}"
    request = urllib.request.Request(url, headers=headers)
    try:
        with urllib.request.urlopen(request, timeout=HTTP_TIMEOUT) as response:
            return json.load(response)
    except urllib.error.HTTPError as exc:
        raise _http_error(url, exc) from None
    except urllib.error.URLError as exc:
        raise BumpError(f"GET {url}: {exc.reason}") from None
    except NETWORK_ERRORS as exc:
        raise BumpError(f"GET {url}: {type(exc).__name__}: {exc}") from None


def fetch_head(repo: str, branch: str) -> tuple[str, datetime]:
    """Return (sha, committer date in UTC) of the tip of astromatic/<repo>@<branch>."""
    data = http_get_json(f"{API_ROOT}/repos/astromatic/{repo}/commits/{branch}")
    try:
        sha = data["sha"]
        date = data["commit"]["committer"]["date"]
    except (KeyError, TypeError):
        raise BumpError(f"unexpected API response for {repo}@{branch}") from None
    if not isinstance(sha, str) or not SHA_RE.match(sha):
        raise BumpError(f"API returned an invalid sha {sha!r} for {repo}")
    return sha, parse_commit_date(date)


def fetch_archive(repo: str, sha: str) -> tuple[str, str]:
    """Download the archive of one commit; return (sha256, configure.ac text).

    The token is deliberately not sent: github.com redirects archive downloads
    to codeload.github.com, and urllib would forward the header there.
    """
    url = ARCHIVE_URL.format(repo=repo, sha=sha)
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    digest = hashlib.sha256()
    size = 0
    with tempfile.TemporaryDirectory(prefix="bump-snapshots-") as tmp:
        archive = Path(tmp) / "archive.tar.gz"
        try:
            with urllib.request.urlopen(request, timeout=HTTP_TIMEOUT) as response:
                if response.status != 200:
                    raise BumpError(f"GET {url}: HTTP {response.status}")
                with archive.open("wb") as out:
                    while chunk := response.read(1 << 16):
                        digest.update(chunk)
                        size += len(chunk)
                        out.write(chunk)
        except urllib.error.HTTPError as exc:
            raise _http_error(url, exc) from None
        except urllib.error.URLError as exc:
            raise BumpError(f"GET {url}: {exc.reason}") from None
        except NETWORK_ERRORS as exc:
            raise BumpError(f"GET {url}: {type(exc).__name__}: {exc}") from None
        if size < MIN_ARCHIVE_BYTES:
            raise BumpError(f"{url}: only {size} bytes, refusing")
        configure_ac = read_configure_ac(archive)
    return digest.hexdigest(), configure_ac


def read_configure_ac(archive: Path) -> str:
    """Return <top>/configure.ac from a GitHub archive tarball."""
    try:
        with tarfile.open(archive, "r:gz") as tar:
            members = [
                m
                for m in tar.getmembers()
                if m.isfile() and len(m.name.split("/")) == 2
                and m.name.split("/")[1] == "configure.ac"
            ]
            if len(members) != 1:
                raise BumpError(f"{archive.name}: expected one top-level configure.ac")
            handle = tar.extractfile(members[0])
            if handle is None:
                raise BumpError(f"{archive.name}: cannot read configure.ac")
            return handle.read().decode("utf-8", errors="replace")
    except (tarfile.TarError, EOFError, OSError) as exc:
        raise BumpError(f"{archive.name}: not a valid tarball ({exc})") from None


# --------------------------------------------------------------------------
# Pure logic
# --------------------------------------------------------------------------


def parse_commit_date(value: object) -> datetime:
    if not isinstance(value, str):
        raise BumpError(f"invalid commit date {value!r}")
    try:
        parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        raise BumpError(f"invalid commit date {value!r}") from None
    if parsed.tzinfo is None:
        raise BumpError(f"commit date without a timezone: {value!r}")
    return parsed.astimezone(timezone.utc)


def parse_ac_init(configure_ac: str) -> str:
    """Return the raw version argument of the single AC_INIT in configure.ac."""
    lines = [
        line
        for line in configure_ac.splitlines()
        if not line.lstrip().startswith(("#", "dnl"))
    ]
    matches = AC_INIT_RE.findall("\n".join(lines))
    if len(matches) != 1:
        raise BumpError(f"expected exactly one AC_INIT, found {len(matches)}")
    return matches[0]


def base_version(ac_init_version: str) -> tuple[int, ...]:
    """Numeric prefix of an AC_INIT version, padded to three components."""
    match = NUMERIC_PREFIX_RE.match(ac_init_version)
    if not match:
        raise BumpError(f"AC_INIT version {ac_init_version!r} has no numeric prefix")
    parts = [int(p) for p in match.group(0).split(".")]
    while len(parts) < 3:
        parts.append(0)
    return tuple(parts)


def version_tuple(version: str) -> tuple[int, ...]:
    return tuple(int(p) for p in version.split("."))


def fmt(parts: tuple[int, ...]) -> str:
    return ".".join(str(p) for p in parts)


def next_version(
    previous: str, new_base: tuple[int, ...], commit_date: str
) -> tuple[str, list[str]]:
    """Compute the next snapshot version; never lower than `previous`.

    `commit_date` is YYYYMMDD (UTC). Returns (version, notes).
    """
    match = SNAPSHOT_VERSION_RE.match(previous)
    if not match:
        raise BumpError(f"current version {previous!r} is not <base>.<YYYYMMDD>[.<N>]")
    pbase = version_tuple(match.group("base"))
    if len(pbase) < 3:
        # "4.3.20250402" would sort above "4.3.0.20250402.1"; refuse to guess.
        raise BumpError(f"current version {previous!r} needs a base of at least 3 parts")
    pdate = match.group("date")
    pseq = int(match.group("seq") or 0)
    notes: list[str] = []

    if len(new_base) > 3:
        # 2.7.1.1.<date> would sort below 2.7.1.<date>: its 4th part is
        # compared with the old date token. Keep the version monotonic.
        notes.append(
            f"upstream AC_INIT base {fmt(new_base)} has more than 3 parts; "
            f"used {fmt(new_base[:3])}"
        )
        new_base = new_base[:3]

    base = new_base
    if new_base < pbase:
        notes.append(
            f"upstream AC_INIT base {fmt(new_base)} is lower than the pinned "
            f"{fmt(pbase)}; kept {fmt(pbase)}"
        )
        base = pbase

    if base > pbase:
        version = f"{fmt(base)}.{commit_date}"
    else:
        date = commit_date
        if commit_date < pdate:
            notes.append(
                f"upstream commit date {commit_date} is older than the pinned "
                f"{pdate}; kept {pdate}"
            )
            date = pdate
        if date > pdate:
            version = f"{fmt(base)}.{date}"
        else:
            version = f"{fmt(base)}.{date}.{pseq + 1}"

    if not version_tuple(version) > version_tuple(previous):
        raise BumpError(f"computed version {version} does not sort above {previous}")
    return version, notes


def _one(regex: re.Pattern[str], text: str, what: str, path: Path) -> re.Match[str]:
    matches = list(regex.finditer(text))
    if len(matches) != 1:
        raise BumpError(f"expected exactly one top-level {what} line, found {len(matches)}")
    return matches[0]


def parse_formula(path: Path) -> Pin:
    text = path.read_text()
    url = _one(URL_LINE_RE, text, "url", path).group("value")
    version = _one(VERSION_LINE_RE, text, "version", path).group("value")
    sha256 = _one(SHA256_LINE_RE, text, "sha256", path).group("value")
    head_line = _one(HEAD_LINE_RE, text, "head", path).group(0)

    url_match = ARCHIVE_URL_RE.match(url)
    if not url_match:
        raise BumpError(f"url is not an astromatic commit archive: {url}")
    head_match = HEAD_RE.match(head_line)
    if not head_match:
        raise BumpError(f"cannot parse head line: {head_line.strip()}")
    if head_match.group("owner") != "astromatic":
        raise BumpError(f"head is not an astromatic repository")
    if head_match.group("repo") != url_match.group("repo"):
        raise BumpError(f"url and head point at different repositories")
    if not re.fullmatch(r"[0-9a-f]{64}", sha256):
        raise BumpError(f"sha256 is not 64 hex digits")

    return Pin(
        name=path.stem,
        path=path,
        repo=url_match.group("repo"),
        branch=head_match.group("branch"),
        sha=url_match.group("sha"),
        version=version,
        sha256=sha256,
    )


def rewrite_formula(text: str, result: Result) -> tuple[str, list[str]]:
    """Return (new text, notes about stanzas removed along the way)."""
    repo = result.pin.repo
    replacements = [
        (URL_LINE_RE, f'  url "{ARCHIVE_URL.format(repo=repo, sha=result.new_sha)}"'),
        (VERSION_LINE_RE, f'  version "{result.new_version}"'),
        (SHA256_LINE_RE, f'  sha256 "{result.new_sha256}"'),
    ]
    for regex, line in replacements:
        text, count = regex.subn(lambda _m, line=line: line, text)
        if count != 1:
            raise BumpError(f"rewrite matched {count} lines")
    notes = []
    text, bottles = BOTTLE_BLOCK_RE.subn("", text)
    if bottles:
        notes.append("removed the bottle block (its bottles were built for the old version)")
    text, revisions = REVISION_LINE_RE.subn("", text)
    if revisions:
        notes.append("removed the revision line (a new version starts at revision 0)")
    return text, notes


def write_atomically(path: Path, text: str) -> None:
    fd, tmp = tempfile.mkstemp(prefix=f".{path.name}.", dir=path.parent)
    try:
        with os.fdopen(fd, "w") as out:
            out.write(text)
        shutil.copymode(path, tmp)
        os.replace(tmp, path)
    except BaseException:
        if os.path.exists(tmp):
            os.unlink(tmp)
        raise


# --------------------------------------------------------------------------
# Driver
# --------------------------------------------------------------------------


def discover(root: Path, names: list[str]) -> tuple[list[Path], list[str]]:
    """Return (formula paths, errors).

    Every formula in the tap is a snapshot formula, so all of them are
    returned and a malformed one fails in process() with a clear message
    instead of being skipped. No formulae at all is an error.
    """
    found = {p.stem: p for p in sorted((root / "Formula").glob("*/*.rb"))}
    if not found:
        return [], [f"no formulae found under {root / 'Formula'}"]
    if not names:
        return list(found.values()), []
    errors = [f"{n}: no formula of that name" for n in names if n not in found]
    return [found[n] for n in names if n in found], errors


def process(path: Path, write: bool) -> Result:
    pin = parse_formula(path)
    result = Result(pin=pin)
    sha, date = fetch_head(pin.repo, pin.branch)
    result.new_sha = sha
    result.commit_date = date.strftime("%Y-%m-%dT%H:%M:%SZ")
    if sha == pin.sha:
        return result

    result.new_sha256, configure_ac = fetch_archive(pin.repo, sha)
    result.ac_init = parse_ac_init(configure_ac)
    result.new_version, result.notes = next_version(
        pin.version, base_version(result.ac_init), date.strftime("%Y%m%d")
    )

    text = path.read_text()
    new_text, notes = rewrite_formula(text, result)
    result.notes += notes
    if write:
        write_atomically(path, new_text)
    return result


def summarize(results: list[Result], failures: list[str], write: bool) -> str:
    changed = [r for r in results if r.changed]
    lines: list[str] = []
    if changed:
        verb = "Bumped" if write else "Pending"
        lines += [
            f"{verb} Astromatic master snapshots:",
            "",
            "| formula | version | commit | AC_INIT | committed (UTC) |",
            "|---|---|---|---|---|",
        ]
        for r in changed:
            compare = COMPARE_URL.format(repo=r.pin.repo, old=r.pin.sha, new=r.new_sha)
            lines.append(
                f"| {r.pin.name} | {r.pin.version} → {r.new_version} "
                f"| [{r.pin.sha[:7]} → {r.new_sha[:7]}]({compare}) "
                f"| `{r.ac_init}` | {r.commit_date} |"
            )
        notes = [(r.pin.name, n) for r in changed for n in r.notes]
        if notes:
            lines += ["", "Notes:", ""]
            lines += [f"- {name}: {note}" for name, note in notes]
    elif failures:
        total = len(results) + len(failures)
        lines.append(f"No snapshot bumped: {len(failures)} of {total} formulae failed.")
    else:
        lines.append("All master snapshots are current.")
    unchanged = [r.pin.name for r in results if not r.changed]
    if changed and unchanged:
        lines += ["", f"Unchanged: {', '.join(unchanged)}."]
    if failures:
        lines += ["", "Failures:", ""]
        lines += [f"- {f}" for f in failures]
    return "\n".join(lines) + "\n"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument(
        "--root",
        type=Path,
        default=Path(__file__).resolve().parent.parent,
        help="tap root containing Formula/ (default: this repository)",
    )
    parser.add_argument("--dry-run", action="store_true", help="do not write formulae")
    parser.add_argument(
        "--check",
        action="store_true",
        help="do not write formulae; exit 2 if a bump is pending",
    )
    parser.add_argument("--summary-file", type=Path, help="also write the markdown summary here")
    parser.add_argument("formulae", nargs="*", help="limit to these formulae")
    args = parser.parse_args(argv)
    write = not (args.dry_run or args.check)

    paths, failures = discover(args.root, args.formulae)
    results: list[Result] = []
    for path in paths:
        try:
            results.append(process(path, write))
        except BumpError as exc:
            failures.append(f"{path.stem}: {exc}")
        except Exception as exc:  # noqa: BLE001 - one formula must not end the run
            failures.append(f"{path.stem}: unexpected {type(exc).__name__}: {exc}")

    summary = summarize(results, failures, write)
    sys.stdout.write(summary)
    if args.summary_file:
        args.summary_file.write_text(summary)

    changed = [r.pin.name for r in results if r.changed]
    github_output = os.environ.get("GITHUB_OUTPUT")
    if github_output:
        with open(github_output, "a") as out:
            out.write(f"changed={'true' if changed and write else 'false'}\n")
            out.write(f"formulae={' '.join(changed)}\n")

    if failures:
        return 1
    if args.check and changed:
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())

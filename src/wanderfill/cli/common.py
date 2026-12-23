"""What every command of the command line shares: the token, the client, the files it writes.

Writes nothing on the server. ``_client`` is the one place a client is made, and the one
switch for a cache (``cached=True``), which only the reporting commands may flip; the
tests patch it, and ``DEFAULT_WORKDIR``, here, so every other module calls
``common._client(...)`` and reads ``common.DEFAULT_WORKDIR`` through the module and never
as a copied name. The private-file writers make files of mode 0600 that refuse to follow
a link or replace a file they did not make. The argument types are the parser's.
"""

from __future__ import annotations

import argparse
import contextlib
import datetime as dt
import os
import secrets
import sys
import time
from pathlib import Path

from ..api.client import NomadMania
from ..api.errors import PlanInvalid, WanderfillError

# A radius in metres would ask for a great many map tiles.
MAX_RADIUS_KM = 20.0


DEFAULT_WORKDIR = Path.home() / ".local" / "share" / "wanderfill"


def read_dotenv(path: Path) -> dict[str, str]:
    """Parse a ``.env`` file. Deliberately tiny, deliberately not a dependency.

    Handles the two shapes people actually write — ``NM_TOKEN=x`` and
    ``export NM_TOKEN='x'`` — plus comments and blank lines. It does not do
    interpolation, multi-line values or ``${OTHER}`` expansion: this file holds
    one secret, and a parser with features is a parser with surprises.

    Never raises. A malformed line is skipped, because failing to start over a
    stray character in a file the user cannot see the contents of is a bad
    half-hour.
    """
    out: dict[str, str] = {}
    try:
        text = path.read_text(encoding="utf-8")
    except (OSError, UnicodeDecodeError):
        # Unreadable, or saved in some other encoding by an editor that meant
        # well. Either way it is not a token, and it is not worth dying over.
        return out
    for line in text.splitlines():
        s = line.strip()
        if not s or s.startswith("#"):
            continue
        if s.startswith("export "):
            s = s[7:].lstrip()
        key, sep, value = s.partition("=")
        if not sep:
            continue
        value = value.strip()
        if len(value) >= 2 and value[0] == value[-1] and value[0] in "'\"":
            value = value[1:-1]
        out[key.strip()] = value
    return out


def find_token() -> tuple[str, str]:
    """The token and where it came from, searched in order of explicitness.

    The environment wins, because an explicitly exported variable is somebody
    saying "this one, now" and a file on disk is not. After that: ``.env`` in
    the working directory, then in the repository root, so running from a
    subdirectory still works.

    The source is returned so the CLI can *say* which one it used. A token
    coming from a file the user forgot they wrote is exactly how the wrong
    account gets written to, and the plan protocol's account check is the last
    line of defence, not the first.
    """
    env = os.environ.get("NM_TOKEN")
    if env:
        return env, "NM_TOKEN in the environment"
    here = Path.cwd()
    for folder in (here, *here.parents):
        candidate = folder / ".env"
        if candidate.exists():
            token = read_dotenv(candidate).get("NM_TOKEN", "")
            if token:
                return token, str(candidate)
        if (folder / ".git").exists():
            break  # do not climb out of the repository looking for secrets
    return "", ""


_CLIENTS: list[NomadMania] = []


def _progress_printer():
    """A ``progress(label, done, total)`` that speaks every ~2 s, and once at the end.

    Line-buffered to stderr so it shows even when stdout is piped somewhere.
    """
    last = {"t": 0.0}
    started = time.monotonic()

    def show(label: str, done: int, total: int) -> None:
        now = time.monotonic()
        if done < total and now - last["t"] < 2.0:
            return
        last["t"] = now
        kb = sum(c.t.traffic.wire_bytes for c in _CLIENTS if hasattr(c.t, "traffic"))
        print(f"  {label} {done}/{total} · {kb / 1024:,.0f} KB · {now - started:.0f}s",
              file=sys.stderr, flush=True)

    return show


# How to store the token without it being shown, or put on a command line where the shell's
# history keeps it: the steps of site/start.html, step 5 (AGENTS.md §0a). Swift prints the
# same words (Token.missing).
NO_TOKEN = (
    "No token. Store it yourself, so that it is never shown or typed on a command line:\n"
    "  1. In Terminal, in this repo, type this line, but don't press Return yet:\n"
    "       (umask 077; set -C; printf \"NM_TOKEN='%s'\\n\" \"$(pbpaste)\" > .env)\n"
    "  2. Open nomadmania.com while logged in, and in the browser console run\n"
    "       copy(localStorage.getItem('token'))\n"
    "     It copies the token without showing it.\n"
    "  3. Press Return in Terminal, then clear the clipboard: pbcopy < /dev/null\n"
    "Not on a Mac: make .env with an editor, with the line NM_TOKEN='...' in it, then\n"
    "chmod 600 .env. site/start.html, step 5, has the details and Keychain instead.\n"
    "Then run `wanderfill whoami`.\n"
    "Never paste it into an issue, a gist, or a chat with a model."
)


def _client(args, *, cached: bool = False) -> NomadMania:
    """The one place clients are made, and so the one place a cache can be attached.

    ``cached=True`` is for commands that only read and only report: ``history``,
    ``evidence`` and ``share``. Anything that plans, applies, checks drift,
    deletes or replaces must see the server, so it never passes it — see api/cache.
    """
    token, source = find_token()
    if not token:
        sys.exit(NO_TOKEN)
    if source != "NM_TOKEN in the environment" and not getattr(args, "quiet", False):
        print(f"token from {_shown(source)}", file=sys.stderr)
    cache = None
    if cached:
        from ..api.cache import ReadCache

        cache = ReadCache(Path(getattr(args, "workdir", None) or DEFAULT_WORKDIR) / "cache",
                          refresh=getattr(args, "refresh", False))
    c = NomadMania(token, cache=cache)
    c.t.traffic.verbose = getattr(args, "verbose_net", False)
    c.progress = _progress_printer()
    _CLIENTS.append(c)
    return c


def _shown(value: object) -> str:
    """A path, a name or an error as the terminal gets it: one line, and none of it an order."""
    from ..plan.model import one_line

    return one_line(str(value).encode("utf-8", "replace").decode("utf-8"))


@contextlib.contextmanager
def _map_errors():
    """What reading map tiles can raise, as an error in plain words."""
    try:
        yield
    except ImportError as exc:
        raise WanderfillError(f"map tiles need the geo extra: pip install 'wanderfill[geo]' ({exc})"
                              ) from None
    except OSError as exc:
        raise WanderfillError(f"the map tile cache cannot be used: {exc}") from None


@contextlib.contextmanager
def _exit_two():
    """Any error of a review is 2: 1 is for the files that its ``plan`` is given."""
    try:
        yield
    except PlanInvalid as exc:
        raise WanderfillError(str(exc)) from None


def _check_dates(args) -> None:
    if args.until and args.until < args.since:
        raise WanderfillError(f"--until {args.until} is before --since {args.since}")


def _now() -> str:
    return dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds")


def _print_paths(paths: tuple[Path, Path]) -> None:
    print("\nthe page, if you would rather answer in a browser, and the list it was made from:")
    for path in paths:
        print(f"  {_shown(path)}")


def _write_pair(out: Path, what: str, made, html: str) -> tuple[Path, Path]:
    """The page and the list, named by the list's hash, so that no other list is replaced."""
    name = f"{what}-{made.sha256[:12]}"
    page, stored = out / f"{name}.html", out / f"{name}.json"
    text = made.to_json()
    try:
        out.mkdir(mode=0o700, parents=True, exist_ok=True)
        for path in (page, stored):
            if path.is_symlink():
                raise WanderfillError(
                    f"{_shown(path)} is a symbolic link; nothing is written through one")
        if stored.exists():
            try:
                same = type(made).load(stored).sha256 == made.sha256
            except PlanInvalid:
                same = False
            if not same:
                raise WanderfillError(
                    f"{_shown(stored)} is there and is not this list; move it away")
        written: list[tuple[Path, tuple[int, int, int, int]]] = []
        try:
            for path, content in ((stored, text), (page, html)):
                new = not os.path.lexists(path)
                _write_private(path, content, *[written] * new)
        except BaseException:  # half of a list is none
            for path, ours in written:
                if _file_id(path) == ours:
                    path.unlink(missing_ok=True)
            raise
    except OSError as exc:
        raise WanderfillError(f"{_shown(out)} cannot be written: {_shown(exc)}") from None
    return page, stored


def _file_id(path: Path) -> tuple[int, int, int, int] | None:
    """Which file is at ``path``: device and inode, and its size and time of writing.

    Device and inode alone are not enough. A file removed frees its inode, and a file made
    next can be given the same one at once (CI's filesystem did), so somebody else's file
    put where ours was would read as ours, and be removed as ours. A rename keeps the size
    and the time of writing; another file would have to match both to the nanosecond.
    """
    with contextlib.suppress(OSError):
        st = path.lstat()
        return st.st_dev, st.st_ino, st.st_size, st.st_mtime_ns
    return None


def _write_private(
    path: Path, text: str, owned: list[tuple[Path, tuple[int, int, int, int]]] | None = None
) -> None:
    """Replace ``path`` whole, by a file nobody else can read.

    Before anything is at ``path``, ``owned`` says which file it will be. An interrupt may
    come at any moment, and whoever cleans up must not have to guess whose it is.
    """
    tmp = path.with_name(f".{path.name}.{os.getpid()}.part")
    try:
        _write_part(tmp, text)
        if owned is not None and (ours := _file_id(tmp)):
            owned.append((path, ours))
        tmp.replace(path)
    except FileExistsError:  # not ours to remove
        raise
    except BaseException:
        tmp.unlink(missing_ok=True)
        raise


def _write_new(path: Path, text: str) -> None:
    """Make ``path``, whole and private, or raise :class:`FileExistsError` if anything is there.

    A hard link is made only if the name is free, and the file it names is complete: a run
    that is killed leaves a ``.part``, and never half a file that the next would not replace.
    """
    tmp = path.with_name(f".{secrets.token_hex(8)}.part")
    _write_part(tmp, text)
    try:
        os.link(tmp, path)
    finally:
        with contextlib.suppress(OSError):  # whichever way that went, it is settled
            tmp.unlink(missing_ok=True)


def _write_part(path: Path, text: str) -> None:
    """Write a file that is nothing yet, private, where nothing was."""
    data = text.encode("utf-8")
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(data)
    except BaseException:
        path.unlink(missing_ok=True)
        raise


def _new_plan_path(args, default: str) -> Path:
    """Where the plan goes. Never where something is, a dangling link included."""
    path = Path(args.plan or default)
    if os.path.lexists(path):
        raise WanderfillError(
            f"{_shown(path)} exists and is not replaced; name another with --plan")
    return path


def _write_plan(path: Path, plan, what: str) -> None:
    try:
        _write_new(path, plan.to_json())
    except OSError as exc:  # also if something came to be there meanwhile
        raise WanderfillError(
            f"{_shown(path)} cannot be written: {_shown(exc.strerror or exc)}") from None
    print(f"{_shown(path)}: {what} for account {plan.account}. Nothing was sent.")


AGAINST_CAMERA = "of your glasses, where your phone's camera was not at the time"


def _n(n: int, one: str) -> str:
    return f"{n} {one}" + ("" if n == 1 else "s")


def say_saved(saved, *, one: str, many: str, decided: dict | None = None) -> None:
    """What the page said of the answers file a plan is made from, if it said anything
    (``saved`` from the reader, or ``None``), and what is in the file and still open.

    The time is the clock of the device the page was open on: it orders nothing for sure,
    so the owner is asked which file they saved last. With ``decided``
    (:func:`~wanderfill.plan.trip_list.decisions`), the places between stretches are
    counted apart from the stretches, and what is still open is said, so that a file with
    an open question never reads as complete.
    """
    if saved is None:
        return
    at, answered, of = saved

    def word(n: int) -> str:
        return one if n == 1 else many

    def have(n: int) -> str:
        return "has" if n == 1 else "have"

    print(f"The page saved these answers at {at}, by the clock of the device it was open on.")
    places = ""
    if decided is not None:
        n = decided["places"]
        places = (f"; {decided['cut']} of {n} {'place' if n == 1 else 'places'} between "
                  "them answered")
    print(f"In it: {answered} of {of} {word(of)} answered{places}.")
    left = of - answered
    still = []
    if left:
        still.append(f"{left} {word(left)} {have(left)} no answer")
    if decided and decided["open"]:
        k = decided["open"]
        still.append(f"{k} {'place' if k == 1 else 'places'} between them that something "
                     f"suggests cutting {have(k)} no answer, and blank there is one trip")
    if decided and decided["waiting"]:
        w = decided["waiting"]
        still.append(f"{w} held {word(w)} {have(w)} a quality and none of the owner's words, so "
                     f"{'it goes' if w == 1 else 'they go'} into no trip yet")
    if still:
        print("Still open: " + "; ".join(still) + ".")
    print("If the owner saved answers more than once, ask which file they saved last: the time "
          "is their device's clock, and two files can have the same second.")


def _net_flags(parser) -> None:
    """``--refresh`` and ``--verbose`` for the commands that may read from the cache."""
    parser.add_argument("--refresh", action="store_true",
                        help="ignore the local cache and re-read everything from the server "
                             "(do this before copying into a form). Coordinates already "
                             "placed in a region keep it; delete the --cache file to re-ask")
    parser.add_argument("-v", "--verbose", dest="verbose_net", action="store_true",
                        help="print every request with its size and time")


def _day_arg(text: str) -> dt.date:
    """One spelling of a day: Python's own parser reads more than one."""
    with contextlib.suppress(ValueError):
        if (day := dt.date.fromisoformat(text)).isoformat() == text:
            return day
    raise argparse.ArgumentTypeError(f"{text!r} is not YYYY-MM-DD")


def _km_arg(text: str) -> float:
    with contextlib.suppress(ValueError):
        if 0 < (km := float(text)) <= MAX_RADIUS_KM:  # nor is NaN
            return km
    raise argparse.ArgumentTypeError(
        f"{text!r} is not a distance over 0 and up to {MAX_RADIUS_KM:g} km")


def _ids_arg(text: str) -> list[int]:
    """Region ids, one or more, with commas between."""
    out = []
    for part in text.split(","):
        part = part.strip()
        if not (part.lstrip("-").isascii() and part.lstrip("-").isdigit() and len(part) <= 9):
            raise argparse.ArgumentTypeError(f"{part!r} is not a region id")
        out.append(int(part))
    return out


def _homes_arg(text: str) -> list:
    """``ID[:FROM[:TO]]``, one or more, with commas between. FROM and TO are inclusive."""
    from ..plan.trips import Home

    out = []
    for part in text.split(","):
        bits = part.strip().split(":")
        if len(bits) > 3:
            raise argparse.ArgumentTypeError(f"{part!r} is not ID[:FROM[:TO]]")
        (region,) = _ids_arg(bits[0])
        first, last = (_day_arg(b) if b else None for b in [*bits[1:], "", ""][:2])
        if first and last and first > last:
            raise argparse.ArgumentTypeError(f"{part!r}: {first} is after {last}")
        out.append(Home(region, first, last))
    return out


def _gap_arg(text: str) -> int:
    if text.isascii() and text.isdigit() and len(text) <= 4 and (n := int(text)) >= 1:
        return n
    raise argparse.ArgumentTypeError(f"{text!r} is not a whole number of 1 or more")


def _kmh_arg(text: str) -> float:
    """A speed up to the one that no aircraft makes: beyond it nothing would be fast."""
    from ..plan.review import default_speeds

    top = default_speeds()["impossible_kmh"]
    with contextlib.suppress(ValueError):
        if 0 < (kmh := float(text)) <= top:  # nor is NaN
            return kmh
    raise argparse.ArgumentTypeError(f"{text!r} is not a speed over 0 and up to {top:g} km/h")

"""wanderfill command line.

The command set encodes the safety model rather than merely documenting it:

    whoami     confirm the token works and which account it belongs to
    export     read-only dump of the whole profile (also the rollback reference)
    resolve    coordinates -> region ids, with the stale-id repair
    evidence   index the photo library against what you claim — for verification
    sweep      show what each trip-segmentation setting produces
    plan       write a plan file. Never touches the server's state.
    series     series items near your photos, to answer in a conversation (ask,
               answer) or on a page; a plan from the answers, one series each; or a
               plan for one item you name yourself
    trips      stays your photos show, to answer in a conversation (ask, answer) or
               on a page; a plan of trips from the answers
    show       print a plan for a human to read
    apply      execute a plan file, and only a plan file
    share      draw your UN / ATLAS / NM numbers as an image. Reads only.
    history    where was I, and when: visa forms, ESTA, tax days, absences. Reads only.
    delete     undo ONE thing you have named by id: a visit, a trip, a region's
               visits, a DARE mark or a KYE tick
    sync-header  widen ONE trip's dates to span its regions; the server replaces
               the trip to do it, so every id in it changes

There is deliberately no command that computes and writes in one step.

``delete`` is the only way to take something off the profile, and it is deliberately
not a plan op: a plan is something the tool computed, and a deletion must
never be. Every kind takes one id per run, shows what it is about to remove,
does nothing without ``--confirm``, journals the request before sending it, and
reads the server back afterwards rather than trusting ``OK``. ``sync-header`` is
the one exception to it: the server deletes the trip and its visits and creates
the same ones with new ids. It is run with the same discipline and is not a plan
op either.

``evidence`` is the odd one out and deliberately so: it is the only command
whose output is aimed at the user rather than at the server. Everything else
here answers "what should my profile say"; that one answers "and could I prove
it if they asked".
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

from .. import __version__
from ..api.errors import (
    PlanInvalid,
    WanderfillError,
)
from .account import add_state_share, add_whoami_export
from .common import (
    _CLIENTS,
    _shown,
)
from .plans import add_apply, add_show_check
from .reports import add_reports
from .series import _series_parser
from .trips import _trips_parser
from .undo import add_undo

# ---------------------------------------------------------------- commands
































































































































# ------------------------------------------------------------------ parser




















class _Parser(argparse.ArgumentParser):
    def error(self, message):
        super().error(_shown(message))  # it says what was typed


def build_parser() -> argparse.ArgumentParser:
    p = _Parser(
        prog="wanderfill",
        description="Import your location history into NomadMania. Unofficial, unaffiliated.",
        epilog=(
            "Token comes from NM_TOKEN. Nothing leaves the profile except through "
            "`delete`, and through `sync-header`, where the server replaces one trip and its "
            "visits by new ones: one id per run, with --confirm."
        ),
    )
    p.add_argument("--version", action="version", version=f"wanderfill {__version__}")
    sub = p.add_subparsers(dest="command", required=True)

    add_whoami_export(sub)

    add_reports(sub)

    add_show_check(sub)

    _series_parser(sub)
    _trips_parser(sub)

    add_state_share(sub)

    add_undo(sub)

    add_apply(sub)

    return p


def _print_error(exc: Exception, args) -> None:
    """Lines of its own are in it, and names of files, which are to make none."""
    text = str(exc)
    for part in _broken_names(args):
        text = text.replace(part, _shown(part))
    print("error: " + "\n".join(_shown(line) for line in text.split("\n")), file=sys.stderr)


def _broken_names(args) -> list[str]:
    """The names with a line break in them, longest first, of the paths this command was given.

    By their parts, which are the same in a path that was made absolute.
    """
    given = [x for v in vars(args).values() for x in (v if isinstance(v, (list, tuple)) else [v])]
    parts = {part for x in (*given, Path.cwd()) if isinstance(x, (str, Path))
             for part in str(x).split("/") if "\n" in part}
    return sorted(parts, key=len, reverse=True)


def main(argv=None) -> int:
    args = build_parser().parse_args(argv)
    args.argv = list(argv) if argv is not None else sys.argv[1:]
    try:
        return args.func(args)
    except PlanInvalid as exc:  # a file that is not a plan, or a plan that is not valid
        _print_error(exc, args)
        return 1
    except WanderfillError as exc:
        _print_error(exc, args)
        return 2
    except KeyboardInterrupt:
        print("\ninterrupted", file=sys.stderr)
        return 130
    finally:
        # What the run cost on the wire, and what came from the cache instead.
        # Printed even on failure: on a slow link "how far did it get" matters.
        for c in _CLIENTS:
            for note in (c.cache.notes if c.cache else []):
                print(note, file=sys.stderr)
            if hasattr(c.t, "traffic") and c.t.traffic.requests:
                print(c.t.traffic.summary(), file=sys.stderr)
        _CLIENTS.clear()


if __name__ == "__main__":
    raise SystemExit(main())

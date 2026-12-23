"""Reading the Photos library for the reviews, and saying what in it counts.

Reads the library and prints to stderr; writes nothing anywhere. Which photos are the
owner's is decided in ``sources.photos_app``; what is printed here is what the owner has
to see about it: the glasses by model, the camera models that count as theirs only
because the library says so, the AirDrops that count for having come at once, and the
camera models of the review's dates when there is more than one.
"""

from __future__ import annotations

import dataclasses
import sys
from pathlib import Path

from ..api.errors import WanderfillError
from .common import _shown


def _photo_library(args, *, unplaced: bool = False) -> tuple[Path, list, list]:
    """Every photo in the Photos library, read once, whatever its date and its origin.

    Those that have a location, and with ``unplaced`` those that have none. The photo before
    `--since` says whether the first one after it had just landed, and another origin's
    photos are counted. A library that does not record the origins is refused.
    """
    import sqlite3

    from ..sources.photos_app import DEFAULT_LIBRARY, PhotosAppSource

    library = Path(args.library) if args.library else DEFAULT_LIBRARY
    if not library.exists():
        raise WanderfillError(f"there is no Photos library at {_shown(library)}")
    src = PhotosAppSource(library=library)
    print(f"reading {_shown(library)}...", file=sys.stderr)
    try:
        assets = list(src.assets())
        others = list(src.without_location()) if unplaced else []
    except (OSError, sqlite3.Error, ValueError, OverflowError) as exc:
        raise WanderfillError(f"{_shown(library)} cannot be read: {_shown(exc)}") from None
    off = getattr(args, "no_capture_source", False)
    _print_capture_source(assets, off=off)
    if off:
        assets = [dataclasses.replace(a, captured=False) for a in assets]
        others = [dataclasses.replace(p, origin="unknown", by_capture=False)
                  if p.by_capture else p for p in others]
    stale = getattr(args, "no_fresh_airdrop", False)
    _print_fresh_airdrop(assets, off=stale)
    if stale:
        assets = [dataclasses.replace(a, fresh=False) for a in assets]
        others = [dataclasses.replace(p, origin="airdrop", by_airdrop=False)
                  if p.by_airdrop else p for p in others]
    if not src.records_origin:
        raise WanderfillError(
            f"{_shown(library)} records neither which app imported a photo nor which camera "
            "took it, so it cannot say "
            "which are from your own camera. Nothing was written."
        )
    return library, assets, others


def _print_glasses(assets, origins, hint: str) -> None:
    """How many photos and videos of glasses there are, by model, and whether they count.

    Read it out: the models are as the app wrote them, and a pair that was not the owner's
    is theirs to see. With them counted, each is held against the phone's own camera.
    """
    from collections import Counter

    seen = Counter((a.camera or "model not recorded") for a in assets if a.origin == "glasses")
    if not seen:
        return
    how = ("counted, each held against your camera" if "glasses" in origins
           else f"not counted; {hint} counts them")
    print(f"glasses: {sum(seen.values())} photo(s) and video(s) with a place, {how}",
          file=sys.stderr)
    for name, n in seen.most_common():
        print(f"  {_shown(name)} {n}", file=sys.stderr)


def _print_capture_source(assets, *, off: bool) -> None:
    """Which camera models count as yours only because the library says a camera of this account.

    Read it: a model that was not yours in that year is another person's device on the
    same iCloud account, and ``--no-capture-source`` takes all of them out.
    """
    from ..sources.photos_app import by_capture_source

    table = by_capture_source(assets)
    if not table:
        return
    total = sum(sum(m.values()) for m in table.values())
    if off:
        print(f"capture source off: {total} photo(s) with no app recorded are not counted as "
              "your camera", file=sys.stderr)
        return
    print(f"your camera by capture source only (no app recorded): {total} photo(s). "
          "Check that every model was yours that year; if one was not, run again with "
          "--no-capture-source", file=sys.stderr)
    for year in sorted(table):
        models = ", ".join(f"{name} {n}" for name, n in
                           sorted(table[year].items(), key=lambda kv: -kv[1]))
        print(f"  {year}: {models}", file=sys.stderr)


def _print_fresh_airdrop(assets, *, off: bool) -> None:
    """The AirDrops that count as yours for having entered the library within a minute.

    AirDrop starts only within a few metres, so such a photo was taken beside you (the
    owner's rule, 2026-12-08). The models are the senders' cameras: read them, and
    ``--no-fresh-airdrop`` takes all of them out.
    """
    from ..sources.photos_app import FRESH_SECONDS, by_fresh_airdrop

    table = by_fresh_airdrop(assets)
    if not table:
        return
    total = sum(sum(m.values()) for m in table.values())
    if off:
        print(f"fresh AirDrop off: {total} photo(s) AirDropped within {FRESH_SECONDS} s of "
              "being taken are not counted as yours", file=sys.stderr)
        return
    print(f"AirDropped within {FRESH_SECONDS} s of being taken, counted as yours: "
          f"{total} photo(s) with a place, by the sender's camera. If one was not taken "
          "beside you, run again with --no-fresh-airdrop", file=sys.stderr)
    for year in sorted(table):
        models = ", ".join(f"{name} {n}" for name, n in
                           sorted(table[year].items(), key=lambda kv: -kv[1]))
        print(f"  {year}: {models}", file=sys.stderr)


CAMERA_DEVICES_NOTE = ("Every phone signed in to the same Apple ID counts as your camera, "
                       "whoever's it is. Nothing here says which model was yours.")


def _print_camera_devices(assets, since=None, until=None) -> None:
    """The camera models of the ``own-camera`` photos in the review's dates, if more than one.

    Warn only (the owner's decision of 2026-12-22): every one of them still counts. Nothing
    is printed when fewer than two models are recorded, for then the library cannot tell
    the devices apart. See :func:`~wanderfill.sources.photos_app.camera_devices`.
    """
    from ..sources.photos_app import NO_MODEL, camera_devices

    rows = camera_devices([a for a in assets
                           if (since is None or a.date >= since)
                           and (until is None or a.date <= until)])
    if not rows:
        return
    named = sum(1 for name, _ in rows if name != NO_MODEL)
    print(f"your camera in these dates: {sum(n for _, n in rows)} photo(s) from {named} camera "
          "models, all counted as your camera", file=sys.stderr)
    for name, n in rows:
        print(f"  {_shown(name)} {n}", file=sys.stderr)
    print(f"  {CAMERA_DEVICES_NOTE}", file=sys.stderr)


def _graded(args, origins, *, hint: str, spans, speeds, since, until=None,
            unplaced: bool = False) -> tuple[Path, list, list, list, int]:
    """The library read, its glasses said, and the shots of ``origins`` graded, for a review.

    One place for the start of both reviews, so that the glasses are printed as counted
    exactly when they are graded. ``since`` and ``until`` are what
    :func:`~wanderfill.plan.review.grade_by_origin` takes; ``hint`` is how to count the
    glasses with this command. Returns the library's path, its photos, those with no
    place (with ``unplaced`` only), the shots, and how many photos of other origins.
    """
    from ..plan.review import grade_by_origin

    library, assets, nowhere = _photo_library(args, unplaced=unplaced)
    _print_glasses(assets, origins, hint)
    shots, other = grade_by_origin(assets, spans, origins, since=since, until=until, **speeds)
    return library, assets, nowhere, shots, other


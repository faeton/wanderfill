"""The only two ways off the profile: delete and sync-header.

Both write, and neither is a plan op: a deletion is what the owner decided, not what the
tool computed (AGENTS.md rule 2). One id per run, a preview first, nothing sent without
``--confirm --reason``. ``_undo`` journals an ``open`` entry with the full record before
the request, reads the server back after, and closes the entry only on proof; any open
entry blocks every further deletion for the account until a human has closed it.
``sync-header`` widens one trip's dates, which the server does by deleting the trip and
its visits and making new ones, so it runs under the same discipline.
"""

from __future__ import annotations

from pathlib import Path

from ..api.client import QUALITY, _iso
from ..api.errors import (
    ApiError,
    DriftError,
    JournalCorrupt,
    WanderfillError,
)
from . import common


def _visit_snapshot(v) -> dict:
    """Everything needed to put a visit back, as JSON. Trip membership cannot be
    restored by ``add_visit`` — it is recorded so the loss is at least visible."""
    return {
        "id": v.id, "region": v.region, "quality": v.quality,
        "date_from": _iso(v.date_from), "date_to": _iso(v.date_to), "trip_id": v.trip_id,
    }


def _fmt_visit(v) -> str:
    return (
        f"visit {v.id} quality {v.quality} ({QUALITY.get(v.quality, '?')}) "
        f"{_iso(v.date_from) or 'undated'} → {_iso(v.date_to) or 'undated'}"
        + (f", owned by trip {v.trip_id}" if v.trip_id else ", standalone")
    )


def _undo(
    args, *, kind: str, key: str, label: str, preview: list[str], snapshot: object, run,
    on_open=None, on_close=None,
) -> int:
    """The shared shape of every ``wanderfill delete`` kind, and of ``sync-header``.

    Print what is about to be removed; stop unless ``--confirm``, with 2 and what
    blocks it if the account's journals would refuse a ``--confirm`` as they are
    now (read without the lock, nothing created, and read again under it); write an
    ``open`` journal entry *before* the request, carrying the full ``snapshot``
    of what is about to go so it can be put back; run the one client call,
    which does its own read-back; close the entry.

    What closes the entry is what closes an apply's: an outcome that proves
    nothing changed (``_proves_nothing_changed``) — the client refused before
    sending, or the server refused the write itself, with an ``ERROR`` body, a
    401/403 or another 4xx. Everything else — a lost answer, a read-back that
    disagrees or died (:class:`VerificationFailed`, whatever it died of), a bug —
    leaves the entry open and says how to close it, and **any** open entry in the
    account's journals, an apply's included, blocks every further write until the
    owner has read the server and closed it by hand. That includes an open entry
    for a different id: a region cannot be cleared while one of its visits is in
    an unknown state. The account's lock is held from that check to the last line,
    in ``--workdir`` and the default directory; a third one is not seen.

    ``on_open`` is given the error that left an entry open and the journal's path,
    and returns lines to print below it: what is known about the state it left.
    ``on_close`` is given the path and returns lines for an entry that closed, refused
    or done.
    """
    from types import SimpleNamespace

    from ..plan.apply import (
        CLOSE_BY_HAND,
        Journal,
        _proves_nothing_changed,
        account_lock,
        describe_open,
        make_workdir,
        open_entries,
    )

    for line in preview:
        print(line)
    c = args._client
    workdir = Path(args.workdir)
    dirs = (workdir, common.DEFAULT_WORKDIR)
    if not args.confirm:
        try:
            blocks = describe_open(open_entries(dirs, c.account_id()))
            blocks += [CLOSE_BY_HAND] if blocks else []
        except (DriftError, JournalCorrupt) as exc:
            blocks = [str(exc)]
        if blocks:
            print("\nDry run. Nothing was sent, and --confirm would be refused:")
            for line in blocks:
                print(line)
            return 2
        print("\nDry run. Nothing was sent. Re-run with --confirm to do it.")
        return 0

    if not (args.reason or "").strip():
        print("--confirm needs --reason 'why this is wrong' — it goes into the journal")
        return 2

    make_workdir(workdir)
    account = c.account_id()
    journal = Journal(workdir / f"deletes-{account}.ndjson")
    op = SimpleNamespace(key=key, kind=kind, label=f"{label} — reason: {args.reason.strip()}")
    with account_lock(dirs, account):
        if stuck := open_entries(dirs, account):
            for line in describe_open(stuck):
                print(line)
            print(CLOSE_BY_HAND)
            return 2
        try:
            journal.opening(op, snapshot=snapshot)
            try:
                removed = run()
            except Exception as exc:
                if not _proves_nothing_changed(exc):
                    raise
                journal.note(op, None, error=str(exc))
                print(f"refused, nothing changed: {exc}")
                for line in on_close(journal.path) if on_close else ():
                    print(line)
                return 1
            journal.note(op, removed)
        except (Exception, KeyboardInterrupt) as exc:
            if not _settled(journal, key):
                print(f"journal entry left OPEN: {key} in {journal.path}\n{CLOSE_BY_HAND}")
                for line in on_open(exc, journal.path) if on_open else ():
                    print(line)
            if not isinstance(exc, WanderfillError):
                raise
            print(f"error: {exc}")
            return 1
        print(f"done; server confirms. journal: {journal.path}")
        for line in on_close(journal.path) if on_close else ():
            print(line)
        return 0


def _settled(journal, key: str) -> bool:
    """Whether ``key`` is known not to be open; a journal that cannot be read does not say."""
    try:
        return key not in journal.unresolved()
    except WanderfillError:
        return False


def cmd_delete(args) -> int:
    """Undo one thing the user has named by id. Dry run unless ``--confirm``.

    Writes, per kind, exactly one request:
      visit   quickEnter/delete-visit {id}        one visit record
      trip    trips/delete-trip {trip_id}         the trip AND every visit it owns
      region  quickEnter/set-not-visited {region} every visit on the region
      dare    quickEnter/updateMQP {region, visits: 0}
      kye     kye/set-kye {qid, visited: 0}
    Why it is safe: each client method reads the thing first and refuses if it
    is not there, reads it back afterwards and raises if it still is; region and
    trip deletions are bound to the previewed set of visits/regions and refuse
    if it changed; trip-owned visits need ``--allow-trip-owned``; the full
    record is journalled before the request goes out; any unfinished entry in
    the account's journals blocks all further writes; no other run may be writing
    to the account; and there is no way to pass more than one id.
    What it costs: whatever is listed in the preview leaves the profile. Region
    and country counts follow at once; YES and the country row lag by up to an
    hour. The preview prints enough to put each thing back by hand.
    """
    c = common._client(args)
    args._client = c
    kind, ident = args.kind, args.id

    if kind == "visit":
        if args.region is None:
            print("delete visit needs --region REGION_ID (the region the visit is on)")
            return 2
        visits = c.visits_for_region(args.region)
        target = next((v for v in visits if v.id == ident), None)
        if target is None:
            ids = ", ".join(str(v.id) for v in visits) or "none"
            print(f"visit {ident} is not on region {args.region} (visits there: {ids})")
            return 2
        others = len(visits) - 1
        print(f"region {args.region}: {_fmt_visit(target)}")
        if target.trip_id is not None and not args.allow_trip_owned:
            print(f"it belongs to trip {target.trip_id} and would leave that trip too; "
                  "pass --allow-trip-owned if that is what you mean")
            return 2

        def run_visit():
            gone = c.delete_visit(ident, args.region, allow_trip_owned=args.allow_trip_owned)
            return _visit_snapshot(gone)

        return _undo(
            args, kind="delete_visit", key=f"delete_visit:{args.region}:{ident}",
            label=f"region {args.region} {_fmt_visit(target)}",
            preview=[
                (f"the region keeps {others} other visit(s)" if others
                 else "this is the region's ONLY visit: the region leaves the profile"),
            ],
            snapshot=_visit_snapshot(target),
            run=run_visit,
        )

    if kind == "region":
        visits = c.visits_for_region(ident)
        if not visits:
            print(f"region {ident} has no visits — nothing to clear")
            return 2
        print(f"region {ident} has {len(visits)} visit(s); ALL of them go:")
        for v in visits:
            print(f"  {_fmt_visit(v)}")
        owned = [v for v in visits if v.trip_id is not None]
        if owned and not args.allow_trip_owned:
            print(f"{len(owned)} of them belong to trips and would leave those trips too; "
                  "pass --allow-trip-owned if that is what you mean")
            return 2
        if not args.all_visits:
            print("this kind removes every visit on the region. If one visit is the problem, "
                  "use `delete visit <id> --region` instead; otherwise pass --all-visits")
            return 2

        def run_region():
            gone = c.clear_region(
                ident, allow_trip_owned=args.allow_trip_owned, expect_ids=[v.id for v in visits]
            )
            return [_visit_snapshot(v) for v in gone]

        return _undo(
            args, kind="clear_region", key=f"clear_region:{ident}",
            label=f"region {ident}: {len(visits)} visit(s)",
            preview=["the region leaves the profile"],
            snapshot=[_visit_snapshot(v) for v in visits],
            run=run_region,
        )

    if kind == "trip":
        try:
            trip = c.trip(ident).get("trip", {})
        except ApiError as exc:
            print(f"trip {ident}: {exc.description} — not on this account, or already gone")
            return 2
        regions = trip.get("regions", [])
        region_ids = [r.get("region", r.get("id")) for r in regions]

        def run_trip():
            return c.delete_trip(ident, expect_regions=region_ids)

        return _undo(
            args, kind="delete_trip", key=f"delete_trip:{ident}",
            label=f"trip {ident} {trip.get('date_from')}..{trip.get('date_to')} "
                  f"{len(regions)} region(s)",
            preview=[
                f"trip {ident}: {trip.get('date_from')} → {trip.get('date_to')} "
                f"'{trip.get('description', '')}'",
                f"it owns {len(regions)} visit(s), and they are deleted WITH the trip "
                "(add_visit can re-create them standalone, not inside this trip):",
            ] + [
                f"  region {r.get('region', r.get('id'))} {r.get('region_name', '')[:50]} "
                f"q{r.get('quality')} {r.get('date_from')} → {r.get('date_to')}"
                for r in regions
            ],
            snapshot=trip,
            run=run_trip,
        )

    if kind == "dare":
        def run_dare():
            c.unmark_dare(ident)
            return {"unmarked_dare": ident}

        if ident not in c.visited_dare_ids():
            print(f"DARE area {ident} is not marked — nothing to un-mark")
            return 2
        return _undo(
            args, kind="unmark_dare", key=f"unmark_dare:{ident}", label=f"DARE {ident}",
            preview=[f"DARE area {ident} is marked; un-marking it (updateMQP visits=0)"],
            snapshot={"dare": ident, "was_marked": True},
            run=run_dare,
        )

    if kind == "kye":
        def run_kye():
            c.unmark_kye(ident)
            return {"unticked_kye": ident}

        k = c.kye()
        ticked = {int(q) for q in k.get("visited", [])}
        if ident not in ticked:
            print(f"KYE quadrant {ident} is not ticked — nothing to un-tick")
            return 2
        return _undo(
            args, kind="unmark_kye", key=f"unmark_kye:{ident}", label=f"KYE {ident}",
            preview=[
                f"KYE quadrant {ident} is ticked ({len(ticked)} of {k.get('max', '?')} ticked); "
                "un-ticking it (set-kye visited=0)",
                "note: KYE has been seen to gain quadrants on its own; re-read the count later",
            ],
            snapshot={"kye": ident, "was_ticked": True, "ticked_count_before": len(ticked)},
            run=run_kye,
        )

    print(f"unknown kind {kind!r}")
    return 2


def cmd_sync_header(args) -> int:
    """Widen one trip's dates to span its regions. Dry run unless ``--confirm``.

    Writes exactly one request, ``trips/update-trip``, for the one trip id given.
    **The server deletes the trip and its visits and creates new ones**: the same
    dates, qualities and description under new ids. It is the named exception to
    AGENTS.md rule 2, approved by the owner on 2026-11-24.
    Why it is safe: the preview and the write are one piece of client code, so
    every refusal that reads can find (nothing to widen, a header that would be
    shortened, a year-only region, a row and visit that disagree, not exactly one
    visit per region) comes here and not after a ``--confirm``; the write is bound
    to the previewed header, description, rows and visits, and refuses if any of
    them changed; the trip as read and every visit in its regions are journalled
    before the request; the new trip and its visits are read back and compared;
    and it goes through ``_undo``, so an open entry or another run stops it, and an
    outcome that is not proved stays open and is never sent again.
    How the dates are derived: the earliest and the latest date of its own regions.
    What it costs: every id listed in the preview is dead afterwards, and so is any
    saved plan that names one.
    """
    c = common._client(args)
    args._client = c
    ident = args.trip_id
    try:
        shown = c.preview_trip_header(ident)
    except ApiError as exc:
        print(f"trip {ident}: refused, nothing was sent: {exc}")
        return 2
    names = {int(r["id"]): str(r.get("region_name") or "")[:50] for r in shown.trip["regions"]}
    key = f"sync_trip_header:{ident}"
    began: list[bool] = []
    result: dict = {}

    def run_sync():
        began.append(True)
        out = c.sync_trip_header(ident, expect_rows=shown.expect_rows)
        result.update(
            old_trip_id=ident, trip_id=out["trip_id"],
            visits=[{"region": rid, "old": out["old_visits"][rid], "new": new}
                    for rid, new in out["visits"].items()],
            was=out["was"], now=out["now"], response=out["response"],
        )
        return result

    def saved_copy(journal) -> str:
        return ("The saved copy of the trip and of every visit in its regions is the 'snapshot' of "
                f"the last open line of {key} in {journal}.")

    def what_changed() -> list[str]:
        def ids(name: str, old: int, new: int) -> str:
            return f"{name} {old} → {new}" if old != new else f"{name} {old} kept its id"

        pairs = [(ident, result["trip_id"]), *((v["old"], v["new"]) for v in result["visits"])]
        return [
            f"{ids('trip', *pairs[0])}; it reads {'..'.join(result['now'])}, was "
            f"{'..'.join(result['was'])}",
            *(f"  region {v['region']}: {ids('visit', v['old'], v['new'])}"
              for v in result["visits"]),
            "Record the new ids: whatever names the old ones is stale."
            if any(old != new for old, new in pairs) else "No id changed.",
        ]

    def at_the_end(journal) -> list[str]:
        return [*(what_changed() if result else ()), saved_copy(journal)]

    def what_is_known(exc, journal) -> list[str]:
        """Said under an entry left open, and nothing here that reads have not shown."""
        if not began or getattr(exc, "nothing_sent", False):
            return [f"Nothing was sent: trip {ident} was not saved by this run. To close the "
                    'entry, the owner appends a "done" line with "error" set.',
                    saved_copy(journal)]
        if result:
            lines = ["The save was read back and proved, only its journal line is missing:",
                     *what_changed()]
        elif hasattr(exc, "known"):
            lines = ["What the server showed afterwards:", *(f"  {x}" for x in exc.known),
                     "  new trips that could be its replacement: "
                     f"{exc.replacement_candidates or 'none found'}"]
        else:
            lines = [f"Whether trip {ident} was replaced is not known; it was not read back."]
        if not result:
            years = "-".join(sorted({d[:4] for d in shown.now}))
            lines.append(
                f"To look: the trips of {years} on the site, for one of "
                f"{shown.now[0]}..{shown.now[1]}; and `wanderfill export --full`, which has the "
                f"trip_id of every visit, for the visits of region(s) "
                f"{', '.join(map(str, shown.owned))}.")
        return [*lines, saved_copy(journal), "This tool sends nothing again and repairs nothing."]

    return _undo(
        args, kind="sync_trip_header", key=key,
        label=f"asked to widen trip {ident}, {shown.was[0]}..{shown.was[1]}, to "
              f"{shown.now[0]}..{shown.now[1]}, {len(shown.owned)} region(s)",
        preview=[
            f"trip {ident} '{shown.description}'",
            f"  its dates now:   {shown.was[0]} → {shown.was[1]}",
            f"  its dates after: {shown.now[0]} → {shown.now[1]}",
        ] + [
            f"  region {rid} {names[rid]}: visit {vid} quality {q} ({QUALITY.get(q, '?')}) "
            f"{a} → {b}" + (", hidden" if hidden else "")
            for rid, q, hidden, a, b, vid in shown.expect_rows[1:]
        ] + [
            f"The server does this by replacing the trip: it deletes trip {ident} and the "
            f"{len(shown.owned)} visit(s) above and creates new ones, with the same dates and "
            "qualities.",
            "EVERY trip and visit id listed here will change, and any saved plan naming one of "
            "them must be rebuilt.",
        ],
        snapshot={"trip": shown.trip,
                  "visits": [_visit_snapshot(v) for there in shown.visits.values() for v in there]},
        run=run_sync,
        on_open=what_is_known,
        on_close=at_the_end,
    )


def add_undo(sub) -> None:
    """The subcommands delete and sync-header, in the place build_parser gives them."""
    d = sub.add_parser(
        "delete",
        help="undo ONE thing by id (visit, trip, region, dare, kye) — dry run unless --confirm",
        description=(
            "Removes a single thing you have identified yourself, e.g. from "
            "`wanderfill export --full` or `wanderfill state`. Never computed, never "
            "batched: one id per run. Kinds: visit (needs --region), trip (deletes the "
            "visits it owns too), region (every visit on it), dare, kye."
        ),
    )
    d.add_argument("kind", choices=["visit", "trip", "region", "dare", "kye"])
    d.add_argument("id", type=int, help="visit id, trip id, region id, DARE area id or KYE qid")
    d.add_argument("--region", type=int, help="for kind=visit: the region the visit is on")
    d.add_argument("--confirm", action="store_true", help="actually send it (needs --reason)")
    d.add_argument("--reason", help="why this is wrong; written into the deletion journal")
    d.add_argument("--all-visits", action="store_true",
                   help="region: acknowledge that every visit on the region goes")
    d.add_argument("--allow-trip-owned", action="store_true",
                   help="visit/region: proceed even if a visit belongs to a trip "
                        "(it leaves the trip too)")
    d.add_argument("--workdir", default=str(common.DEFAULT_WORKDIR))
    d.set_defaults(func=cmd_delete)

    y = sub.add_parser(
        "sync-header",
        help="widen ONE trip's dates to span its regions — dry run unless --confirm",
        description=(
            "Moving a visit of a trip leaves the trip's own dates behind. This saves the one "
            "trip you name again with dates that span its regions. The server deletes the trip "
            "and its visits and creates new ones, so every id in it changes; it only ever "
            "widens, and refuses anything it would lose. One trip per run, never a plan op."
        ),
    )
    y.add_argument("trip_id", type=int, help="the trip, e.g. from `wanderfill export --full`")
    y.add_argument("--confirm", action="store_true", help="actually send it (needs --reason)")
    y.add_argument("--reason", help="why; written into the deletion journal")
    y.add_argument("--workdir", default=str(common.DEFAULT_WORKDIR))
    y.set_defaults(func=cmd_sync_header)

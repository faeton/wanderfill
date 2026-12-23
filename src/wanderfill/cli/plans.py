"""A plan file, from reading it to applying it: show, check and apply.

``show`` and ``check`` only read; ``check`` reads the live profile to say whether a plan
is still safe, and sends no write. ``apply`` is the one command here that writes, and it
writes only what the plan file says, through ``plan.apply``, which refuses on another
account, on drift and on an open journal entry, and reads the server back after.
"""

from __future__ import annotations

import contextlib
import json
import re
from pathlib import Path

from ..api.errors import (
    DriftError,
    JournalCorrupt,
    WanderfillError,
)
from . import common


def _incomplete(plan) -> None:
    """Say it again where the plan is read: it was made from an incomplete list."""
    from ..plan.model import incomplete_note

    if note := incomplete_note(plan):
        print(f"INCOMPLETE LIST: this plan was {note}.")


def cmd_show(args) -> int:
    from ..plan.model import Plan, one_line, validate

    # Names are the server's and words the owner's; neither may drive the terminal.
    plan = Plan.load(args.plan)
    print(one_line(f"plan for account {plan.account}, made {plan.created}"))
    print(one_line(f"tool {plan.tool}, schema {plan.schema}"))
    if plan.params:
        print(f"params: {json.dumps(plan.params)}")
    _incomplete(plan)
    print("\ncounts by kind and bucket:")
    for k, v in sorted(plan.counts().items()):
        print(f"  {one_line(k):28} {v:>5}")
    print(f"\n{len(plan.to_apply())} op(s) are in the apply bucket and would execute.")
    if args.verbose:
        # Everything a human needs to approve the write, not just its label.
        # Reviewing a plan from a summary that hides the dates, the visit id and
        # the quality is not review; it is assent.
        for op in plan.ops[: args.limit]:
            print("\n" + one_line(f"  [{op.bucket}] {op.kind}  {op.label}"))
            bits = []
            if op.region is not None:
                bits.append(f"region={op.region}")
            if op.visit_id is not None:
                bits.append(f"visit={op.visit_id}")
            if op.series is not None:
                bits.append(f"series={op.series}")
            if op.item is not None:
                bits.append(f"item={op.item}")
            if op.date_from or op.date_to:
                bits.append(f"dates={op.date_from}..{op.date_to}")
            if op.quality is not None:
                bits.append(f"quality={op.quality}")
            if op.allow_vaguer:
                bits.append("ALLOW_VAGUER — this may erase precision")
            if op.regions:
                if isinstance(op.regions, list):
                    bits.append(f"{len(op.regions)} trip region(s): "
                                + ",".join(str(r.get('id') if isinstance(r, dict) else r)
                                           for r in op.regions))
                else:  # not a plan the tool wrote; the problems below say so
                    bits.append(f"regions={op.regions!r}")
            print(one_line(f"      {'  '.join(bits)}"))
            print(one_line(f"      confidence {op.confidence}  |  {op.method}"))
            for e in op.evidence if isinstance(op.evidence, list) else [op.evidence]:
                print(one_line(f"        - {e}"))
            for p in op.proof if isinstance(op.proof, list) else [op.proof]:
                typed = isinstance(p, dict) and {"kind", "detail"} <= p.keys()
                print(one_line(f"        - proof {p['kind']}: {p['detail']}" if typed
                               else f"        - proof {p}"))
        if hidden := len(plan.ops) - len(plan.ops[: args.limit]):
            print(f"\n{hidden} more op(s) are not shown; --limit {len(plan.ops)} shows them all.")
    elif plan.ops:
        print("Run with -v to see dates, ids, quality and the evidence behind each op.")
    if problems := validate(plan):
        print(f"\nINVALID, and apply would refuse it ({len(problems)} problem(s)):")
        for p in problems:
            print(f"  ✗ {p}")
    return 0


def cmd_check(args) -> int:
    """Read-only: does this plan still match the profile it was built against?"""
    from ..plan.apply import (
        CLOSE_BY_HAND,
        GONE_IS_NOT_DONE,
        NOT_IN_THE_SERIES,
        OLD_KEY_IS_NOT_KNOWN,
        Journal,
        describe_open,
        doubles,
        gone,
        open_entries,
        tick_lists,
        tick_of,
        trips_under_old_keys,
    )
    from ..plan.model import Plan, basis_of, fingerprint, regions_touched, validate

    plan = Plan.load(args.plan)
    _incomplete(plan)
    if bad := validate(plan):
        # The account, drift and journal checks read the ops' ids, which a plan
        # like this may not have; and apply refuses it before any of them.
        print("BLOCKERS:")
        for p in bad:
            print(f"  ✗ {p}")
        print("\nAccount, drift and journal were not checked: the plan is not valid. "
              "This wrote nothing.")
        return 1

    c = common._client(args)
    ops = plan.to_apply()
    problems = []
    hints = []  # what to do about them, said once

    live = c.account_id()
    print(f"account: plan {plan.account}, logged in as {live}"
          f"{'  ✓' if live == plan.account else '  ✗ MISMATCH'}")
    if live != plan.account:
        problems.append("account mismatch")

    regions = sorted(regions_touched(ops))
    snap = None
    try:
        snap = c.snapshot(regions, tcc=any(o.kind == "mark_tcc" for o in ops))
    except WanderfillError as exc:
        problems.append(f"the profile cannot be read, so drift was not checked: {exc}")
    expected = plan.basis.get("fingerprint")
    if not expected:
        problems.append("no basis fingerprint — apply will refuse this plan")
    elif snap is not None:
        now = fingerprint(basis_of(snap, regions))
        same = now == expected
        print(f"drift:   {'unchanged since planning  ✓' if same else 'STATE HAS MOVED  ✗'}")
        if not same:
            problems.append("live state drifted; re-plan")

    workdir = Path(args.workdir)
    journal = Journal(workdir / f"journal-{plan.account}-{fingerprint(plan.basis)[:12]}.ndjson")
    try:
        stuck = open_entries((workdir, common.DEFAULT_WORKDIR), plan.account)
        if stuck:
            problems += describe_open(stuck)
            hints.append(CLOSE_BY_HAND)
        done = journal.done_keys()
        if old := trips_under_old_keys(journal, plan):
            problems += old
            hints.append(OLD_KEY_IS_NOT_KNOWN)
        unread = False
    except (JournalCorrupt, DriftError) as exc:
        problems.append(str(exc))
        done = set()
        unread = True
    if skipped := sum(op.key in done for op in ops):
        print(f"journal: {skipped} op(s) already applied and would be skipped")

    to_send = [op for op in ops if op.key not in done]
    ticks = {t for op in to_send if (t := tick_of(op))}
    left = [op for op in to_send if tick_of(op) is None]
    if snap is None:
        unread = unread or bool(ticks)
    else:
        problems += doubles(snap, to_send)
        try:
            ticked, missing = tick_lists(c, ops, snap, done)
        except WanderfillError as exc:
            problems.append(f"a list this plan ticks cannot be read: {exc}")
            unread = True
        else:
            if missing:
                problems += missing
                hints.append(NOT_IN_THE_SERIES)
            if lost := gone(snap, ticked, [op for op in ops if op.key in done], journal.path):
                problems += lost
                hints.append(GONE_IS_NOT_DONE)
            ticks = {(where, n) for where, n in ticks if n not in ticked[where]}
            # One tick spelled two ways is sent once; the second finds it ticked.
            if have := len(to_send) - len(left) - len(ticks):
                print(f"ticks:   {have} op(s) already ticked and would be skipped")

    print(f"\nLeft to send: {'at most ' * unread}{len(left) + len(ticks)} of {len(ops)} op(s), "
          f"in {len(regions_touched(left))} region(s).")
    if problems:
        print("\nBLOCKERS:")
        for p in problems:
            print(f"  ✗ {p}")
        for h in hints:
            print(f"  {h}")
        return 1
    print("No blockers. This wrote nothing.")
    return 0


def _print_apply_report(report) -> None:
    from ..plan.apply import CLOSE_BY_HAND
    from ..plan.model import one_line

    print(
        f"\nattempted {report.attempted}, succeeded {report.succeeded}, "
        f"failed {report.failed}, skipped {report.skipped}"
    )
    for label in report.already:
        print(f"  already ticked, not sent: {one_line(label)}")
    for e in report.errors:
        print(f"  error: {one_line(e)}")
    # Read back from the server, not from the responses. Printed, because a
    # verify file nobody opens is the habit that lapses.
    seen = report.verified
    for m in seen.get("mismatches", []):
        print(f"  MISMATCH: {m}")
    for n in seen.get("not_counted", []):
        print(f"  not counted: region {n['region']} — {n['why']} (quality {n['quality']})")
    for u in seen.get("unproven", []):
        print(f"  UNPROVEN: {u}")
    for t in seen.get("phantom_trips", []):
        print(f"  the visit in region {t['region']} is in trip {t['trip_id']}, "
              "as the server makes one for every visit added")
    if lost := seen.get("uncertain"):
        print(f"  UNCERTAIN: {lost['kind']} {lost['label']!r} (key {lost['key']}): its entry in "
              f"{lost['journal']} stays open. Read now:")
        if lost["answer"] is not None:
            print(f"    the server answered {lost['answer']}")
        for line in lost["now"]:
            print(f"    {line}")
        print(f"    {CLOSE_BY_HAND}")


def cmd_apply(args) -> int:
    """Run a plan and print what the server shows afterwards.

    Exits 1 if a run that finished has a mismatch, an unproven line or a verify
    file that could not be written; a transit that does not mark its region, and
    the trip the server makes around every new visit, are expected and are not
    among those. A plan that is not valid, or a file that is not a plan, is 1 too.
    A failed op is raised again after the report of what landed is printed, and
    :func:`main` returns 2 for it, or 130 for Ctrl-C.
    """
    from ..plan.apply import apply_plan, tick_name, tick_of
    from ..plan.model import Plan, one_line, validate

    plan = Plan.load(args.plan)
    ops = plan.to_apply()
    print(f"plan {args.plan}: {len(ops)} op(s) in the apply bucket")
    _incomplete(plan)
    if problems := validate(plan):
        print(f"\nThis plan is not valid; nothing was sent ({len(problems)} problem(s)):")
        for p in problems:
            print(f"  ✗ {p}")
        return 1
    c = common._client(args)
    if not args.confirm:
        print(
            "\nDry run. Nothing was sent.\n"
            "Re-run with --confirm to execute. Ops left in the 'review' bucket are\n"
            "never executed — edit the plan file to promote them."
        )
        return 0

    def said(op):
        which = f"{tick_name(op)}: " if tick_of(op) else ""
        return f"{op.kind:13} {which}{one_line(op.label)[:56]}"

    def progress(i, total, op, ok):
        mark = "ok " if ok else "ERR"
        print(f"  [{i:4}/{total}] {mark} {said(op)}")

    def skipped(i, total, op):
        print(f"  [{i:4}/{total}] skip {said(op)} (ticked already, not sent)")

    try:
        report = apply_plan(
            c, plan,
            workdir=Path(args.workdir),
            confirm=True,
            max_writes=args.max_writes,
            on_progress=progress,
            also=(common.DEFAULT_WORKDIR,),
            on_read_back=lambda line: print(f"\n{line}", flush=True),
            on_skip=skipped,
        )
    except (Exception, KeyboardInterrupt) as exc:
        if hasattr(exc, "report"):  # the run had started; a refusal has none
            # A closed or odd stdout, or another Ctrl-C, must not replace the error
            # that ended the run.
            with contextlib.suppress(OSError, ValueError, KeyboardInterrupt):
                _print_apply_report(exc.report)
        raise
    _print_apply_report(report)
    if not report.errors and (hint := _series_hint(ops)):
        print(hint)
    seen = report.verified
    return 1 if report.errors or seen.get("mismatches") or seen.get("unproven") else 0


VISIT_KINDS = ("add_visit", "update_visit", "create_trip")


def _series_hint(ops) -> str | None:
    """The command that asks about the series near the days these visits cover.

    A visit ticks nothing in a series, and the owner asked (2026-12-06) to be
    reminded of them whenever regions go on, so that none is forgotten. Only a
    hint: it reads nothing and suggests no item. Full dates only; a year-only or
    undated visit has no days to look at.
    """
    days = []
    for op in ops:
        if op.kind not in VISIT_KINDS:
            continue
        for d in (op.date_from, op.date_to):
            if isinstance(d, str) and re.fullmatch(r"\d{4}-\d{2}-\d{2}", d):
                days.append(d)
    if not days:
        return None
    return (
        "\nseries near these days are not ticked by a visit; to be asked about them:\n"
        f"  wanderfill series review --since {min(days)} --until {max(days)}"
    )


def add_apply(sub) -> None:
    """The subcommand apply, in the place build_parser gives it: the last."""
    a = sub.add_parser("apply", help="execute a plan file")
    a.add_argument("plan")
    a.add_argument("--confirm", action="store_true", help="actually write")
    a.add_argument("--max-writes", type=int, default=200)
    a.add_argument("--workdir", default=str(common.DEFAULT_WORKDIR))
    a.set_defaults(func=cmd_apply)


def add_show_check(sub) -> None:
    """The subcommands show and check, in the place build_parser gives them."""
    sh = sub.add_parser("show", help="print a plan file")
    sh.add_argument("plan")
    sh.add_argument("-v", "--verbose", action="store_true")
    sh.add_argument("--limit", type=int, default=40)
    sh.set_defaults(func=cmd_show)

    ck = sub.add_parser("check", help="read-only: is this plan still safe to apply?")
    ck.add_argument("plan")
    ck.add_argument("--workdir", default=str(common.DEFAULT_WORKDIR))
    ck.set_defaults(func=cmd_check)

"""``wanderfill mtp ...``: Most Traveled People, read, crosswalked from NomadMania, and checked.

    mtp whoami      which MTP account the session is
    mtp export      the profile's lists, as MTP has them (a snapshot, not a backup)
    mtp resolve     coordinates to MTP region / TCC / UN / ISO ids
    mtp crosswalk   NomadMania regions over MTP regions, by polygon (slow once, cached)
    mtp plan        MTP regions that follow from the NomadMania profile; writes a plan file
    mtp apply       check the plan's ids on MTP, one per request; dry run without --confirm

The session comes from MTP_SESSION, in the environment or in a ``.env``: the value of
the ``__Secure-better-auth.session_token`` cookie on mtp.travel, as the browser
stores it. It is a credential: never on a command line, never in a chat.

MTP has no dates. Its only write here is *check*; nothing is ever unchecked by a
plan, and unchecking a country on MTP cascades into its regions, so this tool has
no command for it.
"""

from __future__ import annotations

import datetime as dt
import hashlib
import json
import os
import re
import sys
from pathlib import Path

from ..api.errors import AccountMismatch, DriftError, PlanInvalid, WanderfillError
from . import common
from .common import DEFAULT_WORKDIR, _shown, _write_new, _write_private, read_dotenv

PLAN_KIND = "wanderfill/mtp-check/1"


def find_session() -> tuple[str, str]:
    env = os.environ.get("MTP_SESSION")
    if env:
        return env, "MTP_SESSION in the environment"
    here = Path.cwd()
    for folder in (here, *here.parents):
        candidate = folder / ".env"
        if candidate.exists():
            value = read_dotenv(candidate).get("MTP_SESSION", "")
            if value:
                return value, str(candidate)
        if (folder / ".git").exists():
            break
    return "", ""


def _mtp(args):
    from ..mtp.client import Mtp

    session, source = find_session()
    if not session:
        sys.exit(
            "No MTP session. Sign in on mtp.travel, open the browser's storage inspector,\n"
            "copy the value of the cookie __Secure-better-auth.session_token, and put it\n"
            "in a .env next to this repo (chmod 600) as MTP_SESSION='...'.\n"
            "Never paste it into an issue, a gist, or a chat with a model."
        )
    print(f"MTP session from {_shown(source)}", file=sys.stderr)
    return Mtp(session)


def _workdir(args) -> Path:
    """``<workdir>/mtp``, also when that folder itself was given: a second journal in
    ``mtp/mtp`` would not see what is open in the first."""
    p = Path(getattr(args, "workdir", None) or DEFAULT_WORKDIR)
    if p.name != "mtp":
        p = p / "mtp"
    p.mkdir(parents=True, exist_ok=True)
    return p


def _state_hash(lists: dict[str, list[int]]) -> str:
    return hashlib.sha256(json.dumps(lists, sort_keys=True).encode()).hexdigest()[:16]


def _ops_hash(ops: list[dict]) -> str:
    return hashlib.sha256(json.dumps(ops, sort_keys=True).encode()).hexdigest()


def _now() -> str:
    return dt.datetime.now().strftime("%Y%m%d-%H%M%S")


# -- whoami / export / resolve -------------------------------------------------


def cmd_whoami(args) -> int:
    m = _mtp(args)
    me = m.whoami()
    lists = m.checklists()
    print(json.dumps({**me, "checked": {k: len(v) for k, v in lists.items() if v}}, indent=1))
    print(m.traffic.summary(), file=sys.stderr)
    return 0


def cmd_export(args) -> int:
    m = _mtp(args)
    me = m.whoami()
    out = {"account": me["user_id"], "read_at": dt.datetime.now().isoformat(timespec="seconds"),
           "lists": m.checklists()}
    text = json.dumps(out, indent=1)
    if args.out:
        _write_private(Path(args.out), text + "\n")
        print(f"wrote {_shown(args.out)}", file=sys.stderr)
    else:
        print(text)
    print(m.traffic.summary(), file=sys.stderr)
    return 0


def cmd_resolve(args) -> int:
    from ..mtp.tiles import MtpResolver, MtpTileReader

    r = MtpResolver(MtpTileReader(), zoom=args.zoom)
    p = r.resolve(args.lat, args.lon)
    print(json.dumps(p.__dict__))
    return 0 if p.method != "tile_error" else 2


# -- crosswalk -----------------------------------------------------------------


def build_crosswalk(zoom: int, out: Path) -> dict:
    """Harvest both maps at ``zoom``, stitch them, and write the crosswalk to ``out``."""
    from ..geo.tiles import TileReader
    from ..mtp.crosswalk import crosswalk
    from ..mtp.tiles import LAYERS, MtpTileReader, harvest, stitch

    def say(name):
        return lambda z, asked, present: print(
            f"  {name} z{z}: {present} of {asked} tiles", file=sys.stderr, flush=True)

    nm_reader, mtp_reader = TileReader(), MtpTileReader()
    nm_tiles = harvest(lambda z, x, y: nm_reader.raw("regions", z, x, y), zoom,
                       progress=say("NomadMania"))
    mtp_tiles = harvest(lambda z, x, y: mtp_reader.raw("main", z, x, y), zoom,
                        progress=say("MTP"))
    if nm_reader.failed or mtp_reader.failed:
        raise WanderfillError(
            f"{len(nm_reader.failed)} NomadMania and {len(mtp_reader.failed)} MTP tiles could "
            "not be read; a crosswalk with holes is wrong quietly. Run it again.")

    def nm_pieces():
        for x, y in nm_tiles:
            for p, g in nm_reader.polygons("regions", zoom, x, y):
                if p.get("id") is not None:
                    yield "regions", (int(p["id"]), str(p.get("name", ""))), (
                        g if g.is_valid else g.buffer(0))

    def mtp_pieces():
        for x, y in mtp_tiles:
            for layer, ident, _p, g in mtp_reader.features(zoom, x, y):
                if layer in LAYERS:
                    yield layer, ident, g

    nm_geo = stitch(nm_pieces())
    mtp_geo = stitch(mtp_pieces())
    layers = {}
    for layer in LAYERS:
        links = crosswalk(((rid, name, g) for (_, (rid, name)), g in nm_geo.items()),
                          ((ident, g) for (lyr, ident), g in mtp_geo.items() if lyr == layer))
        layers[layer] = {str(k): {"name": v.nm_name, "status": v.status, "shares": v.shares,
                                  "covered": v.covered} for k, v in sorted(links.items())}
    data = {"zoom": zoom, "built": dt.date.today().isoformat(), "layers": layers}
    _write_private(out, json.dumps(data, indent=0, ensure_ascii=False) + "\n")
    return data


def _load_crosswalk(path: Path) -> dict:
    """``{layer: {nm id: Link}}``. A file from before layers holds ``locations`` only."""
    from ..mtp.crosswalk import Link

    d = json.loads(path.read_text())
    layers = d.get("layers") or {"locations": d["links"]}
    return {layer: {int(k): Link(int(k), v["name"], v["status"],
                                       [tuple(s) for s in v["shares"]], v.get("covered", 0.0))
                    for k, v in links.items()}
            for layer, links in layers.items()}


def cmd_crosswalk(args) -> int:
    out = Path(args.out) if args.out else _workdir(args) / f"crosswalk-z{args.zoom}.json"
    data = build_crosswalk(args.zoom, out)
    for layer, links in data["layers"].items():
        counts: dict[str, int] = {}
        for v in links.values():
            counts[v["status"]] = counts.get(v["status"], 0) + 1
        print(f"  {layer}: {counts}")
    print(f"{_shown(out)}: {len(data['layers']['locations'])} NomadMania regions")
    return 0


# -- plan / apply --------------------------------------------------------------


# Lists a plan may check, and where each one's claims come from. TCC and ISO entries are
# not here: MTP derives them from its regions and does not store one sent by itself.
REGION_LISTS = ("locations", "uncountries")
SERIES_LISTS = {"whss": 22, "capitalCities": 1}  # MTP list: NomadMania series id
# Under this share of a NomadMania region covered by MTP's map, the plan says so: the rest is
# sea as a rule, but land MTP has no polygon for looks the same.
THIN_COVER = 0.25
PLAN_LISTS = frozenset(REGION_LISTS) | frozenset(SERIES_LISTS)


def _name(item: dict) -> str:
    return item.get("location_name") or item.get("title") or "?"


def _also(pairs: list[str] | None, kind: str) -> dict[int, int]:
    """``--also 501=672`` as ``{501: 672}``: a NomadMania tick, and the MTP entry the owner
    says it is."""
    out: dict[int, int] = {}
    for pair in pairs or []:
        if kind not in SERIES_LISTS:
            raise WanderfillError(f"--also is for {' and '.join(SERIES_LISTS)}")
        try:
            nm_id, mtp_id = (int(x) for x in pair.split("="))
        except ValueError:
            raise WanderfillError(f"--also {pair}: write NOMADMANIA_ID=MTP_ID") from None
        out[nm_id] = mtp_id
    return out


def cmd_plan(args) -> int:
    """NomadMania is read live, like every plan's basis: never from an export or a cache."""
    from ..api.client import series_ticks
    from ..mtp.crosswalk import implied
    from ..mtp.series import match, mtp_items

    wanted = [args.list]
    regions = [x for x in wanted if x in REGION_LISTS]
    also = _also(args.also, args.list)
    if regions and not args.crosswalk:
        raise WanderfillError("region lists need --crosswalk (`wanderfill mtp crosswalk`)")
    layers = _load_crosswalk(Path(args.crosswalk)) if regions else {}
    if gone := [k for k in regions if k not in layers]:
        raise WanderfillError(f"{_shown(args.crosswalk)} has no {gone[0]}; build it again")
    nm = common._client(args)
    nm_account = nm.account_id()
    m = _mtp(args)
    me = m.whoami()
    lists = m.checklists()
    ops: list[dict] = []
    report: dict[str, object] = {}

    if regions:
        visited = sorted(nm.visited_region_ids(strict=True))
        for kind in regions:
            follows, open_ = implied(layers[kind], visited)
            cat = m.catalogue(kind)
            have = set(lists.get(kind, []))
            new = [{"list": kind, "id": mid, "name": _name(cat.get(mid, {})),
                    "because_nm": sorted(because),
                    "covered": max(layers[kind][i].covered for i in because)}
                   for mid, because in sorted(follows.items()) if mid not in have and mid in cat]
            ops += new
            report[kind] = {"implied": len(follows), "already": len(follows.keys() & have),
                            "to_check": len(new), "open": len(open_)}
            print(f"{kind}: {len(visited)} NomadMania regions imply {len(follows)}; already "
                  f"{len(follows.keys() & have)}, to check {len(new)}; {len(open_)} regions open")

    for kind in (x for x in wanted if x in SERIES_LISTS):
        data = nm.series(SERIES_LISTS[kind])
        ticked = series_ticks(f"V2/ series {SERIES_LISTS[kind]}", data)
        items = [it for it in (data.get("items2") or data.get("items1") or [])
                 if int(it["id"]) in ticked]
        cat = mtp_items(kind, m.catalogue(kind))
        found, rest = match(items, cat)
        byhand = set(also.values())
        if unknown := byhand - cat.keys():
            raise WanderfillError(f"--also: MTP has no {kind} {sorted(unknown)}")
        if unticked := also.keys() - ticked:
            raise WanderfillError(f"--also: {sorted(unticked)} not ticked on NomadMania")
        found.update(also)
        rest = [x for x in rest if x["nm"] not in also]
        have = set(lists.get(kind, []))
        by_mtp: dict[int, list[int]] = {}
        for nm_id, mid in found.items():
            by_mtp.setdefault(mid, []).append(nm_id)
        new = [{"list": kind, "id": mid, "name": _name(cat.get(mid, {})),
                "because_nm_series": SERIES_LISTS[kind], "because_nm": sorted(v),
                **({"by_owner": True} if mid in byhand else {})}
               for mid, v in sorted(by_mtp.items()) if mid not in have and mid in cat]
        ops += new
        names = {int(it["id"]): it.get("name") for it in items}
        for o in new:  # matched without its accents, articles or brackets: show both
            theirs = [names[i] for i in o["because_nm"] if names[i] != o["name"]]
            if theirs:
                o["nm_name"] = " / ".join(theirs)
        report[kind] = {"ticked_on_nm": len(items), "matched": len(by_mtp), "by_owner": len(byhand),
                        "to_check": len(new), "unmatched": rest}
        print(f"{kind}: {len(items)} ticked on NomadMania, {len(by_mtp)} matched, "
              f"to check {len(new)}; {len(rest)} unmatched (in the plan's report)")

    if args.only:
        keep = set(args.only)
        ops = [o for o in ops if o["id"] in keep]
    if args.limit:
        ops = ops[: args.limit]
    plan = {"kind": PLAN_KIND, "account": me["user_id"], "nm_account": nm_account,
            "made": _now(),
            "base_state": _state_hash(lists), "ops": ops, "ops_hash": _ops_hash(ops),
            "report": report}
    path = Path(args.plan or (_workdir(args) / f"plan-mtp-{plan['made']}.json"))
    _write_new(path, json.dumps(plan, indent=1, ensure_ascii=False) + "\n")
    for o in ops[:40]:
        differs = f"  (NomadMania: {o['nm_name']})" if o.get("nm_name") else ""
        if o.get("covered", 1.0) < THIN_COVER:
            differs += f"  (MTP's map covers only {o['covered']:.0%} of the NomadMania region)"
        print(f"  + {o['list']:<13} {o['id']:>5}  {o['name']}{differs}")
    if len(ops) > 40:
        print(f"  ... and {len(ops) - 40} more")
    print(f"{_shown(path)}: {len(ops)} checks for MTP account {me['user_id']}. Nothing was sent.")
    return 0


# "sent" is open. "not_applied" is written by the owner, by hand, and is the one that lets a
# write be sent again beside "refused", which is MTP's own no.
STATUSES = ("sent", "answered", "refused", "verified", "not_applied")


def _journal(workdir: Path, account: int) -> Path:
    return workdir / f"journal-mtp-{account}.ndjson"


def _last_entries(journal: Path) -> dict[str, dict]:
    """The last entry of every key in the journal."""
    if not journal.exists():
        return {}
    state: dict[str, dict] = {}
    for n, line in enumerate(journal.read_text().splitlines(), 1):
        try:
            e = json.loads(line)
        except ValueError:
            e = None
        if not (isinstance(e, dict) and e.get("status") in STATUSES
                and re.fullmatch(r"[^:]+:\w+:\d+", str(e.get("key")))):
            raise WanderfillError(f"{_shown(journal)} line {n} cannot be read; repair it by hand "
                                  "after reading MTP back. Nothing was sent.") from None
        state[e["key"]] = e
    return state


def _answered_not_there(state: dict[str, dict], lists: dict[str, list[int]]) -> set[tuple]:
    """``(list, id)`` that MTP answered, or that was there once, and that is not there now.

    It is not sent again, by this plan or another: a check that MTP does show later was
    stored, and a repeated one counts as one more public check-in. One that was there and is
    gone was taken off, and that is the owner's to undo.
    """
    out = set()
    for key, e in state.items():
        _, kind, ident = key.rsplit(":", 2)
        if e["status"] in ("answered", "verified") and int(ident) not in lists.get(kind, []):
            out.add((kind, int(ident)))
    return out


def _still_follows(args, plan: dict) -> None:
    """The plan's reasons, read on NomadMania again: a region or a tick taken off since the
    plan was made must not be carried over. Raises, and nothing has been sent."""
    from ..api.client import series_ticks

    if plan.get("nm_account") is None:
        raise PlanInvalid("the plan does not name its NomadMania account; make a new plan")
    nm = common._client(args)
    if (account := nm.account_id()) != plan["nm_account"]:
        raise AccountMismatch(f"plan is from NomadMania account {plan['nm_account']}, "
                              f"the token is of {account}")
    now: dict[object, set[int]] = {}
    for o in plan["ops"]:
        sid = SERIES_LISTS.get(o["list"])
        if sid not in now:
            now[sid] = (nm.visited_region_ids(strict=True) if sid is None
                        else series_ticks(f"V2/ series {sid}", nm.series(sid)))
        because = set(o.get("because_nm") or [])
        if not because and not o.get("by_owner"):
            raise PlanInvalid(f"{o['list']} {o['id']} gives no reason; make a new plan")
        if because - now[sid]:
            raise DriftError(f"{o['list']} {o['id']} followed from {sorted(because - now[sid])}, "
                             "no longer marked on NomadMania; make a new plan")


def _append(journal: Path, entry: dict) -> None:
    fd = os.open(journal, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
    with os.fdopen(fd, "a") as f:
        f.write(json.dumps(entry) + "\n")
        f.flush()
        os.fsync(f.fileno())


def cmd_apply(args) -> int:
    from ..plan.apply import account_lock

    plan = json.loads(Path(args.plan_file).read_text())
    if plan.get("kind") != PLAN_KIND:
        raise PlanInvalid(f"{_shown(args.plan_file)} is not an MTP check plan")
    ops = plan["ops"]
    for o in ops:
        if o.get("list") not in PLAN_LISTS or type(o.get("id")) is not int or o["id"] <= 0:
            raise PlanInvalid(f"op {o!r}: only checks of {sorted(PLAN_LISTS)} are plan ops")
    if plan.get("ops_hash") != _ops_hash(ops):
        raise PlanInvalid("the plan's ops are not the ones that were computed; make a new plan")
    m = _mtp(args)
    me = m.whoami()
    if me["user_id"] != plan["account"]:
        raise AccountMismatch(f"plan is for MTP account {plan['account']}, "
                              f"the session is {me['user_id']}")
    workdir = _workdir(args)
    # The default folder is locked and its journal read whatever --workdir says.
    default = Path(DEFAULT_WORKDIR) / "mtp"
    dirs = [workdir] + ([default] if default.exists() and not default.samefile(workdir) else [])
    with account_lock(dirs, me["user_id"]):
        return _apply_locked(args, plan, m, me, dirs)


def _apply_locked(args, plan: dict, m, me: dict, dirs: list[Path]) -> int:
    workdir = dirs[0]
    ops = plan["ops"]
    lists = m.checklists()
    if _state_hash(lists) != plan["base_state"] and not args.allow_drift:
        raise DriftError("MTP lists changed since the plan was made; make a new plan")
    journal = _journal(workdir, me["user_id"])
    state: dict[str, dict] = {}
    for d in dirs:
        entries = _last_entries(_journal(d, me["user_id"]))
        if open_ := [k for k, e in entries.items() if e["status"] == "sent"]:
            raise DriftError(
                f"{len(open_)} write(s) in {_shown(_journal(d, me['user_id']))} have no known "
                f"outcome: {', '.join(open_)}. Read MTP back. Then the account owner, and only "
                'they, appends one line for each: {"key": "<the key>", "status": "verified"} if '
                'it is there, or {"key": "<the key>", "status": "not_applied"} if it is not, and '
                "then a plan may send it again.")
        state |= entries
    _still_follows(args, plan)
    todo = [o for o in ops if o["id"] not in set(lists.get(o["list"], []))]
    unstored = _answered_not_there(state, lists)
    held = [o for o in todo if (o["list"], o["id"]) in unstored]
    todo = [o for o in todo if o not in held]
    for o in held:
        print(f"  not sent: {o['list']} {o['id']} {o['name']}: it was sent before, MTP "
              "answered, and it is not there now. Look on the site.")
    print(f"{len(todo)} MTP item(s) to check, one request each, ~1.5 s apart:")
    for o in todo:
        print(f"  + {o['list']:<13} {o['id']:>5}  {o['name']}")
    if any(o["list"] == "locations" for o in todo):
        print("MTP itself also marks the UN country, TCC and ISO entries of each region.")
    if any(o["list"] == "whss" for o in todo):
        print("MTP may also mark sites related to a World Heritage Site.")
    if not args.confirm:
        print("dry run: nothing was sent. Add --confirm to send.")
        return 0

    before = workdir / f"snapshot-mtp-{_now()}.json"
    _write_private(before, json.dumps({"account": me["user_id"], "lists": lists}, indent=1) + "\n")
    print(f"the lists as they are now: {_shown(before)}")
    sent: list[tuple[str, int]] = []
    answers: dict[str, object] = {}
    stopped = False
    for o in todo:
        key = f"{plan['made']}:{o['list']}:{o['id']}"
        _append(journal, {"key": key, "status": "sent", "op": o, "at": _now()})
        try:
            answer = m.check(o["list"], [o["id"]])
        except (Exception, KeyboardInterrupt) as exc:
            from ..api.errors import TransportError
            if isinstance(exc, TransportError):
                _append(journal, {"key": key, "status": "refused", "error": str(exc)[:300]})
            print(f"stopped at {o['id']}: {exc or type(exc).__name__}", file=sys.stderr)
            stopped = True
            break
        sent.append((o["list"], o["id"]))
        answers[f"{o['list']}:{o['id']}"] = answer
        _append(journal, {"key": key, "status": "answered", "answer": answer})
        print(f"  sent {o['list']} {o['id']}", flush=True)

    try:
        after = m.checklists()
    except (Exception, KeyboardInterrupt) as exc:
        vpath = workdir / f"verify-mtp-{_now()}.json"
        _write_private(vpath, json.dumps({
            "plan": str(args.plan_file), "account": me["user_id"], "at": _now(), "sent": sent,
            "unread": str(exc) or type(exc).__name__, "answers": answers}, indent=1) + "\n")
        print(f"sent {len(sent)}, and the lists could not be read back: nothing is proven. "
              f"{_shown(vpath)}", file=sys.stderr)
        return 2
    landed = [(k, i) for k, i in sent if i in set(after.get(k, []))]
    missing = [(k, i) for k, i in sent if i not in set(after.get(k, []))]
    gained = {k: sorted(set(after.get(k, [])) - set(lists.get(k, [])))
              for k in after if set(after.get(k, [])) != set(lists.get(k, []))}
    lost = {k: sorted(set(lists.get(k, [])) - set(after.get(k, [])))
            for k in lists if set(lists.get(k, [])) - set(after.get(k, []))}
    verify = {"plan": str(args.plan_file), "account": me["user_id"], "at": _now(),
              "sent": sent, "landed": landed, "not_landed": missing,
              "gained": gained, "lost": lost, "answers": answers}
    vpath = workdir / f"verify-mtp-{verify['at']}.json"
    _write_private(vpath, json.dumps(verify, indent=1) + "\n")
    for k, i in landed:
        _append(journal, {"key": f"{plan['made']}:{k}:{i}", "status": "verified"})
    print(f"sent {len(sent)}, read back {len(landed)}; not there: {missing or 'none'}")
    print(f"lists that grew: { {k: len(v) for k, v in gained.items()} }"
          f"{'; LOST: ' + json.dumps(lost) if lost else ''}")
    print(f"{_shown(vpath)}")
    print(m.traffic.summary(), file=sys.stderr)
    return 0 if not (missing or lost or stopped or held) else 2


def add_mtp(sub) -> None:
    p = sub.add_parser("mtp", help="Most Traveled People: read, crosswalk from NM, check regions")
    s = p.add_subparsers(dest="mtp_command", required=True)
    for name, fn, h in (("whoami", cmd_whoami, "which MTP account the session is"),):
        s.add_parser(name, help=h).set_defaults(func=fn)
    e = s.add_parser("export", help="the profile's lists as MTP has them")
    e.add_argument("--out")
    e.set_defaults(func=cmd_export)
    r = s.add_parser("resolve", help="coordinates to MTP ids (reads public map tiles)")
    r.add_argument("lat", type=float)
    r.add_argument("lon", type=float)
    r.add_argument("--zoom", type=int, default=10)
    r.set_defaults(func=cmd_resolve)
    c = s.add_parser("crosswalk", help="NomadMania regions over MTP regions, by polygon")
    c.add_argument("--zoom", type=int, default=7)
    c.add_argument("--out")
    c.add_argument("--workdir")
    c.set_defaults(func=cmd_crosswalk)
    pl = s.add_parser("plan", help="MTP checks that follow from the NomadMania profile")
    pl.add_argument("--list", default="locations", choices=sorted(PLAN_LISTS),
                    help="which MTP list to plan: one plan, and one approval, for each")
    pl.add_argument("--crosswalk", help="`wanderfill mtp crosswalk` file (region lists)")
    pl.add_argument("--also", nargs="+", metavar="NM_ID=MTP_ID",
                    help="a tick with another name on MTP, matched by the owner")
    pl.add_argument("--only", type=int, nargs="+", help="keep only these MTP ids")
    pl.add_argument("--limit", type=int, help="keep the first N ops")
    pl.add_argument("--plan", help="where to write the plan")
    pl.add_argument("--workdir")
    pl.set_defaults(func=cmd_plan)
    a = s.add_parser("apply", help="check a plan's MTP regions; dry run without --confirm")
    a.add_argument("plan_file")
    a.add_argument("--confirm", action="store_true")
    a.add_argument("--allow-drift", action="store_true",
                   help="apply although MTP changed since planning (ids already there are skipped)")
    a.add_argument("--workdir")
    a.set_defaults(func=cmd_apply)

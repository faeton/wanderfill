"""MTP client, resolver and crosswalk. No network, no session."""

import json

import pytest

from wanderfill.api.errors import AuthError, TransportError, UnknownWriteOutcome
from wanderfill.mtp import client as mc
from wanderfill.mtp.crosswalk import crosswalk, implied


def box(x0, y0, x1, y1):
    from shapely.geometry import box as b

    return b(x0, y0, x1, y1)


# -- crosswalk ------------------------------------------------------------------


def test_region_inside_one_mtp_region_follows():
    links = crosswalk([(1, "A", box(0, 0, 1, 1))], [(10, box(-1, -1, 2, 2)), (11, box(2, 2, 3, 3))])
    assert links[1].status == "inside" and links[1].mtp == 10


def test_straddling_region_is_split_and_implies_nothing():
    links = crosswalk([(1, "A", box(0, 0, 2, 1))], [(10, box(0, 0, 1, 1)), (11, box(1, 0, 2, 1))])
    assert links[1].status == "split"
    assert links[1].mtp is None
    assert {m for m, _ in links[1].shares} == {10, 11}
    follows, open_ = implied(links, [1])
    assert follows == {} and [x.nm_region for x in open_] == [1]


def test_border_sliver_does_not_split():
    # 1% of the region over the line: drawing noise, not a second region.
    links = crosswalk([(1, "A", box(0, 0, 1, 1))],
                      [(10, box(0, 0, 0.99, 1)), (11, box(0.99, 0, 2, 1))])
    assert links[1].status == "inside" and links[1].mtp == 10
    assert [m for m, _ in links[1].shares] == [10]


def test_region_over_no_polygon_is_unmatched():
    links = crosswalk([(1, "Sea", box(5, 5, 6, 6))], [(10, box(0, 0, 1, 1))])
    assert links[1].status == "unmatched"
    follows, open_ = implied(links, [1, 999])
    assert follows == {} and {x.nm_region for x in open_} == {1, 999}


def test_two_nm_regions_inside_one_mtp_region_both_cited():
    links = crosswalk([(1, "A", box(0, 0, 1, 1)), (2, "B", box(1, 0, 2, 1))],
                      [(10, box(0, 0, 2, 1))])
    follows, _ = implied(links, [1, 2])
    assert follows == {10: [1, 2]}


# -- client ---------------------------------------------------------------------


def test_session_required():
    with pytest.raises(AuthError):
        mc.Mtp("")


def test_uncheck_refuses_cascading_lists():
    m = mc.Mtp("x" * 40)
    for kind in mc.CASCADING:
        with pytest.raises(ValueError):
            m.uncheck_one(kind, 1)


def test_check_batch_bounds():
    m = mc.Mtp("x" * 40)
    with pytest.raises(ValueError):
        m.check("locations", [])
    with pytest.raises(ValueError):
        m.check("locations", list(range(mc.MAX_BATCH + 1)))
    with pytest.raises(ValueError):
        m.check("nonsense", [1])


class _Resp:
    def __init__(self, body: bytes):
        self.body = body

    def read(self):
        return self.body

    def __enter__(self):
        return self

    def __exit__(self, *a):
        return False


def test_write_gets_one_attempt_and_unknown_outcome(monkeypatch):
    calls = []

    def boom(req, timeout):
        calls.append(req.get_method())
        raise OSError("reset")

    monkeypatch.setattr(mc, "_open", boom)
    m = mc.Mtp("x" * 40)
    m.limiter.min_interval = 0
    with pytest.raises(UnknownWriteOutcome):
        m.check("locations", [1])
    assert calls == ["POST"]


def test_write_answer_not_json_is_unknown(monkeypatch):
    monkeypatch.setattr(mc, "_open", lambda req, timeout: _Resp(b"<html>portal</html>"))
    m = mc.Mtp("x" * 40)
    m.limiter.min_interval = 0
    with pytest.raises(UnknownWriteOutcome):
        m.check("locations", [1])


def test_session_travels_only_in_cookie_and_request_shape(monkeypatch):
    seen = {}

    def fake(req, timeout):
        seen["url"], seen["method"] = req.full_url, req.get_method()
        seen["cookie"] = req.get_header("Cookie")
        return _Resp(json.dumps({"data": {"method": "checkIn", "type": "locations",
                                          "ids": [5, 6]}}).encode())

    monkeypatch.setattr(mc, "_open", fake)
    m = mc.Mtp("s" * 40)
    m.limiter.min_interval = 0
    m.check("locations", [5, 6])
    assert seen["method"] == "POST"
    assert seen["url"] == "https://mtp.travel/bff/userChecklists/locations?id=5%2C6&type=locations"
    assert seen["cookie"] == f"{mc.COOKIE}={'s' * 40}"
    assert "s" * 40 not in repr(m)


@pytest.mark.parametrize("change", [{"whss": None}, {"locations": ["x"]}])
def test_a_partial_profile_is_not_read_as_an_empty_list(monkeypatch, change):
    from wanderfill.api.errors import UnreadableAnswer

    whole = {k: [1] for k in mc.PLACE_LISTS}
    for data, ok in ((whole, True), (whole | change, False)):
        body = json.dumps({"data": data}).encode()
        monkeypatch.setattr(mc, "_open", lambda req, timeout, body=body: _Resp(body))
        if ok:
            assert mc.Mtp("x" * 40).checklists()["whss"] == [1]
        else:
            with pytest.raises(UnreadableAnswer):
                mc.Mtp("x" * 40).checklists()


def test_checklists_strict(monkeypatch):
    from wanderfill.api.errors import UnreadableAnswer

    monkeypatch.setattr(mc, "_open", lambda req, timeout: _Resp(b'{"data": {}}'))
    with pytest.raises(UnreadableAnswer):
        mc.Mtp("x" * 40).checklists()


def test_sea_in_a_coastal_region_does_not_split_it():
    # Half the NomadMania region is sea: no MTP polygon there. All its land is one region.
    links = crosswalk([(1, "Island", box(0, 0, 2, 1))], [(10, box(0, 0, 1, 1))])
    assert links[1].status == "inside" and links[1].mtp == 10
    assert links[1].covered == 0.5


def test_region_barely_touched_by_land_is_unmatched():
    links = crosswalk([(1, "Sea", box(0, 0, 10, 10))], [(10, box(9.9, 9.9, 10, 10))])
    assert links[1].status == "unmatched" and links[1].mtp is None


@pytest.mark.parametrize("body", [
    b"", b"null", b'{"error": "no"}',
    b'{"data": {"method": "checkOut", "type": "locations", "ids": [1]}}',
    b'{"data": {"method": "checkIn", "type": "locations", "ids": [2]}}',
    b'{"data": {"method": "checkIn", "type": "whss", "ids": [1]}}'])
def test_only_a_check_in_of_the_id_is_an_answer(monkeypatch, body):
    monkeypatch.setattr(mc, "_open", lambda req, timeout: _Resp(body))
    m = mc.Mtp("x" * 40)
    m.limiter.min_interval = 0
    with pytest.raises(UnknownWriteOutcome):
        m.check("locations", [1])


@pytest.mark.parametrize("code, kind", [(302, UnknownWriteOutcome), (422, TransportError)])
def test_a_redirected_write_is_unknown_and_an_error_never_shows_the_session(
        monkeypatch, code, kind):
    import io
    import urllib.error

    secret = "s3cret%2Bvalue-of-the-cookie"

    def refuse(req, timeout):
        raise urllib.error.HTTPError(req.full_url, code, "x", {}, io.BytesIO(
            f"echo {secret} s3cret+value-of-the-cookie".encode()))

    monkeypatch.setattr(mc, "_open", refuse)
    m = mc.Mtp(secret)
    m.limiter.min_interval = 0
    with pytest.raises(kind) as e:
        m.check("locations", [1])
    assert "s3cret" not in str(e.value)


def test_names_in_another_script_are_not_all_the_same_name():
    from wanderfill.mtp.series import match

    found, rest = match([{"id": 1, "name": "北京"}, {"id": 2, "name": "()"}],
                        {9: {"title": "東京"}, 8: {"title": "(x)"}})
    assert found == {} and [r["nm"] for r in rest] == [1, 2]


# -- the commands ----------------------------------------------------------------


class FakeMtp:
    """An MTP that keeps its lists, and can fail one id."""

    def __init__(self, lists=None, *, fails=None, ignores=()):
        from wanderfill.api.transport import Traffic

        self.lists = {"locations": [], "uncountries": [], "tccs": [], "unps": [],
                      "whss": [], "capitalCities": [], **(lists or {})}
        self.fails, self.ignores = fails or {}, set(ignores)
        self.sent = []
        self.traffic = Traffic()

    def whoami(self):
        return {"user_id": 5, "name": "A B", "expires": None}

    def checklists(self):
        return {k: sorted(v) for k, v in self.lists.items()}

    def catalogue(self, code):
        return {"locations": {10: {"location_name": "Ten"}, 11: {"location_name": "Eleven"}},
                "uncountries": {90: {"title": "Land"}},
                "whss": {1: {"title": "Old Town of Aldmoor", "parent_id": None},
                         2: {"title": "Bay and Archipelago", "parent_id": None},
                         3: {"title": "Old Town of Aldmoor", "parent_id": 1}}}[code]

    def check(self, kind, ids):
        self.sent.append((kind, ids))
        if exc := self.fails.get(ids[0]):
            raise exc
        if ids[0] not in self.ignores:
            self.lists[kind] = [*self.lists[kind], *ids]
        return {"data": {"method": "checkIn"}}


class FakeNm:
    visited = frozenset({1, 2})

    def account_id(self):
        return 7

    def visited_region_ids(self, *, strict=False):
        assert strict, "a reply without its list must not read as an empty profile"
        return set(self.visited)

    def series(self, sid):
        assert sid == 22
        return {"visited": [501, "502"], "items2": [
            {"id": 501, "name": "The Old Town of Aldmoor"}, {"id": 502, "name": "Bay"},
            {"id": 503, "name": "Never Ticked"}]}


@pytest.fixture
def world(monkeypatch, tmp_path):
    from wanderfill.cli import common, mtp

    monkeypatch.chdir(tmp_path)
    links = {"1": {"name": "A", "status": "inside", "shares": [[10, 1.0]], "covered": 1.0},
             "2": {"name": "B", "status": "split", "shares": [[10, 0.5], [11, 0.5]],
                   "covered": 1.0}}
    (tmp_path / "cw.json").write_text(json.dumps({"layers": {"locations": links}}))
    fake = FakeMtp()
    monkeypatch.setattr(mtp, "DEFAULT_WORKDIR", tmp_path / "default")
    monkeypatch.setattr(mtp, "_mtp", lambda args: fake)
    monkeypatch.setattr(common, "_client", lambda args, **kw: FakeNm())
    return fake


def cli(*argv):
    from wanderfill.cli import main

    return main.main(["mtp", *map(str, argv)])


def planned(*argv):
    assert cli("plan", "--plan", "p.json", *argv) == 0
    return json.loads(open("p.json").read())


REGIONS = ("--list", "locations", "--crosswalk", "cw.json")


def test_a_plan_reads_nomadmania_live_and_leaves_a_split_region_open(world):
    plan = planned(*REGIONS)
    assert [(o["list"], o["id"], o["because_nm"]) for o in plan["ops"]] == [("locations", 10, [1])]
    assert plan["report"]["locations"]["open"] == 1
    assert (plan["account"], plan["nm_account"]) == (5, 7)
    assert world.sent == []


def test_series_match_by_exact_name_and_the_rest_is_the_owners(world):
    plan = planned("--list", "whss")
    assert [o["id"] for o in plan["ops"]] == [1], "the site, not its component, and no near name"
    assert [r["nm"] for r in plan["report"]["whss"]["unmatched"]] == [502]
    plan = json.loads(open("p.json").read())
    assert cli("plan", "--list", "whss", "--also", "502=2", "--plan", "q.json") == 0
    ops = json.loads(open("q.json").read())["ops"]
    assert [(o["id"], o.get("by_owner", False)) for o in ops] == [(1, False), (2, True)]


@pytest.mark.parametrize("also", ["502=99", "502", "x=2", "503=2"])
def test_an_id_matched_by_hand_that_cannot_be_used_is_refused_not_dropped(world, also, capsys):
    assert cli("plan", "--list", "whss", "--also", also, "--plan", "p.json") != 0
    assert "--also" in capsys.readouterr().err


def test_lists_mtp_derives_are_not_planned(world):
    for derived in ("tccs", "unps"):
        with pytest.raises(SystemExit):
            cli("plan", "--list", derived)


def test_apply_sends_nothing_without_confirm_then_reads_back(world, tmp_path):
    planned(*REGIONS)
    assert cli("apply", "p.json", "--workdir", tmp_path) == 0 and world.sent == []
    assert cli("apply", "p.json", "--workdir", tmp_path, "--confirm") == 0
    assert world.sent == [("locations", [10])]
    (snapshot,) = (tmp_path / "mtp").glob("snapshot-mtp-*.json")
    assert json.loads(snapshot.read_text())["lists"]["locations"] == [], "the lists before"
    (verify,) = (tmp_path / "mtp").glob("verify-mtp-*.json")
    assert json.loads(verify.read_text())["landed"] == [["locations", 10]]


def test_an_unknown_outcome_stops_the_run_and_blocks_the_next(world, tmp_path, capsys):
    """Also with ``--workdir`` naming the ``mtp`` folder itself: that used to open a second
    journal in ``mtp/mtp``, which did not see what was open in the first."""
    planned(*REGIONS)
    world.fails = {10: UnknownWriteOutcome("lost")}
    assert cli("apply", "p.json", "--workdir", tmp_path, "--confirm") == 2
    world.fails = {}
    for workdir in (tmp_path, tmp_path / "mtp"):
        assert cli("apply", "p.json", "--workdir", workdir, "--confirm") != 0
        assert "no known outcome" in capsys.readouterr().err
    assert len(world.sent) == 1 and not (tmp_path / "mtp" / "mtp").exists()


def test_an_answer_that_did_not_land_is_said(world, tmp_path, capsys):
    planned(*REGIONS)
    world.ignores = {10}
    assert cli("apply", "p.json", "--workdir", tmp_path, "--confirm") == 2
    assert "not there: [('locations', 10)]" in capsys.readouterr().out
    # A lagging list or a check that was not stored: a repeat is one more public check-in.
    assert cli("apply", "p.json", "--workdir", tmp_path, "--confirm") == 2
    assert "not sent: locations 10" in capsys.readouterr().out and len(world.sent) == 1


def test_a_region_no_longer_marked_on_nomadmania_is_not_carried_over(world, tmp_path, monkeypatch,
                                                                     capsys):
    planned(*REGIONS)
    monkeypatch.setattr(FakeNm, "visited", frozenset({2}))
    assert cli("apply", "p.json", "--workdir", tmp_path, "--confirm") != 0
    assert "no longer marked on NomadMania" in capsys.readouterr().err and world.sent == []


def test_apply_refuses_drift_another_account_and_a_second_run(world, tmp_path, capsys):
    from wanderfill.plan.apply import account_lock

    plan = planned(*REGIONS)
    (tmp_path / "mtp").mkdir()
    with account_lock([tmp_path / "mtp"], 5):
        assert cli("apply", "p.json", "--workdir", tmp_path, "--confirm") != 0
    assert "another run is writing" in capsys.readouterr().err
    world.lists["locations"] = [11]
    assert cli("apply", "p.json", "--workdir", tmp_path, "--confirm") != 0
    (tmp_path / "other.json").write_text(json.dumps(plan | {"account": 6}))
    assert cli("apply", "other.json", "--workdir", tmp_path, "--confirm") != 0
    (tmp_path / "bad.json").write_text(json.dumps(
        plan | {"ops": [{"list": "tccs", "id": 1, "name": "x"}]}))
    assert cli("apply", "bad.json", "--workdir", tmp_path, "--confirm") != 0
    assert world.sent == []


def test_the_default_folders_journal_blocks_another_workdir(world, tmp_path):
    planned(*REGIONS)
    world.fails = {10: UnknownWriteOutcome("lost")}
    assert cli("apply", "p.json", "--confirm") == 2
    assert cli("apply", "p.json", "--workdir", tmp_path / "other", "--confirm") != 0
    assert len(world.sent) == 1


def test_ctrl_c_leaves_the_entry_open_and_the_owners_line_closes_it(world, tmp_path, capsys):
    planned(*REGIONS)
    world.fails = {10: KeyboardInterrupt()}
    run = ("apply", "p.json", "--workdir", tmp_path, "--confirm")
    assert cli(*run) == 2 and list((tmp_path / "mtp").glob("verify-mtp-*.json"))
    world.fails = {}
    journal = tmp_path / "mtp" / "journal-mtp-5.ndjson"
    key = json.loads(journal.read_text().splitlines()[-1])["key"]
    good = journal.read_text()
    journal.write_text(good + json.dumps({"key": key, "phase": "done"}) + "\n")
    assert cli(*run) != 0 and "cannot be read" in capsys.readouterr().err
    journal.write_text(good + json.dumps({"key": key, "status": "not_applied"}) + "\n")
    assert cli(*run) == 0 and len(world.sent) == 2


def test_a_read_back_that_fails_is_written_down_as_no_proof(world, tmp_path, monkeypatch):
    planned(*REGIONS)
    lists = [world.checklists()]
    monkeypatch.setattr(world, "checklists", lambda: lists.pop())
    assert cli("apply", "p.json", "--workdir", tmp_path, "--confirm") == 2
    (verify,) = (tmp_path / "mtp").glob("verify-mtp-*.json")
    got = json.loads(verify.read_text())
    assert got["sent"] == [["locations", 10]] and "unread" in got and "landed" not in got


def test_an_edited_plan_is_refused(world, tmp_path):
    plan = planned(*REGIONS)
    plan["ops"][0]["id"] = 11
    (tmp_path / "p.json").write_text(json.dumps(plan))
    assert cli("apply", "p.json", "--workdir", tmp_path, "--confirm") != 0 and world.sent == []

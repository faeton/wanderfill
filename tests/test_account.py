"""whoami, export and state: what they ask the server, and what they print.

No network and no token: ``common._client`` is replaced by a client over ``FakeTransport``.
With ``--record-conformance`` each run of ``cli.main`` here is also a fixture (``cli``) that
the Swift command line is held to: the same requests, stdout, stderr, status and file.
"""

from __future__ import annotations

import json

import pytest
from test_quirks import FakeTransport

from wanderfill.api.client import NomadMania
from wanderfill.cli import common
from wanderfill.cli import main as cli

VISITS = "quickEnter/get-visits-to-region"


def row(vid, y1=None, m1=None, d1=None, y2=None, m2=None, d2=None, quality=3, trip=None):
    return {"id": vid, "quality": quality, "trip_id": trip, "year_from": y1, "month_from": m1,
            "day_from": d1, "year_to": y2, "month_to": m2, "day_to": d2}


PROFILE = {
    "user/status-quick": {"result": "OK", "status": 1, "admin": 0, "uid": 5, "messages": 2},
    "regions/get-regions-list-2": {"data": {"181": {"name": "Iceland"},
                                            "570": {"name": "Côte d’Ivoire – Abidjan"},
                                            "7": {"name": "Nukuʻalofa"}}},
    "maps/get-visited-regions-ids-simple": {"ids": [570, 181]},
    "maps/get-visited-dare-ids-simple": {"ids": [1142, 3]},
    "slow/get-slow-app": {"slow": [
        {"country": "Iceland", "flag": "is", "country_id": 1, "visited": 1, "yes": 0},
        {"country": "Côte d’Ivoire", "flag": "ci", "country_id": 2, "visited": 1, "yes": 8},
        {"country": "Tonga", "flag": "to", "country_id": 3, "visited": 0, "yes": 41}]},
    VISITS: {"data": [row(1, 2015, 3, 4, 2016, 11, 20, quality=5),
                      row(2, 2013, None, None, 2013, None, None, trip=78),
                      row(3, quality=1)]},
}


def run(monkeypatch, capsys, replies, *argv):
    t = FakeTransport(replies)
    monkeypatch.setattr(common, "_client", lambda args, **kw: NomadMania("fake", transport=t))
    status = cli.main(list(argv))
    out = capsys.readouterr()
    return status, out.out, out.err, t


# -- whoami ---------------------------------------------------------------------------------


def test_whoami_prints_the_account_as_status_quick_has_it(monkeypatch, capsys):
    """``status`` has no account id at all: the id is the whole question."""
    status, out, _, t = run(monkeypatch, capsys, PROFILE, "whoami")
    assert status == 0
    assert json.loads(out) == PROFILE["user/status-quick"]
    assert out.startswith('{\n "result": "OK",\n "status": 1,')
    assert [a for a, _ in t.sent] == ["user/status-quick"]


def test_whoami_with_a_refused_token_is_an_error_and_exit_two(monkeypatch, capsys):
    refused = {"user/status-quick": {"result": "ERROR", "result_description": "Unauthorised."}}
    status, out, err, _ = run(monkeypatch, capsys, refused, "whoami")
    assert (status, out) == (2, "")
    assert err == "error: user/status-quick: Unauthorised.\n"


def test_whoami_prints_no_more_than_two_thousand_characters(monkeypatch, capsys):
    """An answer is somebody else's text, and there is no saying how long it is."""
    long = {"user/status-quick": {"uid": 5, "note": "é" * 5000}}
    status, out, _, _ = run(monkeypatch, capsys, long, "whoami")
    assert status == 0 and len(out) == 2001 and out.endswith("é\n")


def test_whoami_takes_controls_out_of_an_error(monkeypatch, capsys):
    refused = {"user/status-quick": {"result": "ERROR",
                                     "result_description": "no\x1b[2J‮ such\ttoken"}}
    status, _, err, _ = run(monkeypatch, capsys, refused, "whoami")
    assert status == 2 and err == "error: user/status-quick: no[2J such token\n"


# -- export ---------------------------------------------------------------------------------


def test_export_is_the_profile_without_its_visits(monkeypatch, capsys):
    status, out, err, t = run(monkeypatch, capsys, PROFILE, "export")
    assert status == 0
    data = json.loads(out)
    assert list(data) == ["account", "regions_in_catalogue", "visited_regions", "visited_dare",
                          "countries"]
    assert (data["account"], data["regions_in_catalogue"]) == (5, 3)
    assert data["visited_regions"] == [181, 570] and data["visited_dare"] == [3, 1142]
    # The batch-computed field is renamed on the way out, so nobody takes it for live.
    assert data["countries"][1] == {"country": "Côte d’Ivoire", "flag": "ci", "country_id": 2,
                                    "visited": 1, "yes_stored": 8}
    assert "Côte d’Ivoire" in out, "names are written as they are spelled"
    assert err == "reading catalogue and profile state...\n"
    assert [a for a, _ in t.sent] == [
        "regions/get-regions-list-2", "maps/get-visited-regions-ids-simple",
        "user/status-quick", "maps/get-visited-dare-ids-simple", "slow/get-slow-app"]


def test_export_full_has_every_visit_trip_owned_and_undated_alike(monkeypatch, capsys):
    """Filtering to ``trip_id is None`` made fifty duplicates. A year only is a year, and a
    visit with no dates is still a visit."""
    status, out, err, t = run(monkeypatch, capsys, PROFILE, "export", "--full")
    assert status == 0
    visits = json.loads(out)["visits"]
    assert list(visits) == ["181", "570"]
    assert visits["181"] == [
        {"id": 1, "from": "2015-03-04", "to": "2016-11-20", "quality": 5, "trip_id": None},
        {"id": 2, "from": "2013", "to": "2013", "quality": 3, "trip_id": 78},
        {"id": 3, "from": None, "to": None, "quality": 1, "trip_id": None}]
    assert err == ("reading catalogue and profile state...\n"
                   "reading visits for 2 regions...\n")
    assert sorted(f["region"] for a, f in t.sent if a == VISITS) == [181, 570]


def test_export_writes_its_file_and_makes_the_directory(monkeypatch, capsys, tmp_path):
    """``workspace/`` is gitignored, so a fresh clone does not have it."""
    out_file = tmp_path / "workspace" / "profile.json"
    status, out, _, _ = run(monkeypatch, capsys, PROFILE, "export", "--full", "--out",
                            str(out_file))
    assert status == 0
    text = out_file.read_text(encoding="utf-8")
    assert json.loads(text)["visited_regions"] == [181, 570]
    assert out == f"wrote {out_file} ({len(text):,} bytes)\n"
    assert "," in out.split("(")[1], "a count in thousands has its comma"


def test_export_full_stops_on_a_region_whose_visits_were_not_read(monkeypatch, capsys):
    """A reply without its list is an error, never "no visits": an export is what the
    profile is compared with later."""
    replies = PROFILE | {VISITS: {"result": "OK"}}
    status, out, err, _ = run(monkeypatch, capsys, replies, "export", "--full")
    assert (status, out) == (2, "")
    assert err.endswith(f"error: {VISITS}: the answer has no 'data' list to check against: "
                        "{'result': 'OK'}\n")


@pytest.mark.parametrize("lost, action", [
    ("maps/get-visited-regions-ids-simple", "maps/get-visited-regions-ids-simple"),
    ("maps/get-visited-dare-ids-simple", "maps/get-visited-dare-ids-simple"),
])
@pytest.mark.parametrize("reply, shown", [
    ({"result": "OK"}, "the answer has no 'ids' list to check against: {'result': 'OK'}"),
    ({"ids": "none"}, "the answer has no 'ids' list to check against: {'ids': 'none'}"),
    ({"ids": [181, "Iceland"]}, "the list holds 'Iceland', which is not an id"),
])
def test_export_stops_on_a_list_that_was_not_read(monkeypatch, capsys, tmp_path, lost, action,
                                                  reply, shown):
    """A reply without its list was exported as a profile with nothing marked on it, and
    that file is what the profile is compared with when something later looks wrong."""
    out_file = tmp_path / "profile.json"
    status, out, err, _ = run(monkeypatch, capsys, PROFILE | {lost: reply}, "export", "--out",
                              str(out_file))
    assert (status, out) == (2, "")
    assert err.endswith(f"error: {action}: {shown}\n")
    assert not out_file.exists(), "and nothing is written"


def test_export_takes_ids_as_digits_too(monkeypatch, capsys):
    """One series answers its ids as strings; a list that does is read as numbers."""
    replies = PROFILE | {"maps/get-visited-regions-ids-simple": {"ids": ["570", 181, 181]}}
    status, out, _, _ = run(monkeypatch, capsys, replies, "export")
    assert status == 0 and json.loads(out)["visited_regions"] == [181, 570]


def test_export_of_an_empty_profile(monkeypatch, capsys):
    empty = {"user/status-quick": {"uid": 5}, "regions/get-regions-list-2": {"data": {}},
             "maps/get-visited-regions-ids-simple": {"ids": []},
             "maps/get-visited-dare-ids-simple": {"ids": []}, "slow/get-slow-app": {"slow": []}}
    status, out, _, t = run(monkeypatch, capsys, empty, "export", "--full")
    assert status == 0
    assert json.loads(out) == {"account": 5, "regions_in_catalogue": 0, "visited_regions": [],
                               "visited_dare": [], "countries": [], "visits": {}}
    assert VISITS not in [a for a, _ in t.sent]


# -- state ----------------------------------------------------------------------------------


def state_replies(**over):
    # Years typed here and not taken from today: a year far ahead is "this year or the
    # last" on any day the suite runs, so what is printed does not change with the date.
    return {
        "kye/get-kye": {"visited": [570, 571, 3], "max": 434, "regions": []},
        "quickEnter/get-regions": {"data": {
            "regions": [
                {"id": 181, "flag1": "is", "last_visited_in_year": 2999, "no_of_visits": 2},
                {"id": 570, "flag1": "ci", "last_visited_in_year": None, "no_of_visits": 1},
                {"id": 9, "flag1": "gl", "flag2": "dk", "last_visited_in_year": 2998}],
            "tcc": [{"id": 64, "name": "Akrotiri and Dhekelia", "visited": 1},
                    {"id": 12, "name": "Wake Island", "visited": 0},
                    {"id": 13, "name": "Ærø (made up)", "visited": 1}]}},
        "V2/": {"title": "World Capitals", "score": 54, "max": 211, "items2": [], "visited": []},
        "user/get-settings": {"date_of_birth": "1980-06-15"},
        "slow/get-slow-app": {"slow": [
            {"country": "Iceland", "flag": "is", "country_id": 1, "visited": 1, "yes": 0},
            {"country": "Côte d’Ivoire", "flag": "ci", "country_id": 2, "visited": 1, "yes": 3},
            {"country": "Denmark", "flag": "dk", "country_id": 4, "visited": 1, "yes": 5},
            {"country": "Tonga", "flag": "to", "country_id": 3, "visited": 0, "yes": 41}]},
    } | over


def test_state_shows_the_lists_nothing_derives(monkeypatch, capsys):
    status, out, _, t = run(monkeypatch, capsys, state_replies(), "state", "--series", "1")
    assert status == 0
    lines = out.splitlines()
    assert lines[0] == "KYE              3 / 434   (1%)"
    assert lines[1] == "TCC by hand      2 / 3   (the rest of TCC follows from regions)"
    assert lines[2:4] == ["                Akrotiri and Dhekelia", "                Ærø (made up)"]
    assert lines[4] == "series 1        54 / 211   World Capitals"
    assert lines[5:7] == ["", "countries, by the server's stored YES and by recomputing the rule:"]
    assert lines[7] == "  stored (this is the ranking) 49"
    assert lines[8].startswith("  recomputed here              ")
    # Côte d’Ivoire is visited with no year: 8 by the rule, 3 stored. Denmark, through
    # Greenland's second flag, is this year's: 0, and 5 stored. Tonga is the age.
    assert lines[9] == "  3 disagree: Côte d’Ivoire, Denmark, Tonga"
    assert lines[10] == ("  The stored field lags a batch job. "
                         "Where they differ it is usually right.")
    assert lines[12] == "  marked visited but carrying no year (1): Côte d’Ivoire"
    assert lines[13:] == ["  Each costs 8. Dating one only gains if the real year is recent —",
                          "  use yes_delta() rather than assuming."]
    asked = [a for a, _ in t.sent]
    assert asked.count("quickEnter/get-regions") == 58, "29 for TCC, 29 for the region years"
    assert asked[0] == "kye/get-kye" and "V2/" in asked


def test_state_says_unavailable_and_not_zero(monkeypatch, capsys):
    """A list that was not read is not a list with nothing in it."""
    replies = state_replies(**{"kye/get-kye": {"result": "OK"},
                               "quickEnter/get-regions": {"data": {"regions": []}}})
    status, out, _, _ = run(monkeypatch, capsys, replies, "state")
    assert status == 0
    lines = out.splitlines()
    assert lines[0] == "KYE           unavailable"
    assert lines[1] == "TCC by hand   unavailable"
    assert lines[2] == "series: pass --series <id> for one list (1 = World Capitals, 22 = WHS)."


def test_state_with_nothing_to_say_about_yes_says_nothing(monkeypatch, capsys):
    replies = state_replies(**{"slow/get-slow-app": {"slow": []}})
    status, out, _, _ = run(monkeypatch, capsys, replies, "state")
    assert status == 0
    assert out.splitlines()[-2:] == ["  stored (this is the ranking) 0",
                                     "  recomputed here              0"]


def test_state_names_twelve_disagreements_and_says_there_are_more(monkeypatch, capsys):
    countries = [{"country": f"Country {n:02}", "flag": f"f{n}", "country_id": n, "visited": 1,
                  "yes": 1} for n in range(14)]
    replies = state_replies(**{"slow/get-slow-app": {"slow": countries}})
    status, out, _, _ = run(monkeypatch, capsys, replies, "state")
    assert status == 0
    line = next(line for line in out.splitlines() if "disagree" in line)
    assert line == ("  14 disagree: " + ", ".join(f"Country {n:02}" for n in range(12)) + " …")


def test_state_needs_a_date_of_birth_for_yes(monkeypatch, capsys):
    replies = state_replies(**{"user/get-settings": {}})
    status, _, err, _ = run(monkeypatch, capsys, replies, "state")
    assert status == 2
    assert err == "error: user/get-settings: no date_of_birth; YES needs an age\n"


@pytest.mark.parametrize("argv", [["export", "--series", "1"], ["state", "--full"],
                                  ["whoami", "x"]])
def test_an_option_of_another_command_is_refused(monkeypatch, argv):
    with pytest.raises(SystemExit) as info:
        cli.main(argv)
    assert info.value.code == 2

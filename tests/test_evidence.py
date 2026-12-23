"""Tests for the dossier: the failure modes here are reputational.

Getting the importer wrong adds a visit you can delete. Getting the dossier
wrong sends somebody into a verification with five photos of one square and a
belief that they are covered — or, worse, with a photo taken across a border
offered as proof of the region on this side of it.
"""

from __future__ import annotations

import datetime as dt
import json

from wanderfill.evidence import (
    MIN_SERIAL_SHOTS,
    Shot,
    build,
    choose_exhibits,
    collect_documents,
    diameter_km,
    exhibit_origins,
    gradable,
    grade,
    render_applescript,
    render_json,
    render_markdown,
)
from wanderfill.geo.tiles import haversine_km
from wanderfill.sources.photos_app import MINE, PhotoAsset, camera_devices

CAMERA = "com.apple.camera"


def asset(day: str, lat: float, lon: float, uuid: str = "", **kw) -> PhotoAsset:
    at = kw.pop("at", "12:00:00")
    return PhotoAsset(
        uuid=uuid or f"{day}-{lat}-{lon}",
        taken=dt.datetime.fromisoformat(f"{day}T{at}"),
        lat=lat,
        lon=lon,
        directory="0",
        filename="x.heic",
        original_name=kw.pop("name", "IMG_0001.HEIC"),
        **kw,
    )


def shot(day: str, lat: float, lon: float, **kw) -> Shot:
    near = kw.pop("near_boundary", False)
    return Shot(asset=asset(day, lat, lon, **kw), region=1, near_boundary=near)


# ------------------------------------------------------------------ grading


def test_one_spot_one_day_is_never_serial():
    """Thirty photos of one dinner are one photo. NomadMania asks for serial."""
    shots = [shot("2024-05-01", 50.0, 14.0, uuid=str(i)) for i in range(30)]
    assert grade(shots) == "thin"


def test_serial_needs_movement_not_just_days():
    """Same balcony, three days running, still proves one balcony."""
    shots = [shot(f"2024-05-0{d}", 50.0, 14.0, uuid=str(d)) for d in (1, 2, 3)]
    assert grade(shots) == "thin"


def test_serial_photos_across_days_and_kilometres():
    shots = [
        shot("2024-05-01", 50.00, 14.00, uuid="a"),
        shot("2024-05-02", 50.05, 14.05, uuid="b"),
        shot("2024-05-03", 50.10, 14.10, uuid="c"),
    ]
    assert grade(shots) == "serial"
    assert len(shots) >= MIN_SERIAL_SHOTS


def test_a_day_trip_across_a_region_is_serial():
    """Twelve photos over twenty kilometres and a whole day is a visit.

    Requiring two days would grade most of the hard regions — the ones visited
    once, on a long drive — the same as a single frame from a car window.
    """
    shots = [
        shot(
            "2026-06-03", 41.08 + i / 100, 44.65 + i / 100,
            uuid=f"day{i}", at=f"{9 + i // 2:02d}:00:00",
        )
        for i in range(12)
    ]
    assert grade(shots) == "serial"


def test_a_drive_through_is_not_a_day_trip():
    """Three frames twenty minutes apart on a motorway is a transit.

    Same distance, same spot count as the day trip above; the only difference
    is the clock, and the clock is what a verifier reads.
    """
    shots = [
        shot("2026-06-03", 41.08, 44.65, uuid="a", at="14:00:00"),
        shot("2026-06-03", 41.12, 44.70, uuid="b", at="14:10:00"),
        shot("2026-06-03", 41.16, 44.75, uuid="c", at="14:20:00"),
    ]
    assert grade(shots) == "thin"


def test_a_region_too_small_to_cross_can_still_be_serial():
    """The Vatican is 500 m wide. No stay produces a kilometre of movement."""
    shots = [
        shot("2024-05-01", 41.9022, 12.4539, uuid="basilica"),
        shot("2024-05-02", 41.9065, 12.4536, uuid="museums"),
        shot("2024-05-02", 41.9064, 12.4534, uuid="museums2"),
    ]
    assert grade(shots, small=True) == "serial"


def test_the_same_photos_in_a_large_region_are_a_hotel():
    """Two days in one Nairobi hotel looks identical in the data.

    Which is why the exemption is granted by measuring the region, never by
    noticing that the photos are clustered. This case is the reason: it was
    briefly graded `strong` off five photos 300 m apart.
    """
    shots = [
        shot("2024-05-01", -1.2921, 36.8219, uuid="hotel1"),
        shot("2024-05-02", -1.2945, 36.8240, uuid="hotel2"),
        shot("2024-05-02", -1.2946, 36.8241, uuid="hotel3"),
    ]
    assert grade(shots, small=False) == "thin"


def test_one_balcony_for_three_days_is_still_thin():
    """The small-region route must not become a loophole for staying put."""
    shots = [shot(f"2024-05-0{d}", 41.9022, 12.4539, uuid=f"b{d}") for d in (1, 2, 3)]
    assert grade(shots, small=True) == "thin"


def test_a_selfie_is_what_lifts_serial_to_strong():
    """Their Class 1 list ranks a selfie above an ordinary photo. So does this."""
    shots = [
        shot("2024-05-01", 50.00, 14.00, uuid="a", selfie=True),
        shot("2024-05-02", 50.05, 14.05, uuid="b"),
        shot("2024-05-03", 50.10, 14.10, uuid="c"),
    ]
    assert grade(shots) == "strong"


def test_no_photos_is_none_not_thin():
    assert grade([]) == "none"


# ------------------------------------------------------------------ exhibits


def test_exhibits_spread_out_instead_of_taking_the_first_five():
    """A shortlist of five consecutive frames proves five seconds."""
    burst = [shot("2024-05-01", 50.0, 14.0, uuid=f"burst{i}") for i in range(10)]
    far = [
        shot("2024-05-02", 50.4, 14.4, uuid="far-a"),
        shot("2024-05-03", 50.8, 14.8, uuid="far-b"),
    ]
    picked = choose_exhibits(burst + far, limit=4)
    uuids = {s.asset.uuid for s in picked}
    assert "far-a" in uuids and "far-b" in uuids
    assert len({s.date for s in picked}) == 3


def test_exhibit_choice_is_deterministic():
    shots = [shot(f"2024-05-0{d}", 50.0 + d / 10, 14.0, uuid=f"u{d}") for d in (1, 2, 3, 4)]
    assert choose_exhibits(shots, 3) == choose_exhibits(list(reversed(shots)), 3)


def test_a_selfie_anchors_the_shortlist():
    shots = [
        shot("2024-05-01", 50.0, 14.0, uuid="plain"),
        shot("2024-05-02", 50.5, 14.5, uuid="me", selfie=True),
    ]
    assert any(s.asset.selfie for s in choose_exhibits(shots, 1))


# -------------------------------------------------------------- the dossier


def _dossier(**kw):
    shots = [
        shot("2024-05-01", 50.00, 14.00, uuid="a", selfie=True),
        shot("2024-05-02", 50.05, 14.05, uuid="b"),
        shot("2024-05-03", 50.10, 14.10, uuid="c"),
    ]
    return build(
        {1: shots},
        {1: {"name": "Prague"}, 2: {"name": "Somewhere Unphotographed"}},
        {1, 2},
        account=4242,
        library=kw.pop("library", "/nowhere"),
        **kw,
    )


def test_a_claimed_region_with_no_photos_still_appears():
    """The empty entries are the finding, not the omission."""
    d = _dossier()
    names = {r.name: r.grade for r in d.regions}
    assert names["Somewhere Unphotographed"] == "none"
    assert d.counts()["none"] == 1


def test_photographed_but_unclaimed_is_reported_not_claimed():
    """The audit runs both ways — and this file still writes nothing anywhere."""
    d = build(
        {7: [shot("2024-05-01", 1.0, 1.0, uuid="z")]},
        {7: {"name": "Unlisted"}},
        set(),
        account=1,
        library="/nowhere",
    )
    assert [r.name for r in d.unclaimed_with_evidence] == ["Unlisted"]
    assert d.counts()["none"] == 0  # it is not claimed, so it is not a gap


def test_dates_that_disagree_are_flagged():
    """A region claimed in the wrong year reads as guessing, and they look for it."""
    d = build(
        {1: [shot("2024-05-01", 50.0, 14.0, uuid="a")]},
        {1: {"name": "Prague"}},
        {1},
        account=1,
        library="/nowhere",
        visits={1: [(dt.date(2019, 1, 1), dt.date(2019, 1, 8))]},
    )
    assert d.regions[0].dates_disagree


def test_dates_that_agree_are_not_flagged():
    d = build(
        {1: [shot("2024-05-01", 50.0, 14.0, uuid="a")]},
        {1: {"name": "Prague"}},
        {1},
        account=1,
        library="/nowhere",
        visits={1: [(dt.date(2024, 4, 28), dt.date(2024, 5, 3))]},
    )
    assert not d.regions[0].dates_disagree


def test_the_projection_offers_no_verdict():
    """Half the regions provable means about half of any sixty they draw.

    And no boolean: printing "ready" would make a promise on the committee's
    behalf, which is precisely how somebody stops collecting evidence early.
    """
    shots = {
        i: [
            shot("2024-05-01", 50.0 + i, 14.0, uuid=f"{i}a", selfie=True),
            shot("2024-05-02", 50.1 + i, 14.1, uuid=f"{i}b"),
            shot("2024-05-03", 50.2 + i, 14.2, uuid=f"{i}c"),
        ]
        for i in range(5)
    }
    d = build(
        shots,
        {i: {"name": f"R{i}"} for i in range(10)},
        set(range(10)),
        account=1,
        library="/nowhere",
    )
    p = d.projection()
    assert p["even"] == 30
    assert "ready" not in p
    # The five regions with nothing are the thinnest half, so a leaning draw
    # lands in them: the pessimistic number must be worse than the even one.
    assert p["weighted"] < p["even"]
    assert "does not offer one" in render_markdown(d)


def test_a_region_whose_photos_argue_with_the_profile_counts_for_neither():
    """A photo set that contradicts your own record is not an answer."""
    good = [
        shot("2024-05-01", 50.0, 14.0, uuid="a", selfie=True),
        shot("2024-05-02", 50.1, 14.1, uuid="b"),
        shot("2024-05-03", 50.2, 14.2, uuid="c"),
    ]
    d = build(
        {1: good},
        {1: {"name": "Mislabelled"}},
        {1},
        account=1,
        library="/nowhere",
        visits={1: [(dt.date(2019, 1, 1), dt.date(2019, 1, 8))]},
    )
    p = d.projection()
    assert d.regions[0].grade == "strong"
    assert p["provable"] == 0
    assert p["excluded_date_conflict"] == 1


# ------------------------------------------------------------- the artefacts


def test_applescript_uses_the_id_format_photos_actually_answers_to():
    """A bare UUID raises -1728 against a real library. Verified the hard way."""
    d = _dossier()
    script = render_applescript(d, "/tmp/out")
    assert "/L0/001" in script
    assert "using originals" in script


def test_markdown_names_files_not_just_regions():
    """'You were in Prague' is not evidence. A filename and a date is."""
    text = render_markdown(_dossier())
    assert "IMG_0001.HEIC" in text
    assert "selfie" in text
    assert "Somewhere Unphotographed" in text


def test_photos_that_could_not_be_placed_are_not_called_open_water():
    """A dossier built on a bad connection told its reader to consider removing regions
    whose photos it had failed to look up."""
    kw = {"account": 1, "library": "/x", "assets_seen": 9, "assets_unplaced": 5}
    d = build({}, {1: {"name": "A"}}, {1}, assets_unread=3, **kw)
    md = render_markdown(d)
    assert "2 in no region (flights, open water, bad fixes)" in md
    assert "3 photos could not be placed" in md and "Re-running" in md
    assert "may be among them" in md.split("## Claimed, with nothing in this library")[1]
    assert render_json(d)["assets_unread"] == 3
    md = render_markdown(build({}, {1: {"name": "A"}}, {1}, **kw))
    assert "5 in no region" in md and "could not be placed" not in md


def test_a_region_that_could_not_be_measured_is_not_called_large():
    """Its polygon's tile failed, the exemption was not granted, and the dossier said no
    region was small enough to need it."""
    kw = {"account": 1, "library": "/x"}
    shots = {1: [shot("2024-05-01", 41.9, 12.4)]}
    md = render_markdown(build(shots, {1: {"name": "A"}}, {1}, tiles_unread=2, **kw))
    assert "No region here was small enough" not in md
    assert "was not granted because 2 map tiles could not be read" in md and "Re-running" in md
    md = render_markdown(build(shots, {1: {"name": "A"}}, {1}, small={1}, tiles_unread=1, **kw))
    assert "A (1) are too small to cross" in md
    assert "was not granted to any other because 1 map tile could not be read" in md
    d = build(shots, {1: {"name": "A"}}, {1}, **kw)
    assert "No region here was small enough" in render_markdown(d)
    assert "could not be read" not in render_markdown(d)


def test_json_carries_the_boundary_warning_through():
    """A nearest-polygon hit must never reach an email looking like a fact."""
    s = shot("2024-05-01", 50.0, 14.0, uuid="edge", near_boundary=True)
    d = build({1: [s]}, {1: {"name": "Edge"}}, {1}, account=1, library="/nowhere")
    exhibit = render_json(d)["regions"][0]["exhibits"][0]
    assert exhibit["near_boundary"] is True


def test_filed_documents_are_indexed_but_never_graded(tmp_path):
    """A file named hotel.pdf could be anything. Scoring it would invent proof."""
    folder = tmp_path / "0292-iceland-south"
    folder.mkdir()
    (folder / "hotel-reykjavik.pdf").write_text("x")
    (folder / ".DS_Store").write_text("x")
    docs = collect_documents(tmp_path)
    assert docs == {292: ["0292-iceland-south/hotel-reykjavik.pdf"]}

    d = build({}, {292: {"name": "Iceland"}}, {292}, account=1, library="/nowhere",
              documents=docs)
    assert d.regions[0].grade == "none"  # photos are what this can grade
    assert "hotel-reykjavik.pdf" in render_markdown(d)


def test_the_source_excludes_photos_you_did_not_take():
    """Syndicated assets are somebody else's travel, geotagged with their trip."""
    assert "ZSAVEDASSETTYPE" in MINE
    assert "ZKINDSUBTYPE = 10" in MINE


def test_the_equator_is_not_a_missing_location():
    """Latitude zero runs through eight countries somebody may be claiming."""
    assert "a.ZLATITUDE != 0" not in MINE
    assert "NOT (a.ZLATITUDE = 0 AND a.ZLONGITUDE = 0)" in MINE


# ------------------------------------------- what must not inflate a grade


def test_photos_outside_every_polygon_cannot_earn_a_grade():
    """Nearest-polygon means the wrong side of a border is in play."""
    shots = [
        shot("2024-05-01", 50.00, 14.00, uuid="a", near_boundary=True),
        shot("2024-05-02", 50.05, 14.05, uuid="b", near_boundary=True),
        shot("2024-05-03", 50.10, 14.10, uuid="c", near_boundary=True),
    ]
    assert grade(shots) == "thin"
    assert gradable(shots) == []


def test_a_boundary_selfie_does_not_lift_a_region_to_strong():
    inside = [
        shot("2024-05-01", 50.00, 14.00, uuid="a"),
        shot("2024-05-02", 50.05, 14.05, uuid="b"),
        shot("2024-05-03", 50.10, 14.10, uuid="c"),
    ]
    outside = shot("2024-05-03", 50.11, 14.11, uuid="edge", selfie=True, near_boundary=True)
    assert grade([*inside, outside]) == "serial"


def test_spread_is_a_real_distance_not_a_bounding_box_corner():
    """The bounding box has a corner no photo was taken at, and it is further."""
    shots = [
        shot("2024-05-01", 50.00, 14.00, uuid="s"),
        shot("2024-05-01", 50.10, 14.00, uuid="n"),
        shot("2024-05-02", 50.05, 14.05, uuid="mid"),
    ]
    real = diameter_km(shots)
    bbox = haversine_km(50.00, 14.00, 50.10, 14.05)
    assert real < bbox


def test_a_sampled_diameter_never_overstates():
    shots = [shot("2024-05-01", 50.0 + i / 1000, 14.0, uuid=f"u{i}") for i in range(500)]
    assert diameter_km(shots, cap=50) <= diameter_km(shots, cap=1000) + 1e-9


def test_no_exhibits_means_no_exhibits():
    assert choose_exhibits([shot("2024-05-01", 1.0, 1.0, uuid="a")], limit=0) == []


def test_a_second_untold_visit_shows_up_as_days_outside():
    """Partial disagreement is the common case and the easiest one to hide."""
    d = build(
        {
            1: [
                shot("2019-01-03", 50.0, 14.0, uuid="recorded"),
                shot("2024-05-01", 50.1, 14.1, uuid="unrecorded"),
            ]
        },
        {1: {"name": "Prague"}},
        {1},
        account=1,
        library="/nowhere",
        visits={1: [(dt.date(2019, 1, 1), dt.date(2019, 1, 8))]},
    )
    entry = d.regions[0]
    assert entry.days_outside == [dt.date(2024, 5, 1)]
    assert not entry.dates_disagree  # partial, not total
    text = render_markdown(d)
    assert "1 of 2" in text
    assert "No region's photos contradict its recorded dates outright." in text


def test_every_part_of_the_dossier_is_written(tmp_path):
    """One dossier with a region for each thing the Markdown says, rendered all three ways.

    A section that no test reaches is a section whose words nothing holds it to.
    """
    library = tmp_path / "library"
    (library / "originals" / "0").mkdir(parents=True)
    (library / "originals" / "0" / "x.heic").write_bytes(b"")
    serial = [
        shot("2024-05-01", 50.00, 14.00, uuid="s1", place="Old Town", importer=CAMERA,
             camera="iPhone 15"),
        shot("2024-05-02", 50.05, 14.05, uuid="s2", place="Old Town", importer=CAMERA,
             camera="iPhone 12 mini"),
        shot("2024-05-03", 50.10, 14.10, uuid="s3", place="Castle", video=True,
             importer="com.apple.sharingd"),
    ]
    regions = {
        # Serial, and every photo day outside the one visit on file: counted toward neither.
        1: serial,
        # Serial, some days outside: a later return that was never entered.
        2: [shot(d, 48.0 + i / 10, 2.0, uuid=f"p{i}") for i, d in
            enumerate(["2024-06-01", "2024-06-02", "2024-07-09"])],
        # Thin for each reason the table gives.
        3: [shot("2024-05-01", 1.0, 1.0, uuid="few")],
        4: [shot("2024-05-01", 1.0, 1.0, uuid=f"tiny{i}") for i in range(3)],
        5: [shot("2024-05-01", 43.7300, 7.4200, uuid="m1", at="09:00:00"),
            shot("2024-05-01", 43.7320, 7.4230, uuid="m2", at="15:00:00"),
            shot("2024-05-01", 43.7340, 7.4250, uuid="m3", at="16:00:00")],
        6: [shot("2024-05-01", 40.00, 20.00, uuid="d1", at="10:00:00"),
            shot("2024-05-01", 40.00, 20.00, uuid="d2", at="10:20:00"),
            shot("2024-05-01", 40.00, 20.04, uuid="d3", at="10:40:00")],
        7: [shot("2024-05-01", 30.00, 30.00, uuid="t1", at="10:00:00"),
            shot("2024-05-01", 30.05, 30.05, uuid="t2", at="10:20:00"),
            shot("2024-05-01", 30.10, 30.10, uuid="t3", at="10:40:00")],
        # A photo outside every polygon, given to the nearest.
        8: [Shot(asset("2024-05-04", 10.0, 10.0, uuid="edge", selfie=True), 8, True, 0.0125)],
    }
    d = build(
        regions,
        {1: {"name": "Prague"}, 2: {"name": "paris"}, 3: {"name": "Few"},
         4: {"name": "Balcony"}, 5: {"name": "Monaco"}, 6: {"name": "Drive"},
         7: {"name": "Transit"}, 8: {"name": "Edge"}, 9: {"name": "Filed Only"}},
        {1, 2, 3, 4, 5, 6, 7, 9},
        account=7,
        library=library,
        visits={1: [(dt.date(2019, 1, 1), dt.date(2019, 1, 8))],
                2: [(dt.date(2024, 6, 1), dt.date(2024, 6, 2))]},
        documents={9: ["0009-filed/hotel.pdf"]},
        small={5},
        assets_seen=12345,
        assets_unplaced=40,
        assets_unread=3,
        cameras=camera_devices([*(s.asset for s in serial), asset("2024-05-09", 1.0, 1.0,
                                                                  importer=CAMERA)]),
    )
    md = render_markdown(d)
    assert "12,345 photos read, 37 in no region" in md
    assert ("**The photos of your camera come from 2 camera models, and all of them count as "
            "yours.**") in md
    assert "- iPhone 12 mini: 1 photo\n- iPhone 15: 1 photo\n- (no model recorded): 1 photo" in md
    assert " · Old Town · origin own-camera · iPhone 15 · " in md
    assert " · Castle · origin airdrop · video · " in md
    assert " · origin unknown · " in md
    assert "1 region with serial photos counted toward neither number" in md
    assert "| Prague (1) | 2019-01-01→2019-01-08 | 2024-05-01 → 2024-05-03 |" in md
    assert "| paris (2) | 1 of 3 |" in md
    assert "too few photos" in md and "one day, barely moved" in md
    assert "reads as transit" in md and "too small to cross, and only one day" in md
    assert "Places: Old Town, Castle" in md
    assert "⚠ OUTSIDE every polygon, nearest by 0.013°" in md
    assert "**front camera**" in md and " · video · " in md
    assert "on disk" in md and "in iCloud" not in md
    assert "Measured against the polygons, Monaco (5) are too small" in md
    assert "- `0009-filed/hotel.pdf`" in md
    j = render_json(d)
    assert [r["name"] for r in j["regions"]][:3] == ["Balcony", "Drive", "Edge"]
    assert all(e["on_disk"] for r in j["regions"] for e in r["exhibits"])
    prague = next(r for r in j["regions"] if r["name"] == "Prague")
    assert [(e["origin"], e["camera"]) for e in prague["exhibits"]] == [
        ("own-camera", "iPhone 15"), ("own-camera", "iPhone 12 mini"), ("airdrop", None)]
    assert j["cameras"] == [["iPhone 12 mini", 1], ["iPhone 15", 1], ["(no model recorded)", 1]]
    assert "-- Nothing to do" in render_applescript(d, tmp_path / "files")


# ------------------------------------------------------------- origins


def test_every_origin_is_graded_and_every_exhibit_names_its_own():
    """The owner's decision of 2026-12-22: reporting only. AirDropped photos grade exactly as
    the camera's would, and each exhibit says which it is, in the Markdown and the JSON."""
    def three(importer, **kw):
        return [shot(f"2024-05-0{n}", 50.0 + n / 20, 14.0 + n / 20, uuid=f"{importer}{n}",
                     importer=importer, **kw) for n in (1, 2, 3)]

    mine, sent = three(CAMERA, camera="iPhone 15"), three("com.apple.sharingd")
    glasses = three("com.facebook.stellaapp", camera="Ray-Ban Meta")
    assert grade(mine) == grade(sent) == grade(glasses) == "serial"
    d = build({1: mine, 2: sent, 3: glasses},
              {1: {"name": "A"}, 2: {"name": "B"}, 3: {"name": "C"}}, {1, 2, 3},
              account=1, library="/nowhere")
    assert [r.grade for r in d.regions] == ["serial"] * 3
    md = render_markdown(d)
    assert md.count("origin own-camera · iPhone 15") == 3
    assert md.count("origin airdrop") == 3
    assert md.count("origin glasses · Ray-Ban Meta") == 3
    j = render_json(d)
    assert {e["origin"] for r in j["regions"] for e in r["exhibits"]} == {
        "own-camera", "airdrop", "glasses"}
    assert j["cameras"] == [] and "camera models" not in md
    assert exhibit_origins(d) == [("airdrop", 3), ("glasses", 3), ("own-camera", 3)]


def test_camera_models_are_said_only_when_there_are_two_or_more():
    """One model, or models with none recorded, cannot tell devices apart: nothing is said.
    Only the camera's own photos are counted; an AirDrop's model is someone else's camera."""
    cam = lambda model, **kw: asset("2024-05-01", 1.0, 1.0, importer=CAMERA, camera=model, **kw)  # noqa: E731
    assert camera_devices([cam("iPhone 15"), cam("iPhone 15"), cam(None)]) == []
    assert camera_devices([cam("iPhone 15"),
                           asset("2024-05-01", 1.0, 1.0, importer="com.apple.sharingd",
                                 camera="iPhone 12")]) == []
    by_capture = asset("2024-05-01", 1.0, 1.0, captured=True, camera="iPhone 12")
    assert camera_devices([cam("iPhone 15"), cam("b"), cam("a"), by_capture, cam(None)]) == [
        ("a", 1), ("b", 1), ("iPhone 12", 1), ("iPhone 15", 1), ("(no model recorded)", 1)]
    assert camera_devices([cam("x"), cam("y"), cam("y")]) == [("y", 2), ("x", 1)]


def test_a_fresh_airdrop_is_named_as_one_and_is_no_second_model_of_your_camera():
    """It counts as ``own-camera`` (the rule of 2026-12-08), and the camera is the sender's:
    in the list of the owner's models it would read as a second phone on their Apple ID,
    and an exhibit that said ``own-camera`` would tell a committee the owner took it."""
    guide = [asset(f"2024-05-0{n}", 50.0 + n / 20, 14.0 + n / 20, uuid=f"g{n}", fresh=True,
                   importer="com.apple.sharingd", camera="iPhone 12") for n in (1, 2, 3)]
    assert {a.origin for a in guide} == {"own-camera"} and all(a.relayed for a in guide)
    mine = asset("2024-05-01", 1.0, 1.0, importer=CAMERA, camera="iPhone 15", fresh=True)
    assert not mine.relayed
    assert camera_devices([mine, *guide]) == []
    d = build({1: [Shot(a, 1, False) for a in guide]}, {1: {"name": "A"}}, {1}, account=1,
              library="/nowhere")
    assert render_markdown(d).count("origin fresh airdrop · iPhone 12") == 3
    assert exhibit_origins(d) == [("fresh airdrop", 3)]
    assert {e["origin"] for e in render_json(d)["regions"][0]["exhibits"]} == {"fresh airdrop"}


def test_the_terminal_counts_the_exhibits_by_origin_and_names_the_models(
        monkeypatch, tmp_path, capsys):
    """`evidence` on the terminal: the camera models on stderr, the exhibits' origins counted
    on stdout, and every origin still graded."""
    from wanderfill.cli import common, reports
    from wanderfill.cli import main as cli
    from wanderfill.geo.resolve import Resolution
    from wanderfill.sources import photos_app

    photos = [
        asset(f"2024-05-0{n}", 50.0 + n / 20, 14.0 + n / 20, uuid=f"c{n}", importer=CAMERA,
              camera=model) for n, model in ((1, "iPhone 15"), (2, "iPhone 15"), (3, "iPhone 9"))
    ] + [asset(f"2024-06-0{n}", 40.0 + n / 20, 20.0 + n / 20, uuid=f"a{n}",
               importer="com.apple.sharingd") for n in (1, 2, 3)]

    class Client:
        def account_id(self):
            return 7

        def regions(self):
            return {1: {"name": "Mine"}, 2: {"name": "Sent"}}

        def visited_region_ids(self):
            return {1, 2}

    def resolved(args, catalogue, coords, client=None):
        return {k: Resolution(k[0], k[1], 1 if k[0] > 45 else 2, "tile_interior")
                for k in coords}, catalogue

    monkeypatch.setattr(common, "_client", lambda args, **kw: Client())
    monkeypatch.setattr(reports, "_resolve_coords", resolved)
    monkeypatch.setattr(photos_app.PhotosAppSource, "assets", lambda self: iter(photos))
    out = tmp_path / "out"
    assert cli.main(["evidence", "--library", str(tmp_path / "x.photoslibrary"),
                     "--out", str(out), "--no-resolve"]) == 0
    said = capsys.readouterr()
    assert ("your camera in these dates: 3 photo(s) from 2 camera models, all counted as your "
            "camera\n  iPhone 15 2\n  iPhone 9 1\n") in said.err
    assert "exhibits by origin: airdrop 3, own-camera 3" in said.out
    assert "2 serial" in said.out
    body = json.loads((out / "evidence.json").read_text())
    assert body["cameras"] == [["iPhone 15", 2], ["iPhone 9", 1]]
    assert sorted(e["origin"] for r in body["regions"] for e in r["exhibits"]) == [
        "airdrop"] * 3 + ["own-camera"] * 3

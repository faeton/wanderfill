"""``wanderfill.sources.photos_app`` over synthetic Photos databases, field by field.

The incidents in ``test_quirks.py`` each build the smallest library that shows one thing,
with untyped columns. These build a library with the column types Core Data gives the real
one (``TIMESTAMP``, ``FLOAT``, ``VARCHAR``, ``INTEGER``) and an index on the date, and walk
every branch of the reader: each field of a photo, each thing ``MINE`` leaves out, the
rounding of ``points()``, the window, the copy of a live database with its WAL, and every
refusal. Nothing here opens a real library.

Each case states what must hold, so it is a test in its own right. It is also what the
Swift port (``PhotosLibrarySource``) is held to: the conformance recorder writes down the
database and the reading of every call made here (``tests/conformance_review.py``,
``photos_library``), and Swift has to read each database the same.
"""

from __future__ import annotations

import datetime as dt
import sqlite3

import pytest

from wanderfill.sources.photos_app import (
    APPLE_EPOCH_OFFSET,
    DatedPhoto,
    PhotosAppSource,
    by_capture_source,
)

SCHEMA = """
CREATE TABLE ZASSET (Z_PK INTEGER PRIMARY KEY, Z_ENT INTEGER, ZUUID VARCHAR,
    ZDATECREATED TIMESTAMP, ZLATITUDE FLOAT, ZLONGITUDE FLOAT, ZDIRECTORY VARCHAR,
    ZFILENAME VARCHAR, ZFAVORITE INTEGER, ZKIND INTEGER, ZKINDSUBTYPE INTEGER,
    ZTRASHEDSTATE INTEGER, ZSAVEDASSETTYPE INTEGER, ZMOMENT INTEGER,
    ZLIBRARYSCOPESHARESTATE INTEGER, ZLIBRARYSCOPE INTEGER, ZCLOUDOWNERHASHEDPERSONID VARCHAR,
    ZCOLLECTIONSHARE INTEGER);
CREATE INDEX ZASSET_ZDATECREATED_INDEX ON ZASSET (ZDATECREATED);
CREATE TABLE ZADDITIONALASSETATTRIBUTES (Z_PK INTEGER PRIMARY KEY, ZASSET INTEGER,
    ZTIMEZONEOFFSET INTEGER, ZORIGINALFILENAME VARCHAR, ZCAMERACAPTUREDEVICE INTEGER,
    ZIMPORTEDBYBUNDLEIDENTIFIER VARCHAR, ZIMPORTEDBY INTEGER,
    ZSHARECONTRIBUTORUSERIDENTIFIER VARCHAR);
CREATE INDEX ZADDITIONALASSETATTRIBUTES_ZASSET_INDEX ON ZADDITIONALASSETATTRIBUTES (ZASSET);
CREATE TABLE ZMOMENT (Z_PK INTEGER PRIMARY KEY, ZTITLE VARCHAR);
CREATE TABLE ZEXTENDEDATTRIBUTES (Z_PK INTEGER PRIMARY KEY, ZASSET INTEGER,
    ZCAMERAMODEL VARCHAR);
"""

NOON = dt.datetime(2025, 7, 14, 12, 0)


def apple(utc: dt.datetime | None) -> float | None:
    """A UTC wall time as ``ZDATECREATED``: seconds since 2001-01-01."""
    if utc is None:
        return None
    return utc.replace(tzinfo=dt.timezone.utc).timestamp() - APPLE_EPOCH_OFFSET


def photo(pk: int, **kw) -> dict:
    """One photo with every column; what is not given is an ordinary camera photo at noon UTC
    on a recorded zone of 0, at (10, 20)."""
    row = {"uuid": f"p{pk}", "utc": NOON, "lat": 10.0, "lon": 20.0, "directory": "A",
           "filename": f"IMG_{pk:04d}.HEIC", "favorite": 0, "kind": 0, "subtype": 0,
           "trashed": 0, "saved": 3, "moment": None, "scope_state": 0, "scope": None,
           "owner": None, "share": None, "zone": 0, "original": f"IMG_{pk:04d}.HEIC",
           "device": 0, "importer": "com.apple.camera", "by": 1, "contributor": None,
           "camera": "iPhone 17 Pro", "attributes": True}
    row.update(kw)
    return row


def library(tmp_path, photos, *, moments=(), name="lib.photoslibrary"):
    db = tmp_path / name / "database" / "Photos.sqlite"
    db.parent.mkdir(parents=True)
    con = sqlite3.connect(db)
    con.executescript(SCHEMA)
    con.executemany("INSERT INTO ZMOMENT VALUES (?, ?)", moments)
    for pk, p in enumerate(photos, 1):
        con.execute("INSERT INTO ZASSET VALUES (?,1,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)", (
            pk, p["uuid"], apple(p["utc"]) if isinstance(p["utc"], dt.datetime) else p["utc"],
            p["lat"], p["lon"], p["directory"], p["filename"], p["favorite"], p["kind"],
            p["subtype"], p["trashed"], p["saved"], p["moment"], p["scope_state"], p["scope"],
            p["owner"], p["share"]))
        if p["attributes"]:
            con.execute("INSERT INTO ZADDITIONALASSETATTRIBUTES VALUES (?,?,?,?,?,?,?,?)", (
                pk, pk, p["zone"], p["original"], p["device"], p["importer"], p["by"],
                p["contributor"]))
        if p["camera"] is not False:
            con.execute("INSERT INTO ZEXTENDEDATTRIBUTES VALUES (?,?,?)", (pk, pk, p["camera"]))
    con.commit()
    con.close()
    return db.parents[1]


def uuids(readings) -> list[str]:
    return [r.uuid for r in readings]


# -- a photo, field by field -----------------------------------------------------------------


def test_every_field_of_a_photo_is_read_from_its_column(tmp_path):
    """What a dossier names and a review prints comes from these columns and no others."""
    lib = library(tmp_path, [
        photo(1, moment=1, device=1, favorite=1, original="IMG_0001.HEIC", zone=7200),
        photo(2, kind=1, original=None, filename="IMG_0002.MOV", directory=None,
              camera=""),
        photo(3, importer=None, by=2, camera="iPad Pro", original=""),
        photo(4, importer="com.apple.sharingd", by=8, camera=False, favorite=None,
              device=None),
        photo(5, attributes=False, kind=None),
    ], moments=[(1, "Potosí")])
    src = PhotosAppSource(library=lib)
    got = {a.uuid: a for a in src.assets()}
    assert list(got) == ["p2", "p3", "p4", "p5", "p1"]  # by the clock: p1's is two hours on
    one = got["p1"]
    assert (one.place, one.selfie, one.favorite, one.video) == ("Potosí", True, True, False)
    assert (one.directory, one.filename, one.original_name) == (
        "A", "IMG_0001.HEIC", "IMG_0001.HEIC")
    assert one.taken == dt.datetime(2025, 7, 14, 14, 0) and one.zone == 7200
    assert one.taken_utc == dt.datetime(2025, 7, 14, 12, 0, tzinfo=dt.timezone.utc)
    assert (one.importer, one.captured, one.origin, one.camera) == (
        "com.apple.camera", True, "own-camera", "iPhone 17 Pro")
    two = got["p2"]
    assert (two.video, two.directory, two.original_name, two.camera, two.place) == (
        True, "", "IMG_0002.MOV", None, "")
    three = got["p3"]
    assert (three.importer, three.captured, three.origin, three.original_name) == (
        None, True, "own-camera", "IMG_0003.HEIC")
    four = got["p4"]
    assert (four.origin, four.camera, four.favorite, four.selfie) == (
        "airdrop", None, False, False)
    five = got["p5"]  # no attributes row: no zone, no importer, no capture source
    assert (five.zone, five.importer, five.captured, five.origin, five.video) == (
        None, None, False, "unknown", False)
    assert five.taken == dt.datetime(2025, 7, 14, 12, 0)
    assert by_capture_source(got.values()) == {2025: {"iPad Pro": 1}}
    assert (src.importer_column, src.capture_column, src.records_origin) == (True, True, True)


def test_a_zone_that_is_not_whole_seconds_still_moves_the_clock(tmp_path):
    """The clock is moved by the offset as the database adds it; the zone reported is its whole
    seconds, and only a number is a zone."""
    lib = library(tmp_path, [photo(1, zone=3600.75), photo(2, zone="+01:00"),
                             photo(3, zone=-34200)])
    got = {a.uuid: a for a in PhotosAppSource(library=lib).assets()}
    assert got["p1"].zone == 3600
    assert got["p1"].taken == dt.datetime(2025, 7, 14, 13, 0, 0, 750000)
    # Text in the column is no zone, and SQLite's arithmetic reads its leading "+01" as 1.
    assert (got["p2"].zone, got["p2"].taken) == (None, dt.datetime(2025, 7, 14, 12, 0, 1))
    assert (got["p3"].zone, got["p3"].taken) == (-34200, dt.datetime(2025, 7, 14, 2, 30))


def test_the_camera_model_needs_its_table_and_its_column(tmp_path):
    lib = library(tmp_path, [photo(1), photo(2)])
    con = sqlite3.connect(lib / "database" / "Photos.sqlite")
    con.executescript("""
        DROP TABLE ZEXTENDEDATTRIBUTES;
        CREATE TABLE ZEXTENDEDATTRIBUTES (Z_PK INTEGER PRIMARY KEY, ZASSET INTEGER);
    """)
    con.commit()
    con.close()
    assert [a.camera for a in PhotosAppSource(library=lib).assets()] == [None, None]
    con = sqlite3.connect(lib / "database" / "Photos.sqlite")
    con.execute("DROP TABLE ZEXTENDEDATTRIBUTES")
    con.commit()
    con.close()
    assert [a.camera for a in PhotosAppSource(library=lib).assets()] == [None, None]


# -- what MINE leaves out --------------------------------------------------------------------


def test_what_is_not_a_place_or_not_yours_is_in_no_reading_with_one(tmp_path):
    """The equator and the date line are places; Null Island, the -180 sentinel, a
    coordinate off the globe, the bin, a photo somebody sent and a screenshot are not. A
    video of subtype 10 is not a screenshot."""
    lib = library(tmp_path, [
        photo(1, lat=0.0, lon=32.5),        # the equator, in Uganda
        photo(2, lat=-16.5, lon=180.0),     # the date line
        photo(3, lat=0.0, lon=0.0),         # Null Island
        photo(4, lat=-180.0, lon=-180.0),   # no location
        photo(5, lat=90.5, lon=10.0),       # off the globe
        photo(6, lat=10.0, lon=-180.5),
        photo(7, trashed=1),
        photo(8, saved=12),                 # syndicated: sent in Messages
        photo(9, subtype=10),               # a screenshot
        photo(10, kind=1, subtype=10),      # a video, kept
        photo(11, lat=None, lon=None),
        photo(12, saved=None),              # no saved type: kept
        photo(13, lat="ten", lon="20.0"),   # text is no coordinate
    ])
    src = PhotosAppSource(library=lib)
    assert uuids(src.assets()) == ["p1", "p2", "p10", "p12"]
    assert [(p.lat, p.lon, p.weight) for p in src.points()] == [
        (-16.5, 180.0, 1), (0.0, 32.5, 1), (10.0, 20.0, 2)]
    unplaced = list(src.without_location())
    assert uuids(unplaced) == ["p11", "p13", "p3", "p4", "p5", "p6"]
    assert all(p.date == dt.date(2025, 7, 14) and p.origin == "own-camera" for p in unplaced)


def test_a_photo_with_no_date_is_in_no_reading(tmp_path):
    lib = library(tmp_path, [photo(1), photo(2, utc=None), photo(3, utc=None, lat=None)])
    src = PhotosAppSource(library=lib)
    assert uuids(src.assets()) == ["p1"]
    assert sum(p.weight for p in src.points()) == 1
    assert list(src.without_location()) == []


# -- the points ------------------------------------------------------------------------------


def test_points_are_rounded_by_the_database_not_by_python(tmp_path):
    """``ROUND`` in SQLite takes an exact half away from zero, where Python's ``round`` takes it
    to the even digit: 0.0625 is a point at 0.063 and a photo whose ``key`` is 0.062. Only exact
    binary halves are used here; a decimal half such as 1.9355 is rounded differently by
    SQLite 3.49 and 3.53, and the fixtures must not depend on which one Python links."""
    lib = library(tmp_path, [
        photo(1, lat=0.0625, lon=-0.0625),
        photo(2, lat=48.20871, lon=16.37249),
        photo(3, lat=48.20849, lon=16.37251),
        photo(4, lat=48.2081, lon=16.3721, utc=NOON + dt.timedelta(days=1)),
        photo(5, lat=-33.8568, lon=151.2153, zone=36000, utc=NOON + dt.timedelta(hours=13)),
    ])
    src = PhotosAppSource(library=lib)
    assert [(p.date.isoformat(), p.lat, p.lon, p.weight) for p in src.points()] == [
        ("2025-07-14", 0.063, -0.063, 1), ("2025-07-14", 48.208, 16.373, 1),
        ("2025-07-14", 48.209, 16.372, 1), ("2025-07-15", -33.857, 151.215, 1),
        ("2025-07-15", 48.208, 16.372, 1)]
    assert next(a for a in src.assets() if a.uuid == "p1").key == (0.062, -0.062)
    assert [(p.lat, p.lon) for p in PhotosAppSource(library=lib, precision=1).points()] == [
        (0.1, -0.1), (48.2, 16.4), (-33.9, 151.2), (48.2, 16.4)]
    assert [(p.lat, p.lon, p.weight) for p in
            PhotosAppSource(library=lib, precision=0).points()] == [
        (0.0, -0.0, 1), (48.0, 16.0, 2), (-34.0, 151.0, 1), (48.0, 16.0, 1)]
    assert all(p.source == "photos.app" for p in src.points())


# -- the window ------------------------------------------------------------------------------


def test_the_window_holds_its_first_and_last_day_on_each_photos_clock(tmp_path):
    """23:59 on the last day is in, 00:00 the day after is out, whichever zone the photo
    was in; an end that is not given is open."""
    def at(local: dt.datetime, zone: int) -> dt.datetime:
        return local - dt.timedelta(seconds=zone)

    lib = library(tmp_path, [
        photo(1, utc=at(dt.datetime(2025, 3, 31, 23, 59, 59), 46800), zone=46800),
        photo(2, utc=at(dt.datetime(2025, 4, 1, 0, 0), 46800), zone=46800),
        photo(3, utc=at(dt.datetime(2025, 4, 3, 23, 59, 59), -36000), zone=-36000),
        photo(4, utc=at(dt.datetime(2025, 4, 4, 0, 0), -36000), zone=-36000),
        photo(5, utc=at(dt.datetime(2025, 4, 2, 12, 0), 0), zone=0, lat=None),
    ])
    window = PhotosAppSource(library=lib, since=dt.date(2025, 4, 1), until=dt.date(2025, 4, 3))
    assert uuids(window.assets()) == ["p2", "p3"]
    assert [p.date.isoformat() for p in window.points()] == ["2025-04-01", "2025-04-03"]
    assert uuids(window.without_location()) == ["p5"]
    assert uuids(PhotosAppSource(library=lib, since=dt.date(2025, 4, 1)).assets()) == [
        "p2", "p3", "p4"]
    assert uuids(PhotosAppSource(library=lib, until=dt.date(2025, 4, 3)).assets()) == [
        "p1", "p2", "p3"]
    assert uuids(PhotosAppSource(library=lib, since=dt.date(2025, 4, 4),
                                 until=dt.date(2025, 4, 1)).assets()) == []


# -- the copy and the refusals ---------------------------------------------------------------


def test_a_live_database_is_read_with_its_wal_and_left_as_it_was(tmp_path):
    """The newest photos are in the WAL until Photos checkpoints, and they are the trip a
    traveller wants recorded. The copy carries the WAL; the library is not written to."""
    lib = library(tmp_path, [photo(1)])
    db = lib / "database" / "Photos.sqlite"
    con = sqlite3.connect(db)
    con.execute("PRAGMA journal_mode=WAL")
    con.execute("PRAGMA wal_autocheckpoint=0")
    con.execute("INSERT INTO ZASSET (Z_PK, ZUUID, ZDATECREATED, ZLATITUDE, ZLONGITUDE,"
                " ZTRASHEDSTATE, ZKIND, ZKINDSUBTYPE) VALUES (2, 'p2', ?, 11.0, 21.0, 0, 0, 0)",
                (apple(NOON + dt.timedelta(days=1)),))
    con.commit()
    try:
        wal = db.with_name("Photos.sqlite-wal")
        assert wal.exists() and wal.stat().st_size > 0
        before = {p.name: p.read_bytes() for p in db.parent.iterdir()}
        got = list(PhotosAppSource(library=lib).assets())
        assert uuids(got) == ["p1", "p2"]
        assert got[1].origin == "unknown" and got[1].zone is None
        assert {p.name: p.read_bytes() for p in db.parent.iterdir()} == before
    finally:
        con.close()


def test_a_library_that_is_not_there_or_not_a_database_is_refused_in_its_words(tmp_path):
    missing = tmp_path / "missing.photoslibrary"
    with pytest.raises(FileNotFoundError, match="no Photos database at "):
        list(PhotosAppSource(library=missing).assets())
    with pytest.raises(FileNotFoundError, match=r"missing\.photoslibrary/database/Photos\.sqlite"):
        list(PhotosAppSource(library=missing).points())

    bad = tmp_path / "bad.photoslibrary" / "database"
    bad.mkdir(parents=True)
    (bad / "Photos.sqlite").write_bytes(b"this is not a database at all, not even close" * 20)
    with pytest.raises(sqlite3.DatabaseError, match="file is not a database"):
        list(PhotosAppSource(library=bad.parent).assets())

    lib = library(tmp_path, [photo(1)], name="older.photoslibrary")
    con = sqlite3.connect(lib / "database" / "Photos.sqlite")
    con.execute("DROP TABLE ZADDITIONALASSETATTRIBUTES")
    con.commit()
    con.close()
    src = PhotosAppSource(library=lib)
    with pytest.raises(sqlite3.OperationalError, match="no such table: ZADDITIONALASSETATTRIBUTES"):
        list(src.without_location())
    assert (src.importer_column, src.capture_column) == (False, False)


def test_an_empty_set_of_origins_is_refused_before_anything_is_read(tmp_path):
    lib = library(tmp_path, [photo(1)])
    src = PhotosAppSource(library=lib)
    src.origins = frozenset()
    for read in (src.assets, src.points, src.without_location):
        with pytest.raises(ValueError, match=r"^origins=frozenset\(\): name at least one"):
            list(read())
    assert src.importer_column is None


# -- origins in the query --------------------------------------------------------------------


def test_each_origin_is_kept_by_the_query_as_the_photo_reads_it(tmp_path):
    """The glasses by the bundle id's prefix, AirDrop, another app, the camera by bundle id
    or by capture source, and unknown; the filter in SQL agrees with each photo's origin, in
    all three readings."""
    importers = ["com.apple.camera", "com.apple.sharingd", "com.facebook.stellaapp",
                 "com.facebook.stell", "net.whatsapp.WhatsApp", None, None, "", None]
    by = [1, 13, 3, 3, 3, 1, 2, 3, None]
    pairs = list(enumerate(zip(importers, by, strict=True)))
    lib = library(tmp_path, [
        photo(i + 1, importer=imp, by=b, lat=10.0 + i, utc=NOON + dt.timedelta(days=i))
        for i, (imp, b) in pairs
    ] + [photo(10 + i, importer=imp, by=b, lat=None, lon=None, utc=NOON + dt.timedelta(days=i))
         for i, (imp, b) in pairs])
    every = {a.uuid: a.origin for a in PhotosAppSource(library=lib).assets()}
    assert every == {"p1": "own-camera", "p2": "airdrop", "p3": "glasses", "p4": "other",
                     "p5": "other", "p6": "own-camera", "p7": "own-camera", "p8": "unknown",
                     "p9": "unknown"}
    dated = {p.uuid: (p.origin, p.by_capture) for p in
             PhotosAppSource(library=lib).without_location()}
    assert dated["p15"] == ("own-camera", True) and dated["p10"] == ("own-camera", False)
    assert dated["p17"] == ("unknown", False)
    for origin in ("own-camera", "glasses", "airdrop", "other", "unknown"):
        src = PhotosAppSource(library=lib, origins=frozenset({origin}))
        assert set(uuids(src.assets())) == {u for u, o in every.items() if o == origin}
        assert sum(p.weight for p in src.points()) == sum(o == origin for o in every.values())
        assert {p.uuid for p in src.without_location()} == {
            u for u, (o, _) in dated.items() if o == origin}
    two = PhotosAppSource(library=lib, origins=frozenset({"glasses", "own-camera"}))
    assert uuids(two.assets()) == ["p1", "p3", "p6", "p7"]
    assert DatedPhoto("p16", dt.date(2025, 7, 20), "own-camera", by_capture=True) in list(
        two.without_location())

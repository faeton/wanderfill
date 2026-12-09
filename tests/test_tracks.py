"""``wanderfill.sources.files`` and ``wanderfill.sources.normalize``: a day-by-day track
read from a CSV, a GPX or a GeoJSON file, and place names made comparable.

Each case states what must hold, so it is a test in its own right. It is also what the
Swift port is held to: the conformance recorder writes down every file read here and every
date and name passed through (``tests/conformance_review.py``), and Swift has to answer
each one the same.

Some of what is pinned here is the interpreter's and not the package's: which spellings
``datetime.fromisoformat`` reads has changed from one Python to the next. Those cases are
marked ``py313`` and run on CPython 3.13 only, the version the fixtures are recorded with.
"""

from __future__ import annotations

import csv
import datetime as dt
import json
import random
import sys
import xml.etree.ElementTree as ET

import pytest

from wanderfill.sources.files import _MAX_DAYS, _as_date, load, load_every
from wanderfill.sources.normalize import components, fold

py313 = pytest.mark.skipif(sys.version_info[:2] != (3, 13),
                           reason="what CPython 3.13 reads, which is what Swift is held to")

D = dt.date(2024, 5, 1)


def day(n: int) -> dt.date:
    return dt.date(2024, 5, n)


def put(tmp_path, name: str, content: str | bytes):
    path = tmp_path / name
    path.write_bytes(content if isinstance(content, bytes) else content.encode("utf-8"))
    return path


def rows(track) -> list[tuple]:
    return [(p.date, p.lat, p.lon) for p in track.points]


# -- dates ---------------------------------------------------------------------------------


@pytest.mark.parametrize("text", [
    "2024-05-01", "2024/05/01", "01.05.2024", "2024-05-01T10:20:30",
    "  2024-05-01\n", "\t01.05.2024 ", " 2024/05/01 ",
    "2024-5-1", "2024/5/1", "1.5.2024", "2024-05-1", "2024-5-01", " 1.05.2024", "01.5.2024",
])
def test_the_four_spellings_of_a_day(text):
    assert _as_date(text) == D


@pytest.mark.parametrize("text", [
    "2024-05-01 10:20", "2024-05-01T10:20:30Z", "2024-05-01T10:20:30.123456+02:00",
    "2024-05-01T23:59:59-11:00", "2024-05-01T00:00:00+14:00", "2024/05/01 23:59",
    "01.05.2024 08:00", "2024-05-01T99:99:99", "2024-05-01 and the rest", "2024-05-01Z",
    "2024-05-0123456789",
])
def test_once_the_first_ten_characters_are_a_day_the_rest_is_not_read(text):
    """An offset does not move the day, and a clock that cannot be is not looked at."""
    assert _as_date(text) == D


@pytest.mark.parametrize("text", [
    "2024-5-1T10:20:30", "2024-5-1t10:20:30", "2024-05-1T1:2:3", "2024-5-01T23:59:59",
    "2024-5-1T0:0:0",
])
def test_a_short_day_with_a_clock_is_read_by_the_fourth_spelling(text):
    """Its first ten characters are not a day by themselves: the clock has begun."""
    assert _as_date(text) == D


@pytest.mark.parametrize("text", [
    None, "", "   ", "\n", "yesterday", "2024", "2024-05", "05/01/2024", "1 May 2024",
    "2024-13-01", "2024-00-10", "2024-02-30", "2023-02-29", "2024-04-31", "0000-05-01",
    "32.05.2024", "00.05.2024", "01.13.2024", "2024.05.01", "01-05-2024", "24-05-01",
    "2024-5-1 10:20:30", "2024-5-1T10:20", "2024-5-1T24:00:00", "2024-5-1T10:60:00",
    "2024-5-1T10:20:60", "2024-5-1T10:20:61", "1714557600", "1714557600000", "nan", "-",
    "T", "2024-W", "+2024-05-01", "２０２４", "2024_05_01",
])
def test_what_is_not_a_day(text):
    assert _as_date(text) is None


def test_a_leap_day_only_in_a_leap_year():
    assert _as_date("2024-02-29") == dt.date(2024, 2, 29)
    assert _as_date("29.02.2024") == dt.date(2024, 2, 29)
    assert _as_date("2100-02-29") is None and _as_date("2000-02-29") == dt.date(2000, 2, 29)
    assert _as_date("0001-01-01") == dt.date(1, 1, 1)
    assert _as_date("9999-12-31") == dt.date(9999, 12, 31)


def test_digits_of_another_script_are_digits():
    """``strptime`` takes any decimal digit where its pattern says "a digit": the four of
    a year, and the second of a day. Where the pattern names the digits it means, as for
    a month, they are the ASCII ones."""
    assert _as_date("٢٠٢٤-05-01") == D
    assert _as_date("２０２４/05/01") == D
    assert _as_date("1٥.05.2024") == dt.date(2024, 5, 15)
    assert _as_date("2024-5-1T1１:２:３") == D
    assert _as_date("٠١.05.2024") is None, "a day that begins with 0 has an ASCII 0"
    assert _as_date("2024-٠٥-01") is None and _as_date("2024-05-٠١") is None


@py313
@pytest.mark.parametrize("text,want", [
    ("20240501", D), ("20240501T102030", D), ("20240501 1020", D), ("20240501T10", D),
    ("2024-W18-3", D), ("2024W183", D), ("2024-W18", dt.date(2024, 4, 29)),
    ("2024W18", dt.date(2024, 4, 29)), ("2024-W18-3T10:20", D), ("2024W183T1020", D),
    ("2020-W53-7", dt.date(2021, 1, 3)), ("2024-W01-1", dt.date(2024, 1, 1)),
    ("2021-W01-1", dt.date(2021, 1, 4)), ("0001-W01-1", dt.date(1, 1, 1)),
    ("20240501T102030Z", D), ("20240501T102030+0200", D), ("20240501T102030.5-02", D),
    ("20240501T10:20:30,123456789", D), ("20240501x10", D), ("20240501é10:20", D),
    ("20240501\U0001f60010:20", D), ("20240501T10.5", D), ("20240501T235959+23:59:59.999999", D),
    ("20240501T235959-23:59:59.999999", D), ("20240501T10:20+00:99", D),
    ("20240501T10:20:30:12", D), ("20240501T10203012", D), ("20240501T10:20:30\x00", D),
    ("20240501T10+00:00:00.5", D), ("2024-W18-3-10", D), ("20240501T10:20 +02:00", D),
    ("20240501Z", D), ("2024-W18-3Z", D), ("20240501ZZ", D),
])
def test_what_the_iso_reader_of_python_3_13_reads(text, want):
    """Basic and week dates, any one character before the clock, fractions, offsets. None
    of these is a day in its first ten characters, so each comes through
    ``datetime.fromisoformat``. A ``Z`` is made ``+00:00`` first, wherever it stands: after
    a day with no clock its ``+`` is the one character, and the offset is read as the
    clock."""
    assert _as_date(text) == want


@py313
@pytest.mark.parametrize("text", [
    "20240501T", "20240501T1", "20240501T10:2", "20240501T240000", "20240501T24:00",
    "20240501T106000", "20240501T102060", "20240501T10:20:30.", "20240501T10:20+",
    "20240501T10:20+5", "20240501T10:20+24:00", "20240501T10:20-24:00", "20240501T10:20z",
    "20240501T10:20  +02:00", "20240501TT10", "2024-W53-1", "2024-W00-1", "2024-W18-0",
    "2024-W18-8", "2024-W1-1", "2024W18-3", "2024-W183", "2024-122", "2024122", "202405",
    "20240532", "20241301", "00000101", "2024050", "20240501T10:20:30+02:00:00:00x",
    "20240501T10:2030", "20240501T1020:30", "20240501T10:20\x00x", "9999-W52-7",
    "20240501TZ", "2024-W18-3z",
])
def test_what_the_iso_reader_of_python_3_13_refuses(text):
    """Hour 24, an offset of a whole day, a lower-case z, ordinal dates and a week 53 the
    year does not have."""
    assert _as_date(text) is None


@py313
def test_half_a_surrogate_pair_is_read_only_where_the_clock_begins():
    assert _as_date("20240501\ud80010:20") == D
    assert _as_date("2024050\ud8001") is None
    assert _as_date("20240501T10:20\ud800") is None
    assert _as_date("2024-05-01\ud800") == D, "the first ten characters were enough"


def test_any_text_is_a_day_or_is_not_and_never_an_error():
    """Sixteen hundred strings a keyboard slip away from a real one."""
    rng = random.Random(20261209)
    seeds = ["2024-05-01", "2024/05/01", "01.05.2024", "2024-05-01T10:20:30", "20240501",
             "2024-W18-3", "2024W183", "20240501T102030.123456+02:00", "2024-5-1T1:2:3",
             "20240501T10:20:30Z", "2024-W18-3T10:20:30-05:30", "1.5.2024"]
    alphabet = "0123456789-/.:TWZ+, t"
    seen = 0
    for n in range(1600):
        text = list(seeds[n % len(seeds)])
        for _ in range(rng.choice((1, 1, 1, 2, 3))):
            at = rng.randrange(len(text) + 1)
            edit = rng.randrange(3)
            if edit == 0 and at < len(text):
                text[at] = rng.choice(alphabet)
            elif edit == 1:
                text.insert(at, rng.choice(alphabet))
            elif at < len(text):
                del text[at]
        got = _as_date("".join(text))
        assert got is None or type(got) is dt.date
        seen += got is not None
    assert 0 < seen < 1600


# -- CSV -----------------------------------------------------------------------------------


def test_a_csv_of_days_and_coordinates(tmp_path):
    path = put(tmp_path, "track.csv", "date,lat,lon,city,country\n"
               "2024-05-01,48.1374,11.5755,Munich,Germany\n"
               "2024-05-02,47.3769,8.5417,Zürich,Switzerland\n")
    track = load(path)
    assert rows(track) == [(day(1), 48.1374, 11.5755), (day(2), 47.3769, 8.5417)]
    assert [(p.place, p.country, p.source, p.weight) for p in track.points] == [
        ("Munich", "Germany", "csv:track.csv", 1), ("Zürich", "Switzerland", "csv:track.csv", 1)]
    assert track.origin == str(path) and track.skipped == 0
    assert track.span == (day(1), day(2)) and len(track) == 2


@pytest.mark.parametrize("header", [
    "date,lat,lon", "Date,Lat,Lon", "DATE,LATITUDE,LONGITUDE", " date , lat , lon ",
    "day,y,x", "timestamp,latitude,lng", "time,lat,long", "When,Y,X", " date ,lat,lon",
    '"date","lat","lon"',
])
def test_the_columns_are_found_by_their_usual_names(tmp_path, header):
    track = load(put(tmp_path, "t.csv", header + "\n2024-05-01,1.5,2.5\n"))
    assert rows(track) == [(D, 1.5, 2.5)] and track.skipped == 0


def test_the_first_name_on_the_list_wins_and_not_the_first_column(tmp_path):
    """``date`` before ``day`` before ``timestamp``; ``lat`` before ``y``; ``lon`` before
    ``x``; ``city`` before ``name``."""
    path = put(tmp_path, "t.csv", "name,x,y,timestamp,day,lon,lat,date,city\n"
               "a name,9,8,2024-05-09,2024-05-08,2.5,1.5,2024-05-01,A City\n")
    (p,) = load(path).points
    assert (p.date, p.lat, p.lon, p.place) == (D, 1.5, 2.5, "A City")


def test_of_two_columns_with_one_name_the_last_is_read(tmp_path):
    path = put(tmp_path, "t.csv", "date,lat,lon,Date,LAT\n2024-05-09,9,2.5,2024-05-01,1.5\n")
    assert rows(load(path)) == [(D, 1.5, 2.5)]


def test_a_short_row_empties_a_column_named_twice(tmp_path):
    """The second ``date`` is missing from a row of three, and the first, which the row
    does give, is not read in its place. The row has a coordinate, so it is counted."""
    path = put(tmp_path, "t.csv", "date,lat,lon,date\n2024-05-01,1.5,2.5\n"
               "2024-05-09,3.5,4.5,2024-05-02\n")
    track = load(path)
    assert rows(track) == [(day(2), 3.5, 4.5)] and track.skipped == 1


def test_a_byte_order_mark_is_not_part_of_the_first_name(tmp_path):
    track = load(put(tmp_path, "t.csv", b"\xef\xbb\xbfdate,lat,lon\r\n2024-05-01,1.5,2.5\r\n"))
    assert rows(track) == [(D, 1.5, 2.5)]


def test_quotes_commas_and_lines_inside_a_field(tmp_path):
    path = put(tmp_path, "t.csv", 'date,lat,lon,place,country\n'
               '2024-05-01,1.5,2.5,"Frankfurt, Main","a ""free"" state"\n'
               '2024-05-02,"3.5","4.5","two\nlines\r\nand three",x\n'
               '2024-05-03,5.5,6.5,"closed"and on,"then,"\n'
               '2024-05-04,7.5,8.5,not "quoted" here, "nor here"\n')
    track = load(path)
    assert [p.place for p in track.points] == [
        "Frankfurt, Main", "two\nlines\r\nand three", "closedand on", 'not "quoted" here']
    assert [p.country for p in track.points] == ['a "free" state', "x", "then,", ' "nor here"']
    assert track.skipped == 0


@pytest.mark.parametrize("ending", ["\n", "\r\n", "\r"])
def test_every_line_ending_and_none_at_the_end(tmp_path, ending):
    lines = ["date,lat,lon", "2024-05-01,1.5,2.5", "", "2024-05-02,3.5,4.5"]
    for text in (ending.join(lines), ending.join(lines) + ending, ending.join(lines) + ending * 3):
        track = load(put(tmp_path, "t.csv", text))
        assert rows(track) == [(day(1), 1.5, 2.5), (day(2), 3.5, 4.5)] and track.skipped == 0


def test_a_quote_left_open_takes_the_rest_of_the_file(tmp_path):
    path = put(tmp_path, "t.csv", 'date,lat,lon,place\n2024-05-01,1.5,2.5,"open\n'
               '2024-05-02,3.5,4.5,x\n')
    (p,) = load(path).points
    assert p.place == "open\n2024-05-02,3.5,4.5,x\n"


def test_skipped_counts_the_rows_that_said_something_and_could_not_be_read(tmp_path):
    path = put(tmp_path, "t.csv", "\n".join([
        "date,lat,lon,place",
        "2024-05-01,1.5,2.5,ok",
        "not a day,1.5,2.5,counted",
        "2024-05-02,north,2.5,counted",
        "2024-05-02,1.5,,counted",
        "2024-05-02",                      # a short row: no latitude at all, counted
        ",,,only a place is not something said",
        ",,",
        " ,\t, ",
        "",
        "2024-05-03,3.5,4.5,ok,and,more,than,the,header",
        ",1.5,2.5,counted",
        "2024-02-30,1.5,2.5,counted",
    ]) + "\n")
    track = load(path)
    assert rows(track) == [(day(1), 1.5, 2.5), (day(3), 3.5, 4.5)]
    assert track.skipped == 6


@pytest.mark.parametrize("text,want", [
    ("1.5", 1.5), (" 1.5 ", 1.5), ("\t1.5", 1.5), ("+1.5", 1.5), ("-1.5", -1.5), ("1", 1.0),
    ("1.", 1.0), (".5", 0.5), ("-.5", -0.5), ("1e1", 10.0), ("1E1", 10.0), ("1e+1", 10.0),
    ("15e-1", 1.5), ("1_0.2_5", 10.25), ("1_0e0_1", 100.0), ("0048.5", 48.5),
    ("48.137400000000000001", 48.1374), ("٤٨.٥", 48.5), ("４８.５", 48.5), ("1.5 ", 1.5),
    ("　1.5", 1.5), ("179.99999999999999", 180.0), ("1e-400", 0.0),
    ("0.1", 0.1), ("4.9e-324", 5e-324), ("1.7976931348623157e308", 1.7976931348623157e308),
    ("9007199254740993", 9007199254740992.0),
    ("123456789012345678901234567890", 1.2345678901234568e29),
])
def test_a_coordinate_as_python_reads_a_float(tmp_path, text, want):
    track = load(put(tmp_path, "t.csv", f"date,lat,lon\n2024-05-01,{text},2.5\n"))
    assert rows(track) == [(D, want, 2.5)] and track.skipped == 0


@pytest.mark.parametrize("text", [
    "", " ", "north", '"1,5"', "1.5.2", "1 5", "0x10", "1e", "1e+", "e1", ".", "+", "-",
    "+-1", "1__0", "_1", "1_", "1_.5", "1._5", "1e_1", "1_e1", "1.5°", "N48.1", "48°08'",
    "1.5\x00", "\x1c1.5", "1d5", "infinit", "nan()", "−1.5", "1.5f", "١.5x",
])
def test_what_is_not_a_coordinate_makes_the_row_one_that_was_skipped(tmp_path, text):
    track = load(put(tmp_path, "t.csv", f"date,lat,lon\n2024-05-01,{text},2.5\n"))
    assert rows(track) == [] and track.skipped == 1


def test_a_decimal_comma_is_two_columns(tmp_path):
    """Nothing can tell 48,1374 from two fields. The row is read, and is wrong: the
    longitude is what stood after the comma."""
    track = load(put(tmp_path, "t.csv", "date,lat,lon\n2024-05-01,48,1374,11,5755\n"))
    assert rows(track) == [(D, 48.0, 1374.0)] and track.skipped == 0


@pytest.mark.parametrize("text", ["nan", "NaN", "-nan", "inf", "-inf", "Infinity", "+INF", "1e400"])
def test_a_coordinate_that_is_not_a_number_on_the_earth_is_still_read(tmp_path, text):
    """``float`` reads them, and nothing here asks whether a latitude can be one. What
    comes out is not finite, or is far off the map: the resolver finds no region for it."""
    track = load(put(tmp_path, "t.csv", f"date,lat,lon\n2024-05-01,{text},999\n"))
    (p,) = track.points
    assert p.lat != p.lat or abs(p.lat) == float("inf")
    assert p.lon == 999.0 and track.skipped == 0


@pytest.mark.parametrize("content,saw", [
    ("", "[]"), ("\n", "[]"), ("\n\ndate,lat,lon\n", "[]"), ("date,lat\n1,2\n", "['date', 'lat']"),
    ("lat,lon\n", "['lat', 'lon']"), ("date;lat;lon\n", "['date;lat;lon']"),
    ("date\tlat\tlon\n", "['date\\tlat\\tlon']"),
    ("latitude,when,it's\n", """['latitude', 'when', "it's"]"""),
    ("date ,lat,\"lon\ngitude\"\n", "['date ', 'lat', 'lon\\ngitude']"),
    ("dates,lats,lons\n", "['dates', 'lats', 'lons']"),
    ("Datë,lat,lon\n", "['Datë', 'lat', 'lon']"),
])
def test_a_csv_without_its_three_columns_is_refused_and_says_what_it_saw(tmp_path, content, saw):
    path = put(tmp_path, "t.csv", content)
    with pytest.raises(ValueError) as e:
        load(path)
    assert str(e.value) == f"{path}: need date, lat and lon columns; saw {saw}"


def test_a_header_and_no_rows_is_a_track_with_nothing_in_it(tmp_path):
    track = load(put(tmp_path, "t.csv", "date,lat,lon\n"))
    assert track.points == [] and track.skipped == 0 and track.span is None


def test_a_csv_that_is_not_utf8_is_an_error_and_not_a_shorter_track(tmp_path):
    path = put(tmp_path, "t.csv",
               "date,lat,lon,city\n2024-05-01,1.5,2.5,Zürich\n".encode("latin-1"))
    with pytest.raises(UnicodeDecodeError):
        load(path)
    cut = put(tmp_path, "cut.csv", "date,lat,lon,city\n2024-05-01,1.5,2.5,Zü".encode()[:-1])
    with pytest.raises(UnicodeDecodeError):
        load(cut)


@py313
def test_the_header_is_judged_before_the_rest_of_a_long_file_is_read(tmp_path):
    """The file is decoded 8192 bytes at a time. A header that will not do is refused
    before bytes further on are looked at; within its own piece, they are found first."""
    far = put(tmp_path, "far.csv", b"a,b\n" + b"x" * 9000 + b"\xff\n")
    with pytest.raises(ValueError, match="need date, lat and lon columns; saw \\['a', 'b'\\]"):
        load(far)
    near = put(tmp_path, "near.csv", b"a,b\n" + b"x" * 900 + b"\xff\n")
    with pytest.raises(UnicodeDecodeError):
        load(near)
    good = put(tmp_path, "good.csv", b"date,lat,lon\n" + b"2024-05-01,1.5,2.5\n" * 600 + b"\xff")
    with pytest.raises(UnicodeDecodeError):
        load(good)


@py313
def test_two_bytes_of_a_byte_order_mark_are_an_empty_file(tmp_path):
    with pytest.raises(ValueError, match="saw \\[\\]"):
        load(put(tmp_path, "t.csv", b"\xef\xbb"))
    with pytest.raises(UnicodeDecodeError):
        load(put(tmp_path, "t.csv", b"\xef\xbbdate,lat,lon\n"))


def test_a_field_too_long_for_the_csv_reader_is_an_error(tmp_path):
    limit = csv.field_size_limit()
    ok = put(tmp_path, "ok.csv", "date,lat,lon,place\n2024-05-01,1.5,2.5," + "x" * limit + "\n")
    assert len(load(ok).points[0].place) == limit
    with pytest.raises(csv.Error):
        load(put(tmp_path, "long.csv",
                 "date,lat,lon,place\n2024-05-01,1.5,2.5," + "x" * (limit + 1)))


@py313
def test_a_nul_is_a_character_like_another(tmp_path):
    track = load(put(tmp_path, "t.csv", "date,lat,lon,place\n2024-05-01,1.5,2.5,a\x00b\n"
                     "2024-05-02,1.5\x00,2.5,\n"))
    assert [p.place for p in track.points] == ["a\x00b"] and track.skipped == 1


def test_a_long_csv_is_read_whole(tmp_path):
    """Longer than one piece of the decoder, with a character of several bytes across
    every boundary there can be."""
    lines = ["date,lat,lon,city"]
    start = dt.date(2020, 1, 1)
    for n in range(900):
        d = start + dt.timedelta(days=n)
        lines.append(f"{d.isoformat()},{n / 8 - 50},{n / 4 - 100},Zürich–{'é' * (n % 7)}{n}")
    for ending in ("\n", "\r\n", "\r"):
        track = load(put(tmp_path, "t.csv", ending.join(lines) + ending))
        assert len(track) == 900 and track.skipped == 0
        assert track.points[899].place == "Zürich–ééé899"
        assert track.span == (start, start + dt.timedelta(days=899))


# -- GPX -----------------------------------------------------------------------------------

GPX11 = ('<?xml version="1.0" encoding="UTF-8"?>\n'
         '<gpx version="1.1" creator="test" xmlns="http://www.topografix.com/GPX/1/1">\n{}</gpx>\n')


def pt(lat, lon, when: str | None = "2024-05-01T08:00:00Z", tag: str = "trkpt", extra: str = ""):
    time = "" if when is None else f"<time>{when}</time>"
    return f'<{tag} lat="{lat}" lon="{lon}"><ele>5</ele>{time}{extra}</{tag}>\n'


def seg(*points: str) -> str:
    return "<trk><trkseg>\n" + "".join(points) + "</trkseg></trk>\n"


def test_a_gpx_track_is_one_point_a_day_the_middle_fix_with_the_others_as_its_weight(tmp_path):
    path = put(tmp_path, "walk.gpx", GPX11.format(seg(
        pt(48.3, 11.1, "2024-05-02T09:00:00Z"),
        pt(48.5, 11.5), pt(48.1, 11.9), pt(48.9, 11.2), pt(48.2, 11.3), pt(48.7, 11.0),
        pt(48.4, 11.4, "2024-05-02T10:00:00Z"))))
    track = load(path)
    assert [(p.date, p.lat, p.lon, p.weight, p.source, p.place) for p in track.points] == [
        (day(1), 48.5, 11.5, 5, "gpx:walk.gpx", ""), (day(2), 48.4, 11.4, 2, "gpx:walk.gpx", "")]
    assert track.origin == str(path) and track.skipped == 0


def test_the_middle_fix_is_the_middle_by_latitude_then_longitude(tmp_path):
    """Not the middle in time. Of an even number it is the upper one."""
    fixes = [(3.0, 9.0), (1.0, 5.0), (2.0, 7.0), (2.0, 6.0)]
    track = load(put(tmp_path, "t.gpx", GPX11.format(seg(*(pt(a, b) for a, b in fixes)))))
    (p,) = track.points
    assert (p.lat, p.lon, p.weight) == (2.0, 7.0, 4)


def test_the_days_come_out_in_order_whatever_the_file_has(tmp_path):
    track = load(put(tmp_path, "t.gpx", GPX11.format(seg(
        pt(3.5, 1, "2024-05-03"), pt(1.5, 1, "2024-05-01"),
        pt(2.5, 1, "2024-05-02T23:59:59+02:00")))))
    assert rows(track) == [(day(1), 1.5, 1.0), (day(2), 2.5, 1.0), (day(3), 3.5, 1.0)]


@pytest.mark.parametrize("doc", [
    '<gpx>{}</gpx>',
    '<gpx xmlns="http://www.topografix.com/GPX/1/0" version="1.0">{}</gpx>',
    '<g:gpx xmlns:g="http://www.topografix.com/GPX/1/1">{}</g:gpx>',
    '<?xml version="1.0" encoding="ISO-8859-1"?><gpx><metadata><name>Z\xfcrich</name></metadata>'
    '{}</gpx>',
    '﻿<gpx>{}</gpx>',
    '<!-- a comment first --><gpx><!-- and inside -->{}</gpx><!-- and after -->',
    '<!DOCTYPE gpx><gpx>{}</gpx>',
    '<?xml version="1.1"?><gpx xmlns="gpx/1/1">{}</gpx>',
    '<gpx xmlns="not a uri %%" xml:lang="!!" xml:space="x">{}</gpx>',
])
def test_with_a_namespace_without_one_and_with_a_prefix(tmp_path, doc):
    body = ('<trk><trkseg><trkpt lat="1.5" lon="2.5"><time>2024-05-01T08:00:00Z</time></trkpt>'
            '</trkseg></trk>')
    if "g:gpx" in doc:
        body = body.replace("<t", "<g:t").replace("</t", "</g:t")
    content = doc.format(body)
    path = put(tmp_path, "t.gpx", content.encode("latin-1") if "8859" in doc else content)
    assert rows(load(path)) == [(D, 1.5, 2.5)]
    assert rows(load_every(path)) == [(D, 1.5, 2.5)]


@pytest.mark.parametrize("encoding,declared,space", [
    ("iso-8859-1", "ISO-8859-1", "\xa0"), ("iso-8859-1", "latin-1", "\xa0"),
    ("iso-8859-1", "Latin1", "\xa0"), ("utf-8", "utf-8", "　"), ("utf-8", "UTF-8", "\xa0"),
    ("utf-8-sig", None, " "), ("utf-16", "UTF-16", "　"), ("utf-16", None, "\xa0"),
    ("utf-16-le", None, "　"), ("utf-16-be", None, "　"), ("utf-16-le", "utf-16le", "\xa0"),
    ("utf-16-be", "UTF-16BE", "\xa0"), ("ascii", "us-ascii", ""), ("ascii", "ASCII", ""),
])
def test_a_gpx_in_the_encoding_it_declares(tmp_path, encoding, declared, space):
    """Latin-1 by its names, ASCII, UTF-8 and UTF-16 with a byte-order mark or without.
    The latitude ends in a space that is not ASCII, which only the right decoding makes
    a space."""
    head = f'<?xml version="1.0" encoding="{declared}"?>\n' if declared else ""
    doc = head + "<gpx>" + pt("1.5" + space, 2.5) + "</gpx>"
    path = put(tmp_path, "t.gpx", doc.encode(encoding))
    assert rows(load(path)) == [(D, 1.5, 2.5)] and rows(load_every(path)) == [(D, 1.5, 2.5)]


@pytest.mark.parametrize("encoding,declared", [
    ("iso-8859-1", None), ("iso-8859-1", "utf-8"), ("iso-8859-1", "us-ascii"),
    ("utf-8", "us-ascii"), ("utf-8", "UTF-16"), ("utf-16", "utf-8"), ("utf-16", "ISO-8859-1"),
    ("utf-16-be", "utf-16le"), ("utf-16-le", "UTF-16BE"), ("utf-32", None), ("utf-32-le", None),
])
def test_bytes_that_are_not_in_the_encoding_the_document_says(tmp_path, encoding, declared):
    head = f'<?xml version="1.0" encoding="{declared}"?>' if declared else ""
    doc = head + "<gpx><name>Zürich</name>" + pt(1.5, 2.5) + "</gpx>"
    path = put(tmp_path, "t.gpx", doc.encode(encoding))
    for read in (load, load_every):
        with pytest.raises(ET.ParseError):
            read(path)


def test_waypoints_and_route_points_with_a_time_are_points_too(tmp_path):
    path = put(tmp_path, "t.gpx", GPX11.format(
        pt(1.5, 1, "2024-05-01", "wpt") + "<rte>" + pt(2.5, 2, "2024-05-02", "rtept") + "</rte>"
        + seg(pt(3.5, 3, "2024-05-03"))))
    want = [(day(1), 1.5, 1.0), (day(2), 2.5, 2.0), (day(3), 3.5, 3.0)]
    assert rows(load(path)) == want and rows(load_every(path)) == want


def test_a_bookmark_with_no_time_is_not_a_fix_that_could_not_be_read(tmp_path):
    """A waypoint or a route point with no time is a bookmark or a plan, in both readers.
    A track point with none was a fix, and ``load_every`` counts it; ``load`` passes it
    by."""
    path = put(tmp_path, "t.gpx", GPX11.format(
        pt(1.5, 1, None, "wpt") + "<rte>" + pt(2.5, 2, None, "rtept") + "</rte>"
        + seg(pt(3.5, 3, None), pt(4.5, 4, "2024-05-01"))))
    assert rows(load(path)) == [(D, 4.5, 4.0)] and load(path).skipped == 0
    every = load_every(path)
    assert rows(every) == [(D, 4.5, 4.0)] and every.skipped == 1


def test_a_fix_that_cannot_be_read_is_counted_by_load_every_only(tmp_path):
    bad = [
        '<trkpt lat="north" lon="2"><time>2024-05-01</time></trkpt>',
        '<trkpt lon="2"><time>2024-05-01</time></trkpt>',
        '<trkpt lat="1"><time>2024-05-01</time></trkpt>',
        '<trkpt lat="" lon="2"><time>2024-05-01</time></trkpt>',
        '<trkpt lat="1" lon="2"><time>some day</time></trkpt>',
        '<trkpt lat="1" lon="2"><time></time></trkpt>',
        '<trkpt lat="1" lon="2"><time/></trkpt>',
        '<trkpt lat="1" lon="2"><time> </time></trkpt>',
        '<trkpt lat="1" lon="2"/>',
        '<wpt lat="1,5" lon="2"><time>2024-05-01</time></wpt>',
        '<rtept lat="1" lon="2"><time>2024-05</time></rtept>',
        '<trkpt LAT="1" LON="2"><time>2024-05-01</time></trkpt>',
        '<trkpt xmlns:a="urn:a" a:lat="1" a:lon="2"><time>2024-05-01</time></trkpt>',
    ]
    path = put(tmp_path, "t.gpx", "<gpx>" + "".join(bad) + pt(1.5, 2.5) + "</gpx>")
    assert rows(load(path)) == [(D, 1.5, 2.5)] and load(path).skipped == 0
    every = load_every(path)
    assert rows(every) == [(D, 1.5, 2.5)] and every.skipped == len(bad)


def test_only_a_time_that_is_the_points_own_child_dates_it(tmp_path):
    inside = '<extensions><time>2024-05-09</time></extensions>'
    path = put(tmp_path, "t.gpx", "<gpx><time>2024-05-08</time><metadata><time>2024-05-07</time>"
               "</metadata>" + seg(pt(1.5, 2.5, None, extra=inside),
                                   pt(3.5, 4.5, "2024-05-01", extra=inside)) + "</gpx>")
    assert rows(load(path)) == [(D, 3.5, 4.5)]
    every = load_every(path)
    assert rows(every) == [(D, 3.5, 4.5)] and every.skipped == 1


def test_of_two_times_in_one_point_the_readers_do_not_take_the_same(tmp_path):
    """``load`` takes the last time that has any text, and ``load_every`` the last, text or
    none."""
    def two(lat, first, second):
        return f'<trkpt lat="{lat}" lon="1"><time>{first}</time><time>{second}</time></trkpt>'
    path = put(tmp_path, "t.gpx", "<gpx>" + two(1.5, "2024-05-01", "2024-05-02")
               + two(2.5, "2024-05-03", "some day") + two(3.5, "some day", "2024-05-04")
               + two(4.5, "2024-05-05", "") + "</gpx>")
    assert rows(load(path)) == [(day(2), 1.5, 1.0), (day(4), 3.5, 1.0), (day(5), 4.5, 1.0)]
    every = load_every(path)
    assert rows(every) == [(day(2), 1.5, 1.0), (day(4), 3.5, 1.0)] and every.skipped == 2


def test_the_text_of_a_time_is_what_comes_before_its_first_element(tmp_path):
    """A comment, an instruction or a CDATA section does not end it. An element does."""
    times = ["2024-<!-- c -->05-01", "2024-05<?pi x?>-01", "<![CDATA[2024-05-01]]>",
             "2024-05-<![CDATA[01]]>T08:00:00Z", "2024-05-01<b/>T08", "&#50;024-05-01",
             " 2024-05-01\n", "2024-05-0<b/>1"]
    path = put(tmp_path, "t.gpx", "<gpx>" + "".join(
        f'<trkpt lat="{n}.5" lon="1"><time>{t}</time></trkpt>' for n, t in enumerate(times))
        + "</gpx>")
    every = load_every(path)
    assert rows(every) == [(D, n + 0.5, 1.0) for n in range(7)] and every.skipped == 1


def test_every_distinct_place_of_a_day_and_each_once(tmp_path):
    path = put(tmp_path, "t.gpx", GPX11.format(seg(
        pt(1.5, 2.5), pt(3.5, 4.5), pt(1.5, 2.5), pt(1.5, 2.5, "2024-05-02"), pt(3.5, 4.5),
        pt(0.0, 1), pt(-0.0, 1), pt("1.50", "2.5e0"))))
    every = load_every(path)
    assert rows(every) == [(day(1), 1.5, 2.5), (day(1), 3.5, 4.5), (day(2), 1.5, 2.5),
                           (day(1), 0.0, 1.0)]
    assert [(p.source, p.weight, p.place) for p in every.points] == [("t.gpx", 1, "")] * 4
    assert every.origin == str(path) and every.skipped == 0
    assert [(p.lat, p.lon, p.weight) for p in load(path).points] == [(1.5, 2.5, 7), (1.5, 2.5, 1)]


def test_a_coordinate_that_is_not_a_number_is_kept_apart_in_a_gpx(tmp_path):
    """Two fixes at ``nan`` are not one place, and where they fall in the order of a day
    is Python's own sort of a list that has no order."""
    lats = ["2", "nan", "1", "nan", "3"]
    path = put(tmp_path, "t.gpx", "<gpx>" + "".join(pt(v, 1) for v in lats) + "</gpx>")
    every = load_every(path)
    assert len(every) == 5 and [p.lat for p in every.points if p.lat == p.lat] == [2.0, 1.0, 3.0]
    (p,) = load(path).points
    assert (p.lat, p.weight) == (1.0, 5)


def test_the_xml_suffix_is_read_as_a_gpx(tmp_path):
    path = put(tmp_path, "export.XML", "<gpx>" + pt(1.5, 2.5) + "</gpx>")
    assert rows(load(path)) == [(D, 1.5, 2.5)] and load(path).points[0].source == "gpx:export.XML"
    assert load_every(path).points[0].source == "export.XML"


@pytest.mark.parametrize("content", [
    "", " ", "not xml", "<gpx>", "<gpx></gpy>", "<gpx/><gpx/>", "<gpx/>trailing",
    "<gpx><trkpt></gpx>",
    '<gpx a="1" a="2"/>', "<g:gpx/>", '<gpx><trkpt a:lat="1"/></gpx>', "<gpx>&nbsp;</gpx>",
    "<gpx>\x00</gpx>", " <?xml version='1.0'?><gpx/>", "<gpx><![CDATA[open</gpx>",
    "<gpx>a < b</gpx>",
    "<gpx>&</gpx>", "{}", "date,lat,lon\n",
])
def test_what_is_not_xml_is_an_error_in_both_readers(tmp_path, content):
    path = put(tmp_path, "t.gpx", content)
    for read in (load, load_every):
        with pytest.raises(ET.ParseError):
            read(path)


def test_a_gpx_with_nothing_dated_is_an_empty_track(tmp_path):
    path = put(tmp_path, "t.gpx", GPX11.format("<metadata><name>empty</name></metadata>"))
    for read in (load, load_every):
        track = read(path)
        assert track.points == [] and track.skipped == 0 and track.span is None


def test_a_day_of_many_fixes(tmp_path):
    """A logger writing once a minute: 300 fixes a day, more than the short sort takes."""
    rng = random.Random(7)
    fixes = [(round(48 + rng.random(), 5), round(11 + rng.random(), 5)) for _ in range(300)]
    path = put(tmp_path, "t.gpx", "<gpx>" + "".join(pt(a, b) for a, b in fixes) + "</gpx>")
    (p,) = load(path).points
    assert (p.lat, p.lon) == sorted(fixes)[150] and p.weight == 300
    assert len(load_every(path)) == len(set(fixes))


# -- GeoJSON -------------------------------------------------------------------------------


def feature(when="2024-05-01", coordinates=(10.5, 1.25), kind="Point", **props):
    if when is not None:
        props = {"date": when, **props}
    return {"type": "Feature", "properties": props,
            "geometry": {"type": kind, "coordinates": coordinates}}


def geo(tmp_path, doc, name="t.geojson"):
    return put(tmp_path, name, json.dumps(doc))


def test_a_feature_collection_is_longitude_first(tmp_path):
    path = geo(tmp_path, {"type": "FeatureCollection", "features": [
        feature("2024-05-01", [11.5755, 48.1374], name="Munich"),
        feature("2024-05-02T10:00:00Z", [8.5417, 47.3769, 408.0])]})
    track = load(path)
    assert rows(track) == [(day(1), 48.1374, 11.5755), (day(2), 47.3769, 8.5417)]
    assert [(p.place, p.country, p.source, p.weight) for p in track.points] == [
        ("Munich", "", "geojson:t.geojson", 1), ("", "", "geojson:t.geojson", 1)]
    assert track.origin == str(path) and track.skipped == 0
    every = load_every(path)
    assert rows(every) == rows(track)
    assert [(p.place, p.source) for p in every.points] == [("", "t.geojson")] * 2


def test_a_bare_list_of_features_is_read_by_load_every_and_not_yet_by_load(tmp_path):
    """``load`` asks the list for ``.get`` before it looks at what it was given. It is
    written to take a list, and does not: until that is put right this is what happens."""
    path = geo(tmp_path, [feature(), feature("2024-05-02", [3.5, 4.5])], "t.json")
    assert rows(load_every(path)) == [(day(1), 1.25, 10.5), (day(2), 4.5, 3.5)]
    with pytest.raises(AttributeError):
        load(path)


@pytest.mark.parametrize("key", ["date", "time", "timestamp", "startTime", "endTime"])
def test_the_day_is_under_any_of_five_names(tmp_path, key):
    path = geo(tmp_path, {"features": [feature(None, **{key: "2024-05-01T12:00:00+02:00"})]})
    assert rows(load(path)) == [(D, 1.25, 10.5)] and rows(load_every(path)) == [(D, 1.25, 10.5)]


def test_the_first_name_that_gives_a_day_is_the_day_for_load(tmp_path):
    """One that is empty, zero or no day is passed over. ``load_every`` takes all that are
    given, and counts the feature if one of them could not be read."""
    path = geo(tmp_path, {"features": [
        feature("", time=0, timestamp="no day", startTime="2024-05-01", endTime="2024-05-03"),
        feature("2024-05-05", time="2024-05-06")]})
    assert rows(load(path)) == [(day(1), 1.25, 10.5), (day(5), 1.25, 10.5)]
    every = load_every(path)
    assert [p.date for p in every.points] == [day(1), day(2), day(3), day(5), day(6)]
    assert every.skipped == 1


def test_with_no_properties_the_feature_itself_is_asked(tmp_path):
    """Google's newer exports. With ``properties`` there and empty, nothing is."""
    path = geo(tmp_path, {"features": [
        {"date": "2024-05-01", "name": "Flat", "geometry": {"coordinates": [10.5, 1.25]}},
        {"date": "2024-05-02", "properties": None, "geometry": {"coordinates": [10.5, 1.25]}},
        {"date": "2024-05-03", "properties": {}, "geometry": {"coordinates": [10.5, 1.25]}}]})
    track = load(path)
    assert [(p.date, p.place) for p in track.points] == [(D, "Flat")] and track.skipped == 0
    every = load_every(path)
    assert rows(every) == [(D, 1.25, 10.5)] and every.skipped == 2


@pytest.mark.parametrize("name,place", [
    ("Zürich", "Zürich"), ("", ""), (5, "5"), (1.5, "1.5"), (True, "True"), (None, "None"),
    (["a", 1], "['a', 1]"), ({"en": "it's"}, "{'en': \"it's\"}"), (1e22, "1e+22"), (-0.0, "-0.0"),
])
def test_a_name_that_is_not_text_is_written_as_python_writes_it(tmp_path, name, place):
    """``null`` included: the place of a feature named ``null`` is ``None``, in letters."""
    (p,) = load(geo(tmp_path, {"features": [feature(name=name)]})).points
    assert p.place == place
    (q,) = load(geo(tmp_path, {"features": [feature()]})).points
    assert q.place == ""


@pytest.mark.parametrize("when", [20240501, "20240501", " 2024-05-01 ", "2024/05/01", "01.05.2024"])
def test_a_day_that_is_not_in_the_usual_spelling(tmp_path, when):
    if type(when) is int or when == "20240501":
        if sys.version_info < (3, 11):
            pytest.skip("the basic format is read from Python 3.11 on")
    path = geo(tmp_path, {"features": [feature(when)]})
    assert rows(load(path)) == [(D, 1.25, 10.5)] and rows(load_every(path)) == [(D, 1.25, 10.5)]


@pytest.mark.parametrize("when", [
    True, 1.5, ["2024-05-01"], {"date": "2024-05-01"}, "no day", 1714557600])
def test_a_feature_whose_day_cannot_be_read(tmp_path, when):
    path = geo(tmp_path, {"features": [feature(when), feature()]})
    assert rows(load(path)) == [(D, 1.25, 10.5)] and load(path).skipped == 0
    every = load_every(path)
    assert rows(every) == [(D, 1.25, 10.5)] and every.skipped == 1


@pytest.mark.parametrize("when", [None, "", 0, False, [], {}])
def test_a_feature_with_no_day_is_counted_by_load_every(tmp_path, when):
    path = geo(tmp_path, {"features": [feature(None, date=when), feature()]})
    assert rows(load(path)) == [(D, 1.25, 10.5)] and load(path).skipped == 0
    assert load_every(path).skipped == 1


def test_a_line_or_an_area_is_its_first_position_for_load_and_all_of_them_for_load_every(tmp_path):
    line = [[10.5, 1.25], [11.5, 2.25], [10.5, 1.25]]
    ring = [[[20.5, 3.25], [21.5, 3.25], [21.5, 4.25], [20.5, 3.25]]]
    multi = [[[[30.5, 5.25], [31.5, 5.25]]], [[[32.5, 6.25]]]]
    path = geo(tmp_path, {"features": [feature("2024-05-01", line, "LineString"),
                                       feature("2024-05-02", ring, "Polygon"),
                                       feature("2024-05-03", multi, "MultiPolygon")]})
    assert rows(load(path)) == [(day(1), 1.25, 10.5), (day(2), 3.25, 20.5), (day(3), 5.25, 30.5)]
    every = load_every(path)
    assert rows(every) == [
        (day(1), 1.25, 10.5), (day(1), 2.25, 11.5),
        (day(2), 3.25, 20.5), (day(2), 3.25, 21.5), (day(2), 4.25, 21.5),
        (day(3), 5.25, 30.5), (day(3), 5.25, 31.5), (day(3), 6.25, 32.5)]
    assert every.skipped == 0


def test_a_stay_from_one_day_to_another_is_every_day_of_it(tmp_path):
    path = geo(tmp_path, {"features": [
        feature(None, startTime="2024-04-29T22:00:00Z", endTime="2024-05-02T08:00:00Z")]})
    every = load_every(path)
    assert [p.date for p in every.points] == [
        dt.date(2024, 4, 29), dt.date(2024, 4, 30), day(1), day(2)]
    assert every.skipped == 0
    assert rows(load(path)) == [(dt.date(2024, 4, 29), 1.25, 10.5)], "load: the day it began"


def test_a_stay_that_ends_before_it_begins_is_counted_and_its_days_still_given(tmp_path):
    path = geo(tmp_path, {"features": [
        feature(None, startTime="2024-05-03", endTime="2024-05-01")]})
    every = load_every(path)
    assert [p.date for p in every.points] == [day(1), day(2), day(3)] and every.skipped == 1


def test_a_feature_over_more_than_a_thousand_days_is_a_mistake_in_the_file(tmp_path):
    start = dt.date(2020, 1, 1)
    def stay(days):
        return feature(None, startTime=start.isoformat(),
                       endTime=(start + dt.timedelta(days=days)).isoformat())
    every = load_every(geo(tmp_path, {"features": [stay(_MAX_DAYS)]}))
    assert len(every) == _MAX_DAYS + 1 and every.skipped == 0
    assert every.span == (start, start + dt.timedelta(days=_MAX_DAYS))
    over = load_every(geo(tmp_path, {"features": [stay(_MAX_DAYS + 1)]}))
    assert [p.date for p in over.points] == [start, start + dt.timedelta(days=_MAX_DAYS + 1)]
    assert over.skipped == 1, "its two ends, and counted"


@pytest.mark.parametrize("bad", [
    None, [], {}, "10.5,1.25", 5, True, [10.5], ["10.5", "1.25"], [True, False], [None, 1.25],
    [10.5, None], [[10.5, 1.25], "x"], [[10.5, 1.25], [1]], [[]], [[10.5, 1.25], []],
    [10.5, [1.25]], {"0": 10.5, "1": 1.25},
])
def test_coordinates_load_every_cannot_read_as_positions(tmp_path, bad):
    """What it can read of them it keeps, and the feature is counted."""
    path = geo(tmp_path, {"features": [feature(coordinates=bad), feature("2024-05-02")]})
    every = load_every(path)
    assert every.skipped == 1 and every.points[-1].date == day(2)
    kept = [(p.lat, p.lon) for p in every.points[:-1]]
    assert kept == ([(1.25, 10.5)] if bad in ([[10.5, 1.25], "x"], [[10.5, 1.25], [1]],
                                             [[10.5, 1.25], []]) else [])


@pytest.mark.parametrize("coordinates,want", [
    ([10, 1], (1.0, 10.0)), ([10.5, 1.25, 300, "x"], (1.25, 10.5)), ([-0.0, 0], (0.0, -0.0)),
    ([1e-320, -90], (-90.0, 1e-320)), ([180, 2**53 + 1], (9007199254740992.0, 180.0)),
])
def test_a_position_is_two_numbers_and_what_follows_them_is_not_read(tmp_path, coordinates, want):
    path = geo(tmp_path, {"features": [feature(coordinates=coordinates)]})
    assert [(p.lat, p.lon) for p in load_every(path).points] == [want]
    assert [(p.lat, p.lon) for p in load(path).points] == [want]


def test_load_reads_coordinates_that_load_every_refuses(tmp_path):
    """Numbers in quotes, and ``true`` for 1. ``load`` passes them to ``float``."""
    path = geo(tmp_path, {"features": [feature(coordinates=["10.5", " 1.25 "]),
                                       feature("2024-05-02", coordinates=[True, False]),
                                       feature("2024-05-03", coordinates="92")]})
    assert rows(load(path)) == [(day(1), 1.25, 10.5), (day(2), 0.0, 1.0), (day(3), 2.0, 9.0)]
    every = load_every(path)
    assert every.points == [] and every.skipped == 3


@pytest.mark.parametrize("coordinates,error", [
    (5, TypeError), (1.5, TypeError), (True, TypeError), ({"lon": 1}, KeyError),
    ([[]], IndexError), ([10.5], IndexError), ("9", IndexError), ([10.5, None], TypeError),
    ([10.5, "north"], ValueError), ([10.5, [1.25]], TypeError), ([None, 1.25], TypeError),
    ("ab", ValueError), ([10.5, {}], TypeError),
])
def test_coordinates_load_falls_over(tmp_path, coordinates, error):
    """Not skipped and not counted: the whole file is refused."""
    path = geo(tmp_path, {"features": [feature(), feature("2024-05-02", coordinates=coordinates)]})
    with pytest.raises(error):
        load(path)


@pytest.mark.parametrize("coordinates", [None, [], {}, "", 0, False])
def test_coordinates_that_are_nothing_are_passed_by(tmp_path, coordinates):
    path = geo(tmp_path, {"features": [feature(coordinates=coordinates), feature("2024-05-02"),
                                       {"properties": {"date": "2024-05-03"}},
                                       {"properties": {"date": "2024-05-03"}, "geometry": None}]})
    assert rows(load(path)) == [(day(2), 1.25, 10.5)] and load(path).skipped == 0
    every = load_every(path)
    assert rows(every) == [(day(2), 1.25, 10.5)] and every.skipped == 3


def test_a_number_too_large_for_a_float_is_an_error(tmp_path):
    path = put(tmp_path, "t.json", '{"features": [{"date": "2024-05-01", "geometry": '
               '{"coordinates": [1' + "0" * 400 + ", 1.25]}}]}")
    for read in (load, load_every):
        with pytest.raises(OverflowError):
            read(path)
    path = put(tmp_path, "t.json", '{"features": [{"date": "2024-05-01", "geometry": '
               '{"coordinates": [1' + "0" * 30 + ", 1.25]}}]}")
    assert rows(load(path)) == [(D, 1.25, 1e30)] and rows(load_every(path)) == [(D, 1.25, 1e30)]


def test_not_a_number_in_a_json_file_is_one_place(tmp_path):
    """``NaN`` and ``Infinity`` are not JSON and Python reads them. Every ``NaN`` of a
    file is the same object, so two features there on one day are one place."""
    places = ["[NaN, 1.25]", "[NaN, 1.25]", "[Infinity, -Infinity]", "[0.0, 1.25]", "[-0.0, 1.25]",
              "[0, 1.25]"]
    path = put(tmp_path, "t.json", "[" + ", ".join(
        '{"date": "2024-05-01", "geometry": {"coordinates": ' + p + "}}" for p in places) + "]")
    every = load_every(path)
    assert len(every) == 3 and every.skipped == 0
    a, b, c = every.points
    assert a.lon != a.lon and (b.lat, b.lon) == (float("-inf"), float("inf"))
    assert (c.lat, c.lon) == (1.25, 0.0)


@pytest.mark.parametrize("doc,for_load,for_every", [
    ({}, [], KeyError),
    ({"type": "FeatureCollection"}, [], KeyError),
    ({"features": []}, [], []),
    ({"features": None}, TypeError, TypeError),
    ({"features": 5}, TypeError, TypeError),
    ({"features": {}}, [], []),
    ({"features": ""}, [], []),
    ({"features": "ab"}, AttributeError, 2),
    ({"features": {"a": 1, "b": 2}}, AttributeError, 2),
    ({"features": [1]}, AttributeError, 1),
    ({"features": [None, "x", [feature()]]}, AttributeError, 3),
    ({"features": [{"properties": [1], "geometry": {"coordinates": [10.5, 1.25]}}]},
     AttributeError, 1),
    ({"features": [{"properties": "x", "geometry": {"coordinates": [10.5, 1.25]}}]},
     AttributeError, 1),
    ({"features": [{"date": "2024-05-01", "geometry": [10.5, 1.25]}]}, AttributeError, 1),
    ({"features": [{"date": "2024-05-01", "geometry": "x"}]}, AttributeError, 1),
    ("features", AttributeError, TypeError),
    (5, AttributeError, TypeError),
    (None, AttributeError, TypeError),
    (1.5, AttributeError, TypeError),
    (True, AttributeError, TypeError),
    ([], AttributeError, []),
    ([5], AttributeError, 1),
])
def test_a_json_file_of_another_shape(tmp_path, doc, for_load, for_every):
    """``load`` falls over what is not an object where it expects one. ``load_every``
    counts what is not a feature, and falls over a file with no list of them."""
    path = geo(tmp_path, doc, "t.json")
    for read, want in ((load, for_load), (load_every, for_every)):
        if isinstance(want, type):
            with pytest.raises(want):
                read(path)
        else:
            track = read(path)
            assert track.points == [] and track.skipped == (want if type(want) is int else 0)


@pytest.mark.parametrize("content", [
    b"", b" ", b"{", b"[1,]", b"{'features': []}", b'{"features": []} x', b"\xef\xbb\xbf[]",
    b'[\r\n{"date": "2024-05-01",\r\n "geometry": \x01}]', b"<gpx/>", b"date,lat,lon\n",
    b'{"features": [{"date": "a\nb"}]}',
])
def test_what_is_not_json_is_an_error_in_both_readers(tmp_path, content):
    path = put(tmp_path, "t.json", content)
    for read in (load, load_every):
        with pytest.raises(json.JSONDecodeError):
            read(path)


def test_a_json_file_that_is_not_utf8_is_an_error(tmp_path):
    path = put(tmp_path, "t.json", json.dumps({"features": [feature(name="Zürich")]},
                                              ensure_ascii=False).encode("latin-1"))
    for read in (load, load_every):
        with pytest.raises(UnicodeDecodeError):
            read(path)


def test_coordinates_nested_past_what_python_follows_are_an_error_for_load_every(tmp_path):
    """``load`` goes down to the first position however deep it is."""
    deep = "[" * 3000 + "10.5, 1.25" + "]" * 3000
    path = put(tmp_path, "t.json", '{"features": [{"date": "2024-05-01", "geometry": '
               '{"coordinates": ' + deep + "}}]}")
    assert rows(load(path)) == [(D, 1.25, 10.5)]
    with pytest.raises(RecursionError):
        load_every(path)
    fair = "[" * 40 + "10.5, 1.25" + "]" * 40
    path = put(tmp_path, "t.json",
               '[{"date": "2024-05-01", "geometry": {"coordinates": ' + fair + "}}]")
    assert rows(load_every(path)) == [(D, 1.25, 10.5)]


def test_escapes_in_a_json_string_are_the_characters(tmp_path):
    path = put(tmp_path, "t.json", '{"features": [{"properties": {"d\\u0061te": '
               '"2024-05-0\\u0031", "name": "Z\\u00fcrich \\ud83d\\ude00"}, '
               '"geometry": {"coordinates": [10.5, 1.25]}}]}')
    (p,) = load(path).points
    assert (p.date, p.place) == (D, "Zürich \U0001f600")


# -- the two readers and the name of the file --------------------------------------------------


def test_for_a_csv_the_two_readers_are_one(tmp_path):
    """A row is one place of one day already. The other files differ: ``load`` keeps one
    point a day and says which reader made it, ``load_every`` every place."""
    path = put(tmp_path, "t.csv", "date,lat,lon,city\n2024-05-01,1.5,2.5,A\n2024-05-01,1.5,2.5,A\n"
               "2024-05-01,3.5,4.5,B\nx,1,2,C\n")
    one, every = load(path), load_every(path)
    assert one == every and len(one) == 3 and one.skipped == 1
    assert {p.source for p in every.points} == {"csv:t.csv"}


@pytest.mark.parametrize("name", [
    "t.CSV", "t.Csv", "t.GPX", "t.Xml", "t.JSON", "t.GeoJson", "a.b.csv", "t.gpx.csv", "..csv",
    "t..gpx", "sp ace.json", "ünï.geojson",
])
def test_the_reader_is_picked_by_the_end_of_the_name_whatever_its_case(tmp_path, name):
    content = {"csv": "date,lat,lon\n2024-05-01,1.25,10.5\n",
               "gpx": "<gpx>" + pt(1.25, 10.5) + "</gpx>",
               "xml": "<gpx>" + pt(1.25, 10.5) + "</gpx>",
               "json": json.dumps([feature()]), "geojson": json.dumps([feature()])}
    path = put(tmp_path, name, content[name.rsplit(".", 1)[1].lower()])
    every = load_every(path)
    assert rows(every) == [(D, 1.25, 10.5)] and every.origin == str(path)
    assert every.points[0].source.endswith(name)


@pytest.mark.parametrize("name", [
    "t.txt", "t", "csv", ".csv", ".gpx", "t.csv.bak", "t.csv ", "t.", "t.kml", "t.tcx", "t.jsonl",
    "t.csvx", "t.geo.json.gz",
])
def test_a_name_no_reader_is_picked_for(tmp_path, name):
    """A name that is all suffix has none: ``.csv`` is a hidden file called csv."""
    path = put(tmp_path, name, "date,lat,lon\n2024-05-01,1.25,10.5\n")
    for read in (load, load_every):
        with pytest.raises(ValueError) as e:
            read(path)
        assert str(e.value) == f"no parser for {name}; supported: .csv .gpx .json .geojson"


def test_a_file_that_is_not_there(tmp_path):
    for name in ("t.csv", "t.gpx", "t.json"):
        for read in (load, load_every):
            with pytest.raises(FileNotFoundError):
                read(tmp_path / name)


# -- place names ---------------------------------------------------------------------------


@pytest.mark.parametrize("name,folded", [
    ("Zürich", "zurich"), ("São Paulo", "saopaulo"), ("Nukuʻalofa", "nukualofa"),
    ("Saint-Denis", "saintdenis"), ("St. John's", "stjohns"), ("Kraków", "krakow"),
    ("Łódź", "odz"), ("Straße", "strae"), ("Ærø", "r"), ("Þórshöfn", "orshofn"),
    ("İstanbul", "istanbul"), ("ǅungla", "dzungla"), ("ﬁord", "fiord"),
    ("Ｔｏｋｙｏ", "tokyo"), ("Ⅷ", "viii"), ("½ way", "way"), ("東京", ""),
    ("Москва", ""), ("Αθήνα", ""), ("", ""),
    ("   ", ""), ("42", ""), ("A1 B2", "ab"), ("áë", "ae"), ("Å", "a"), ("K", "k"),
    ("Việt Nam", "vietnam"), ("Ḿǘñçĥëñ", "munchen"), ("N'Djamena", "ndjamena"),
    ("ªº", "ao"),
    ("ĲSSEL", "ijssel"), ("ŉ", "n"), ("ſ", "s"), ("™", "tm"), ("㎞", "km"), ("①", ""),
])
def test_a_name_folded_to_its_latin_letters(name, folded):
    """Accents, case, spaces and punctuation go. So does a letter with no plain form: the
    Polish Ł and the German ß are dropped, not turned into L and ss."""
    assert fold(name) == folded


def test_two_spellings_of_one_place_fold_alike():
    """An accent typed as its own character after the letter is the same accent."""
    for a, b in [("J\u00f6nk\u00f6ping", "Jonkoping"), ("Valpara\u00edso", "VALPARAISO"),
                 ("Z\u00fcrich", "Zu\u0308rich"), ("Reykjav\u00edk", "reykjavik"),
                 ("Ho Chi Minh", "H\u1ed3 Ch\u00ed Minh"), ("Mal\u00e9", "Male")]:
        assert fold(a) == fold(b) != ""


@pytest.mark.parametrize("name,parts", [
    ("La Paz/El Alto (BO)", ["lapaz", "elalto"]),
    ("Austin/Round Rock (TX)", ["austin", "roundrock"]), ("Saint-Denis", ["saint", "denis"]),
    ("Frankfurt am Main, Hessen", ["frankfurtammain", "hessen"]),
    ("Köln–Bonn", ["koln", "bonn"]), ("Minneapolis—Saint Paul", ["minneapolis", "saintpaul"]),
    ("Ulm", []), ("Roma", ["roma"]), ("", []), ("///", []), ("Bern (Berne)", ["bern", "berne"]),
    ("Ho-Chi-Minh", ["minh"]), ("東京/Tokyo", ["tokyo"]), ("Rio de Janeiro", ["riodejaneiro"]),
    ("Leipzig/Halle/Leipzig", ["leipzig", "halle", "leipzig"]),
    ("A−B ｜ Ｃ／Ｄ long", ["abcdlong"]),
    ("Zürich (ZH), Schweiz/Suisse", ["zurich", "schweiz", "suisse"]), ("Åbo/Turku", ["turku"]),
])
def test_a_compound_name_in_its_parts(name, parts):
    """Split at a slash, a bracket, a comma, a hyphen or a dash, each part folded, and a
    part of three letters or fewer dropped. Only those seven characters split: a minus
    sign or a fullwidth slash does not."""
    assert components(name) == parts


def test_the_places_of_a_track_are_keyed_by_the_folded_name(tmp_path):
    path = put(tmp_path, "t.csv", "date,lat,lon,city\n2024-05-01,1,2,Zürich\n"
               "2024-05-02,1,2,ZURICH\n2024-05-03,3,4,\n2024-05-04,5,6,東京\n")
    assert load(path).places() == {"zurich": [day(1), day(2)], "": [day(4)]}

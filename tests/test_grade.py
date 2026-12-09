"""``wanderfill.grade`` and the two small rules of ``sources/photos_app.py`` that every
photo passes through, over more ground than the incidents in ``test_quirks.py`` cover.

Each case states what must hold, so it is a test in its own right. It is also what the
Swift port is held to: the conformance recorder writes down every call made here
(``tests/conformance_review.py``), and Swift has to answer each one the same.
"""

from __future__ import annotations

import datetime as dt
import random

import pytest

from wanderfill.grade import (
    FAST_KMH,
    LONE_DAY_HOURS,
    LONE_DAY_POINTS,
    Fix,
    _decimals,
    grade,
    km,
    looks_airborne,
)
from wanderfill.sources.photos_app import origin_of, zone_fits

D = dt.date(2024, 5, 1)


def at(day: dt.date, h: int, m: int = 0, s: int = 0, us: int = 0) -> dt.datetime:
    return dt.datetime(day.year, day.month, day.day, h, m, s, us)


def fix(lat: float, lon: float, day: dt.date = D, clock: dt.datetime | None = None) -> Fix:
    return Fix(lat, lon, day, clock)


# -- grade ---------------------------------------------------------------------------------


def test_no_coordinates_is_its_own_verdict():
    v = grade([])
    assert (v.ok, v.reason, v.days, v.points, v.span_hours) == (False, "no coordinates", 0, 0, 0.0)


def test_a_frozen_fix_counts_once_and_says_how_many_it_swallowed():
    """Twelve copies of one unrounded coordinate over 2.75 hours are one point."""
    fixes = [fix(48.123456, 11.654321, D, at(D, 10, 15 * i % 60) + dt.timedelta(hours=i // 4))
             for i in range(12)]
    v = grade(fixes)
    assert not v.ok and v.points == 1 and v.repeated == 11
    assert "one coordinate repeated, so 11 more photo(s)" in v.reason
    assert v.span_hours == 0.0, "the run is timed at its first photo"


def test_a_rounded_coordinate_that_repeats_is_not_a_frozen_fix():
    """Four decimals or fewer repeat whenever somebody stays within ten metres."""
    fixes = [fix(48.1234, 11.6543, D, at(D, 8 + i)) for i in range(12)]
    v = grade(fixes)
    assert v.ok and v.points == 12 and v.repeated == 0
    assert v.reason == "one day, 12 points over 11.0h at ground speed"


def test_a_frozen_fix_either_side_of_midnight_is_one_day():
    a, b = D, D + dt.timedelta(days=1)
    v = grade([fix(1.2345678, 103.8765432, a, at(a, 23, 50)),
               fix(1.2345678, 103.8765432, b, at(b, 0, 10))])
    assert not v.ok and v.days == 1 and v.repeated == 1


def test_a_burst_in_one_spot_does_not_hold_a_day_that_moves():
    moving = [fix(48.1 + i * 0.00123, 11.5, D, at(D, 8 + i)) for i in range(10)]
    burst = [fix(48.1654321, 11.5654321, D, at(D, 19, i)) for i in range(5)]
    v = grade(moving + burst)
    assert v.ok and v.repeated == 4 and v.points == 11


def test_untimed_rows_neither_join_a_run_nor_break_one():
    same = (10.1234567, 20.7654321)
    v = grade([fix(*same, D, at(D, 9)), fix(*same, D), fix(*same, D, at(D, 10))])
    assert v.repeated == 1 and v.points == 2, "the timed two are one run, the untimed one stands"


@pytest.mark.parametrize("points,hours,ok", [
    (LONE_DAY_POINTS, LONE_DAY_HOURS, True),
    (LONE_DAY_POINTS - 1, LONE_DAY_HOURS, False),
    (LONE_DAY_POINTS, LONE_DAY_HOURS - 0.01, False),
    (LONE_DAY_POINTS + 5, 9.26, True),
])
def test_the_thresholds_of_a_single_day_are_inclusive(points, hours, ok):
    step = dt.timedelta(hours=hours) / (points - 1)
    fixes = [fix(-20.4 + i * 0.0011, 30.79, D, at(D, 6) + step * i) for i in range(points)]
    assert grade(fixes).ok is ok


def test_the_thresholds_can_be_moved():
    fixes = [fix(35.0 + i * 0.01, 139.0, D, at(D, 9, i * 10)) for i in range(4)]
    assert not grade(fixes).ok
    v = grade(fixes, lone_day_points=4, lone_day_hours=0.5)
    assert v.ok and v.reason == "one day, 4 points over 0.5h at ground speed"


def test_half_the_legs_fast_is_flying_and_less_is_not():
    slow = [fix(50.0 + i * 0.001, 8.0, D, at(D, 8 + i)) for i in range(3)]      # two slow legs
    jump = [fix(40.0, 8.0, D, at(D, 11)), fix(30.0, 8.0, D, at(D, 12))]          # two fast ones
    v = grade(slow + jump)
    assert not v.ok and (v.fast_legs, v.timed_legs) == (2, 4)
    assert v.reason.startswith("2/4 legs above 200 km/h")
    one = grade(slow + jump[:1])
    assert (one.fast_legs, one.timed_legs) == (1, 3) and "km/h" not in one.reason


def test_a_fast_train_is_held_unless_the_speed_is_raised():
    """High-speed rail is the documented false positive: that is why it is a hold. Two
    photos from a window 91 km and twenty minutes apart are 274 km/h."""
    ride = [fix(35.0, 137.0, D, at(D, 9)), fix(35.0, 138.0, D, at(D, 9, 20))]
    assert "airborne, or high-speed rail" in grade(ride).reason
    assert "km/h" not in grade(ride, fast_kmh=350.0).reason
    # End to end it is slower than the rule: Tokyo to Osaka in 2 h 27 is 163 km/h.
    whole = [fix(35.6812, 139.7671, D, at(D, 9)), fix(34.7335, 135.5003, D, at(D, 11, 27))]
    assert "km/h" not in grade(whole).reason


def test_two_fixes_of_one_instant_are_no_leg():
    v = looks_airborne([fix(1.0, 1.0, D, at(D, 9)), fix(5.0, 5.0, D, at(D, 9))])
    assert v == (0, 0)


def test_a_place_that_repeats_does_not_outvote_the_jump():
    """Eleven legs of 0 km/h in the departure lounge used to outvote the flight out of it."""
    lounge = [fix(51.47, -0.45, D, at(D, 8, i * 5)) for i in range(12)]
    away = [fix(40.64, -73.78, D, at(D, 16))]
    assert looks_airborne(lounge + away) == (1, 1)


def test_fixes_are_ordered_by_their_clock_whatever_order_they_come_in():
    fixes = [fix(48.0 + i * 0.01, 2.0, D, at(D, 8 + i)) for i in range(12)]
    shuffled = fixes[::-1]
    assert grade(shuffled) == grade(fixes)


def test_microseconds_count_in_a_span():
    first, half = at(D, 9, 0, 0, 1), at(D, 9, 0, 0, 500_000)
    v = grade([fix(10.0, 10.0, D, first), fix(10.00001, 10.0, D, half)])
    assert v.span_hours == pytest.approx(0.499999 / 3600) and "span 0 min" in v.reason
    # A metre in half a second is walking; a hundred metres in it is not.
    far = grade([fix(10.0, 10.0, D, first), fix(10.001, 10.0, D, half)])
    assert far.reason.startswith("1/1 legs above 200 km/h")


def test_a_span_is_printed_to_the_minute_and_the_tenth_of_an_hour():
    def spanned(minutes: float, n: int = 3) -> str:
        step = dt.timedelta(minutes=minutes) / (n - 1)
        fixes = [fix(20.0 + i * 0.002, 30.0, D, at(D, 12) + step * i) for i in range(n)]
        return grade(fixes).reason

    assert spanned(26) == "single day, 3 point(s), span 26 min"
    assert spanned(0.5) == "single day, 3 point(s), span 0 min"   # half to even
    assert spanned(1.5) == "single day, 3 point(s), span 2 min"
    assert spanned(2.5) == "single day, 3 point(s), span 2 min"
    assert spanned(125, 12) == "one day, 12 points over 2.1h at ground speed"
    assert spanned(135, 12) == "one day, 12 points over 2.2h at ground speed"  # 2.25, held as less


def test_many_days_a_random_walk_and_what_it_always_holds():
    """Whatever the fixes, the counts agree with each other."""
    rng = random.Random(20261209)
    for _ in range(120):
        n = rng.randint(1, 14)
        lat, lon = rng.uniform(-60, 60), rng.uniform(-170, 170)
        day = dt.date(2019, 1, 1) + dt.timedelta(days=rng.randint(0, 2000))
        clock = at(day, rng.randint(0, 20), rng.randint(0, 59), rng.randint(0, 59))
        fixes = []
        for _ in range(n):
            kind = rng.random()
            if kind < 0.15:
                pass                                           # the same coordinate again
            elif kind < 0.25:
                lat, lon = round(lat, rng.randint(1, 4)), round(lon, rng.randint(1, 4))
            elif kind < 0.9:
                lat += rng.uniform(-0.02, 0.02)
                lon += rng.uniform(-0.02, 0.02)
            else:
                lat = max(-80, min(80, lat + rng.uniform(-9, 9)))  # a flight
                lon += rng.uniform(-9, 9)
            clock += dt.timedelta(seconds=rng.choice([0, 20, 90, 600, 3600, 20000, 90000]),
                                  microseconds=rng.choice([0, 0, 250_000]))
            timed = rng.random() > 0.12
            fixes.append(fix(lat, lon, clock.date(), clock if timed else None))
        rng.shuffle(fixes)
        v = grade(fixes)
        assert v.points + v.repeated == len(fixes)
        assert 0 <= v.fast_legs <= v.timed_legs < max(1, len(fixes))
        assert v.days <= v.points and v.span_hours >= 0
        assert (v.fast_legs, v.timed_legs) == looks_airborne(fixes)
        assert grade(fixes, fast_kmh=FAST_KMH * 100).fast_legs <= v.fast_legs


# -- the arithmetic under it ---------------------------------------------------------------


@pytest.mark.parametrize("x,n", [
    (48.1234, 4), (48.12345, 5), (48.0, 1), (0.1, 1), (2e-05, 5), (1.5e-07, 8), (-0.0, 1),
    (123456789.125, 3), (1e16, -16), (1.5e16, -15), (100.0, 1), (0.30000000000000004, 17),
])
def test_decimals_are_those_of_the_shortest_repr(x, n):
    assert _decimals(x) == n


def test_km_is_a_great_circle():
    assert km((0.0, 0.0), (0.0, 1.0)) == pytest.approx(111.19, abs=0.01)
    assert km((60.0, 0.0), (60.0, 1.0)) == pytest.approx(55.6, abs=0.1)
    assert km((10.0, 20.0), (10.0, 20.0)) == 0.0
    assert km((-18.265, -133.905), (-18.318, -123.413)) == pytest.approx(1107, abs=2)
    rng = random.Random(7)
    for _ in range(60):
        a = (rng.uniform(-89, 89), rng.uniform(-180, 180))
        b = (rng.uniform(-89, 89), rng.uniform(-180, 180))
        assert km(a, b) == pytest.approx(km(b, a), rel=1e-12)


# -- a photo's clock and its owner ---------------------------------------------------------


@pytest.mark.parametrize("zone,lon,fits", [
    (None, 0.0, False),                  # not recorded
    (0, 0.0, True), (3600, 13.4, True),  # Berlin in winter
    (4 * 3600, 0.0, True),               # four hours from the sun: the edge
    (4 * 3600 + 1, 0.0, False),
    (-4 * 3600, 0.0, True), (-4 * 3600 - 1, 0.0, False),
    (13 * 3600, -175.2, True),           # Tonga: a day ahead of its own longitude
    (-11 * 3600, 179.9, True),           # 23 hours off, which is one: a day apart is the same
    (-10 * 3600, -149.5, True),          # Tahiti
    (12 * 3600, 180.0, True), (-12 * 3600, -180.0, True),
    (14 * 3600, -157.4, True),           # Kiritimati
    (14 * 3600 + 1, -157.4, False),      # no such zone
    (-12 * 3600 - 1, -180.0, False),
    (19800, 77.2, True), (20700, 85.3, True),  # Delhi, Kathmandu
    (9 * 3600, -0.1, False),             # Tokyo's clock in London
    (3600, 139.7, False),                # and the other way
])
def test_a_clock_fits_within_four_hours_of_the_sun(zone, lon, fits):
    assert zone_fits(zone, lon) is fits


def test_zone_fits_over_the_whole_map():
    """Every hour of offset at every thirty degrees: the rule and nothing else."""
    for hours in range(-13, 16):
        for lon in range(-180, 181, 30):
            zone = hours * 3600
            off = (zone - lon * 240 + 43200) % 86400 - 43200
            want = -12 * 3600 <= zone <= 14 * 3600 and abs(off) <= 4 * 3600
            assert zone_fits(zone, float(lon)) is want
            assert zone_fits(zone + 1800, lon + 7.5) in (True, False)


@pytest.mark.parametrize("importer,captured,origin", [
    (None, False, "unknown"), ("", False, "unknown"), (None, True, "own-camera"),
    ("", True, "own-camera"), (None, 1, "own-camera"), (None, 0, "unknown"),
    ("com.apple.camera", False, "own-camera"),
    ("com.apple.sharingd", True, "airdrop"),       # a bundle id always wins
    ("com.facebook.stellaapp", False, "glasses"),
    ("com.facebook.stella", True, "glasses"),
    ("com.facebook.Messenger", False, "other"),
    ("ph.telegra.Telegraph", True, "other"),
    ("com.apple.Camera", False, "other"),          # the bundle id is compared as written
    ("net.whatsapp.WhatsApp", False, "other"),
    ("com.apple.mobileslideshow", False, "other"),
    (" com.apple.camera", False, "other"),
])
def test_an_origin_is_read_from_the_importer_and_only_then_from_the_capture_source(
        importer, captured, origin):
    assert origin_of(importer, captured) == origin

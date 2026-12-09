# NomadMania's private API — field notes

Reverse-engineered on 15 August 2026 against a live account. Unofficial,
incomplete, and certain to drift. Nothing here was obtained by anything other
than reading a logged-in browser session and the JavaScript it loads.

**Scope, deliberately limited.** This documents only what an account holder
needs to read and write *their own* data. There is no user enumeration, no
other-profile access, and no admin surface here, and there won't be. The line
between interoperability documentation and an abuse catalogue is where this
project's legitimacy sits.

---

## Three surfaces

| Surface | Base | Auth | Carries |
|---|---|---|---|
| Modern API | `nomadmania.com/webapi/<module>/<action>` | `NMTOKEN` header | regions, visits, trips, DARE, countries, geocoding |
| Legacy AJAX | `nomadmania.com/ajax/V2/`, `/ajax/my_series/` | `token` **form field** | all 69 series — WHS, capitals and the rest. **Not KYE** or **TCC**, which have their own endpoints |
| Tiles | `maps.nomadmania.travel/tiles/<layer>/{z}/{x}/{y}.pbf` | none | current polygons, and every series object's coordinate |

Every API call is a `POST` with an `application/x-www-form-urlencoded` body.

### Authentication

A bearer token from `localStorage.getItem('token')` on nomadmania.com, mirrored
into a `token` cookie. Issued by `user/login`, valid for a year. After first
login the password is never needed — which is convenient, and exactly why the
token should be treated as one. The client follows no redirect with it: urllib
would resend the `NMTOKEN` header to wherever the redirect points.

```
NMTOKEN: <uuid>
LANG: en
platform: web
```

### Failure convention

Errors arrive with HTTP 200 and a body:

```json
{"result": "ERROR", "result_description": "Missing params: regions."}
```

So status codes tell you almost nothing. Parse the body.

---

## Modern API

### Catalogue

| Endpoint | Notes |
|---|---|
| `regions/get-regions-list-2` | The live catalogue: 1381 regions on 2026-11-25, after the 2026 additions to the 1,301 of 2022. The authority on which ids exist; read its size, never assume it. |
| `regions/get-megaregions` | 28 mega-regions the map is organised by. |
| `quickEnter/get-regions` `{megaregion}` | Regions within one mega-region. |

### On a slow link

Measured 2026-10-14 from a poor connection:

| request | plain | gzip | time |
|---|---|---|---|
| `regions/get-regions-list-2` | 173 KB | 42 KB | 1.4–1.7 s |
| `slow/get-slow-app` | 48 KB | 8 KB | 1.3–1.9 s |
| `quickEnter/get-visits-to-region` | 25 B | 45 B | 0.9 s |

Ten sequential visit reads: 7.2 s on fresh connections, 2.8 s on one kept
alive.

The server compresses when asked and urllib does not ask. The bigger cost is
latency: a per-region read is tiny and still ~0.9 s, so reading every visit on
a 393-region profile sequentially is six minutes. The transport therefore asks
for gzip, paces reads at 0.03 s rather than the writes' 0.15 s, keeps one
connection per thread open for reads (never for writes), and the client runs
bulk reads four at a time.

### Reading your own state

| Endpoint | Returns |
|---|---|
| `maps/get-visited-regions-ids-simple` | flat id list — the cheapest state check available |
| `maps/get-visited-dare-ids-simple` | same for DARE; **trust this** over `get-regions-mqp` |
| `maps/get-visited-countries-ids-simple` | same for countries |
| `quickEnter/get-visits-to-region` `{region}` | every visit record for one region |
| `trips/get-trips-for-year-app` `{year}` | trip index by year. The order of the trips varies between reads, and so does `statistics`; the entries were otherwise identical over 15 reads on 2026-11-24. A row has `id`, `date_from`, `date_to` (`YYYY-MM-DD`, or null; both are null on many older trips), `year`, `description`, `dates_missing` and `regions` (measured 2026-11) |
| `trips/get-trip` `{trip_id}` | `trip`: one trip with its regions; its header `date_from` and `date_to` are `YYYY-MM-DD` strings (read on one live trip, 2026-11-24) |
| `slow/get-slow-app` | 196 SLOW/YES countries: visited flag, `visited_regions`, `slow11/31/101`, per-country `yes`. **Not** the ATLAS (formerly UN+) list. |
| `profile/get-profile-data` `{profile_id}` | what the profile page draws: `scores.score_un`, `score_atlas` (ATLAS), `score_unp` (UN+, still answered after the site dropped the list on 2026-11-11), `score_nm`, `score_mqp` (DARE), `score_kye`, `score_tcc`, `score_yes`, `score_slow*`, `score_deep`, `score_whs`, `rank_nm`, `rank_country`; plus `atlas_count` (the size of the ATLAS list, 137 on 2026-11-25), `user_data`, `friends`, `series`. Missing `profile_id` answers `Missing params: profile_id.` |
| `user/status` | `{result, status, admin}` — **no account id** |
| `user/status-quick` | the same plus `uid`, `messages`. Use this for identity. |
| `user/get-settings` | `user_id`, `homebase`, `homebase2`, and the rest of the profile |

A visit record looks like this:

```json
{
  "id": 13132624, "trip_id": null, "quality": 5,
  "year_from": 2015, "month_from": 3, "day_from": 4,
  "year_to": 2016, "month_to": 11, "day_to": 20
}
```

`quality` runs 0–6: no visit, transit, minimal visit, good visit, worked here,
lived here, travelguru.

### Writing

| Endpoint | Params | Notes |
|---|---|---|
| `quickEnter/add-visit` | `region, quality, year_from…day_to` | **auto-creates a trip** — see traps |
| `quickEnter/update-visit` | `id, region, quality, year_from…day_to` | **full replacement** — see traps |
| `quickEnter/updateMQP` | `region, visits` | binary DARE mark; `visits: 0` un-marks (the "Mark as not visited" button on `/dare/`). Client: `mark_dare` sends 1 only, `unmark_dare` sends 0 only |
| `quickEnter/updateTCC` | `region, visits` | ticks one of the 16 TCC destinations no region covers; `region` holds the **TCC id** (from `data.tcc` in `quickEnter/get-regions`), not a region id. Found as `markTCC` on `/regions/`; the page un-ticks with `visits: -1`. Client: `mark_tcc` sends 1 only and refuses ids outside the TCC list |
| `trips/new-trip` | `description, date_from, date_to, regions, regions_json` | needs **both** region fields |
| `trips/update-trip` | as above plus `trip_id` | read from `saveTrip()` on `/my-trip/<id>/` (2026-11-22): header `date_from`/`date_to` = min/max of the region dates (`year` instead when every region is year-only), the same junk `regions` field. Region rows carry no visit id. The site sends `quality` 3 or 1 only, so saving a trip on the website downgrades 4–6. `update-visit` never moves this header. **It replaces rather than edits:** saving a trip of one visit on 2026-11-22 deleted both and created another trip with another visit (same dates and quality); the old id then answers `Trip not found.` (not the `Unauthorised.` a `delete-trip` leaves). Every id of the trip and its visits changes. Client: `sync_trip_header`, which follows the replacement, and refuses to shorten the header or to send a row whose dates differ from its visit's. CLI: `wanderfill sync-header <trip_id>`, one trip per run, never a plan op. Which year's `get-trips-for-year-app` lists a trip that crosses New Year is not known, so it reads every year of the span |
| `trips/delete-trip` | `trip_id` | removes the trip *and* the visits it owns. Afterwards `get-trip` answers `Unauthorised.` — the same as for a trip that never existed, so read before you write. Client: `delete_trip` |
| `quickEnter/set-not-visited` | `region` | the red "Mark as not visited" button on `/regions/`; removes **every** visit on the region. Client: `clear_region`, which refuses a region with trip-owned visits unless told |
| `quickEnter/delete-visit` | `id` (visit id) | found on `/regions/` (inline script, `removeVisit`). Confirmed 2026-09-09: returns `{"result":"OK"}`, the visit is gone from `get-visits-to-region` and the region from `get-visited-regions-ids-simple` at once; the country row in `slow/get-slow-app` still said visited with `yes: 8` on the first read after, so it is batch-derived like YES. Client: `delete_visit(visit_id, region)`; CLI: `wanderfill delete visit`. One id per call, never a plan op. |

What they answer, from the 502 applied writes on record (2026-11-24): `add-visit`
`{"result":"OK","visit_id":…}`, `new-trip` `{"result":"OK","trip_id":…}`,
`update-visit`, `updateTCC` and `set-kye` `{"result":"OK"}`. `updateMQP` is not
among them and is taken to be like `updateTCC`. What `update-trip` and the deletions
answer was not recorded, except where the table says. The client takes any other
answer to these six as an unknown outcome, unless it is `"result":"ERROR"`; when
it un-marks through `updateMQP` or `set-kye`, the read-back settles it instead.

A visit row always carries the same 12 keys. All 946 rows of one profile
(2026-11-24): the six date parts, `date_from`, `date_to`, `hidden`, `id`, `quality`
and `trip_id`; `id` and `quality` are numbers, the date parts and `trip_id` a number
or `null`. By date parts, the same at both ends:

| rows | year | month and day | read as |
|---:|---|---|---|
| 823 | a year | numbers | a full date |
| 108 | `null` | `null` | no date |
| 13 | a year | `null` | a year only (`YearOnly`) |
| 2 | `0` | `null` | no date (both standalone, quality 3) |

Quality: 931 rows at 3, 13 at 1, one at 5, one at 2. A first sample of 108 rows missed
the year of 0. Strict reads refuse a row that lacks one of the keys (`hidden`, `date_from` and
`date_to` aside, which the client does not read), holds anything but numbers, their digits, or `null` where a `null` was seen, or has an
end with a zero beside a real part (`2024-0-0`, `0-5-6`, `2024-0-null`) or with
something in it that makes no date. An end of nothing but
nulls and zeroes is no date. `update-visit` is sent an undated end as three empty
fields, so a stored 0 is never posted back; what it stores for them was not measured
on such a visit.

### Geocoding

```
location/get-region  {lat, lng, share}
→ {"result":"OK","nm":{"id":29},"dare":false,"country":"IT"}
```

**`share=0` is not optional.** This endpoint doubles as the live-location
beacon; called without it, it publishes the coordinate you asked about as your
current position. Geocoding an archive without `share=0` writes a fictional
travel diary in public.

**And `share` silently changes the response shape.** With `share=0` you get

```json
{"result": "OK", "region": 181}
```

without it you get the `nm`/`dare`/`country` form above. Parse only the second
and every coordinate comes back unplaced — which reads like a data problem, not
a parsing one. It also means `share=0` costs you the `dare` and `country`
fields; DARE membership has to come from the tiles instead.

---

## Legacy AJAX — the series

The series pages are not part of the modern app. `/series_single/<id>/` is a
shell page whose content lives in an **iframe** pointing at
`/nm_pages/series_single.html`. Grepping the outer page's 55 script bundles for
"series" finds nothing, because the logic is one document down. That cost an
hour; check for iframes before concluding an API does not exist.

```
read   POST /ajax/V2/
       action=getData & type=seriesSingle & id=<series> & lang=en & token=<token>

       → { title, description, items2:[…], visited:[ids],
           score, max, isos, links }

write  POST /ajax/my_series/
       action=toggle & item=<object> & state=0|1 & series=<series> & token=<token>
       → the literal string "OK"
```

It is a toggle, so a repeat may undo the tick. The client sends only `state=1`,
and `apply` does not send an item that is already in `visited`.

`visited` is always a list. Measured 2026-11-24 over all 69 series: ints in 65,
strings in 1, empty in 3. Compare ids as numbers.

`toggle2` exists for series that track two states per object.

Measured the same day, no object id appeared in two series (75,449 ids read from
`items2`, all 69 series). That is a measurement and not a rule of the site, and a
place can still be in several series as a different object in each.

Note the token travels in the **body** here, not in a header. Two auth
conventions on one site.

Known series ids: `22` World Heritage Sites (1273 objects), `1` World Capitals,
`3` European Cities, `4` Cities of the Americas, `5` Airports, `6` African
Cities, `7` Cities of Asia and Oceania, `20` Castles Palaces Forts, `21`
Religious Temples, `25` Architectural Delights, `58` Urban Legends, `73` Art
Museums. `series/get-list` on the modern surface enumerates all 69.

`series/get-list` (modern surface, `NMTOKEN`, no parameters) answers
`{result, data}`, `data` a list of 69 rows. Recorded 2026-12-09, key names and
types only: every row has exactly `id` (int), `name` (str), `count` (int, never 0),
`icon` (str), `new_icon` (str), `label` (bool: 61 true, 8 false) and `new` (int:
65 rows 0, 4 rows 1). `count` is the series' object count (1273 for
WHS, 211 for World Capitals, as above). What `label` and `new` mean was not
established.

### Ticked counts, one request for every series

Seen on 2026-12-09 in the owner's browser, signed in, reading only. The site's Series
page (`/series/`) is a shell around `/nm_pages/my_series.html`, whose script makes two
requests on the modern surface:

- `series/get-series-groups` (no parameters) answers `{result, data}`, `data` a list of
  10 rows of `id` (int) and `name` (str): the page's groups (Milestones, All series,
  Wonders, Geography, Urban, Transport, Museums, …).
- `series/get-series-with-group` takes one field, `group`: the page sends a group's id,
  or `all` for every series. Sent with no field it answers `{result,
  result_description}`, an error. With `group=all` (2026-12-09, 13 KB) it answers
  `{result, data}`, `data` a list of 76 rows; key names and types only: `id` (int),
  `name` (str), `icon` (str), `app_icon` (str, an object on some rows), `new_icon` (str),
  `count` (int, the series' objects), `count2` (int, equal to `count` on every row seen),
  `new` (int) and `score` (int): **how many the signed-in account has ticked**. `score`
  equalled the length of `/ajax/V2/` `visited` for World Capitals and Airlines, and not
  for World Heritage Sites, where `visited` held more ids than `score`: compare a count
  with a count, never with a list's length.
- The 76 rows are a superset of `series/get-list`'s 69: also -1 (Top of the tops),
  71 (Milestones), 85 (Intangible Cultural Heritage), 15 (SISO), 16 (CHAD),
  67 (Culinary Delights) and 69 (Virtual Travel). 16 and 67 have objects on the map, and
  67's ticks are read by `seriesSingle` like any other's: a reader that takes its series
  from `series/get-list` alone misses them and must not draw their objects as unticked.
- Read by `series_tick_counts()` in Python and `ReadClient.seriesTickCounts()` in Swift,
  both strict as the other reads are.

What it is good for: knowing which series lists to read again. A series whose count has
not changed since its list was last read probably has the same ticks, but **not
certainly** (an untick and a tick in one series keep the count, and World Heritage Sites'
`visited` held ids beyond its count), so what is kept from before is labelled with the
time it was read, a full read follows within a day, and the owner can ask for one. A 0 is
no exception: its list is read once and kept beside the 0, like any other. It is never a basis for a
plan: a plan reads the lists themselves (§7 of AGENTS.md).

### Three series that are not like the others: -1, -2 and 71

Read 2026-12-09 from the public `/nm_pages/series_single.html` and once on the owner's
account, key names and counts only. All three load with the same `/ajax/V2/` `seriesSingle`
as any series, and all three carry their items in **`items1`**, with `items2` absent or
empty, so a reader that insists on `items2` (Python's `series_items`, Swift's
`Typed.series`) refuses them:

- **-1 "Top of the tops - by series" and -2 "by country"** are made of other series'
  objects. Each `items1` row has `id`, `name`, `series_id`, `series_name`, `iso` (codes
  separated by spaces), `checked`, `new`, `link`, `experience`, `new_date`; 3,073 rows from
  63 series, and `visited` decides the tick. The ids are the objects' own: the
  page ticks one by sending `/ajax/my_series/` with the row's own `series_id`, not -1. The
  answer has no `score` or `max`, and -1's is 660 KB. Nothing here is a tick of its own:
  read the underlying series instead.
- **71 Milestones** has 121 rows in `items1` (`id`, `name`, `link`, `description`, `iso`,
  `experience`, `new_date`, `checked`, `new`, `double_point`, `checked2`, `iord`), `visited`
  equal to `score`. The page then asks `series/get-auto-milestones` (no fields; `data` a
  list of item ids "calculated automatically", their boxes disabled) and
  `series/get-milestones-for-user` (no fields; `data` rows `{m: item id, c: "0" or not}`),
  the second every five seconds. Milestones have no places on the map. Whether a tick of a
  milestone that is not automatic is accepted was not tried.
- **`items1` in ordinary series too.** Experiences (17) has 126 rows in `items1` beside 590
  in `items2`, no id in both. Python's `series_items`, which `apply` uses to refuse a tick of
  an item that is not in its series, reads `items2` only, so such an item would be refused:
  the safe direction, and a gap to close only with the owner, since it is a precondition of
  a write.

The page also links `ajax/excel/` beside each series, a spreadsheet of one series: no
lighter than `seriesSingle`.

---

## Tiles

```
https://maps.nomadmania.travel/nomadmania-maps.json     the style
https://maps.nomadmania.travel/tiles/countries/{z}/{x}/{y}.pbf   z0-12
https://maps.nomadmania.travel/tiles/regions/{z}/{x}/{y}.pbf     z0-12
https://maps.nomadmania.travel/tiles/dare/{z}/{x}/{y}.pbf        z0-12
https://maps.nomadmania.travel/tiles/series2/{z}/{x}/{y}.pbf     z3-17
```

Bodies are **gzipped** without a `Content-Encoding` worth trusting — sniff for
`1f 8b` and decompress before decoding the MVT.

Most tiles do not exist: 204, 404 and 410 mean "nothing here". Anything else that
is not a tile — a timeout, a 500, a login page — means "not known", and must not
be read as empty or kept.

Two properties make this the most useful surface of the three:

**It is authoritative where the API is stale.** The region layer carries the
current ids; the reverse geocoder does not.

**`series2` geocodes every series at once.** Each object of every series appears
as a Point tagged with its own `id` — the same id `my_series/toggle` wants — and
its `series_id`:

```json
{"id": 78955, "series_id": 58, "name": "Rome: Trevi Fountain",
 "series_name": "Urban Legends", "no_visited": 3884}
```

The layer is **not decimated between z9 and z15**: a test box over Rome returned
the same 116 objects at either. Harvesting at z9 rather than z15 saves thousands
of requests — 4,090 tiles instead of 8,959, for identical results.

**That does not extend to arbitrarily coarse zooms, and reading it as "use the
coarsest zoom you like" is wrong.** A global sweep at **z4** returned **31** of
the 211 World Capitals. Below z6 the layer drops objects, lone ones included: one
remote tile held 3 objects at z6, 2 at z5 and 1 at z4, so a coarse tile with
nothing in it is not an area with nothing in it.

**z6 shows what z9 shows.** Measured over the whole map on 2026-12-09
(`wanderfill series-objects harvest`, Swift): all 4,096 z6 tiles were read, 1,066
held objects, and z9 was then read in the 12,875 tiles where z6 showed one. Every
one of the 72,933 objects found at z9 had been shown at z6, and every object z6
showed was found at z9, compared by id. That is 16,971 requests for the globe.
All 211 World Capitals were among them. This page used to say that a z6 harvest
of that series returned 113: either that harvest did not read all of z6, or the
layer has changed since. z9 remains the zoom to take coordinates from (a z6 tile places an object
to about 150 m, a z9 tile to about 20 m), and a harvest should repeat the
comparison by id, not trust this paragraph: it is one day's measurement.

**A tile also holds the objects just past its edges**, about 80 of its 4,096
units on each side, so an object near an edge is in two tiles, or in four at a
corner. Count ids, not features. An area with no object answers 204.

**The tiles and the lists do not count the same things.** That harvest found
objects of 70 series, and `series/get-list` has 69 rows. World Heritage Sites has
1,352 objects on the map under 1,272 names, against a `count` of 1273: a site of
several countries is drawn once in each, every one with an id of its own (Struve
Geodetic Arc ten times). World Capitals has 211 on the map and 211 in the list.
The map's total, 72,933, is below the 75,449 ids the lists held on 2026-11-24.
Which ids are on one side only, and whether an id that is only on the map can be
ticked, was not established: `wanderfill series-objects check FILE --ids` prints
them and needs the token.

The cheaper trick is not a coarser zoom but **fewer tiles**: harvest at z9 but
only the tiles the user's own track passes through. For one profile that was 195 tiles at
z6 instead of 4,096 for the whole globe, and it cannot miss anything, because a
series object the user was never near is not a candidate anyway.

---

## Traps

Every one of these was hit for real, and each cost a wrong write or a wrong
number.

### `add-visit` silently creates a trip

Each new visit is wrapped in an auto-created single-region trip with an empty
description. You cannot switch it off. Forty-two of them appeared unannounced on
the first run.

### A visit counts twice as easily as once

A visit counts whether it is standalone **or** owned by a trip. Filtering
existing visits by `trip_id is None` therefore makes any region whose visit
lives inside an auto-created trip look empty — and a second visit gets added.
That mistake produced 50 duplicate visits.

The corollary matters when building trips: if every region already has a
standalone visit and you then create trips covering every journey, the totals
inflate by the number of first visits. 729 real visits became 999. Either the
trips own everything (which requires deletions), or each region's *first*
journey stays standalone and only *repeats* go into trips.

### `new-trip` requires a field it never reads

The site builds a trip object in JavaScript and pushes it through
`URLSearchParams`, so `regions` arrives as the literal string
`[object Object],[object Object]` while the real payload travels in
`regions_json`. The server checks the first key **exists** before it reads the
second. Send both.

```python
payload = {
    "description": "",
    "date_from": start.isoformat(),
    "date_to": end.isoformat(),
    "regions": ",".join("[object Object]" for _ in regions),
    "regions_json": json.dumps(regions),
}
```

### `update-visit` is a replacement, not a patch

Omitted fields are overwritten, not preserved. A hardcoded `quality: 3` turned a
region marked *lived here* into *good visit*. Always read-modify-write, and take
the maximum of existing and intended quality so an update can never downgrade.

### A transit does not mark the region

A region whose only visit has quality 1 is **not** in
`maps/get-visited-regions-ids-simple` and does not move the region count. The
visit is real — `get-visits-to-region` returns it and `quickEnter/get-regions`
shows `best_visit_quality: 1, no_of_visits: 1` — it simply does not count. Measured
in October 2026: two `add-visit` writes, one at quality 2 and one at quality 1,
moved the region count by one. An already-marked region keeps its best quality
when a quality-1 repeat visit is added to it.

### `visited` is not a boolean

`get-regions-mqp` returns `visited` as the area's own id rendered as a string —
`"1142"` when visited, `"0"` when not. Reading it as a boolean reports a false
zero. Use `maps/get-visited-dare-ids-simple`.

### The geocoder runs on stale polygons

Roughly **14%** of the ids `location/get-region` returns no longer exist in
`regions/get-regions-list-2`. Observed: 463 Cyprus → 1592/1593, 49 Portugal →
1312, 208 Hungary → 1376, 87 Austria → 1378/1379, 12 Greece → 1594, 1387
Switzerland → 1494/1508. Validate every id, and repair the failures with
point-in-polygon against the region tiles.

Note that one dead id can map to *several* live ones — Austria and Switzerland
were both split — so the repair has to be per-coordinate, not a lookup table.

`-1` is not a stale id; it is the server saying the point is over open water.
Leave those unresolved rather than snapping them to the nearest land.

### Series proximity is weak evidence

Measured against 392 objects a user had already ticked by hand: a 1 km radius
re-finds 33% of them while offering 2,770 candidates; 10 km re-finds 84% while
offering 9,839. Venue series pack hundreds of objects into one city centre and a
day-level track carries one point per city, so there is no honest threshold.
Match cities by **name** and airports by **distance**, and validate any rule
against what is already ticked before letting it add anything.

---

## KYE — the one list with no inference in it

**Know Your Earth** is not a series and is not on the legacy surface. It has its
own module, and the page describes it as manual — *"Mark quadrants as visited by
clicking the map."*

**It may not be entirely manual, and this is unresolved.** Nothing derives it
promptly: a profile with 391 regions and 103 countries read 0/434. But hours
after 93 quadrants were ticked deliberately, the count read 100 — and six of the
seven additions were boxes the account has **no coordinate inside**, in countries
it has visited (Greenland, Russia, Tajikistan, Brazil, Queensland, the Pacific).
Either the user ticked them by hand in the browser, or something server-side
derives quadrants from region visits on a delay, exactly as YES does. Nobody has
distinguished the two. **Do not tell a user KYE is purely manual**, and re-read
the count before and after any write rather than assuming your ticks are the only
ones that moved it. Nothing derives it from your regions,
so a profile with 391 regions and 103 countries can sit at **0**, as this one
did until it was filled in deliberately.

```
read   POST /webapi/kye/get-kye
       -> { result, visited: [qid…], max: 434, regions: [{qid, name}…] }

write  POST /webapi/kye/set-kye   { qid, visited: 0|1 }   (client: mark_kye sends 1, unmark_kye sends 0)

shape  GET  /static/json/kye.json          the quadrant geometry the map draws
```

Cells are **10°×10° graticule boxes**, named `"50/40N  10/20E"` — the numbers
already carry their sign, so parsing is just the four integers. 469 rows are
returned against a `max` of 434, because the polar rows share names and are
grouped: `markQ` in the page JS special-cases `qid > 612`, toggling those as one.

**This is the only list on the site where a claim needs no judgement.** Regions
need polygons and have a 14% stale-id problem; series need a distance threshold
somebody has to choose; DARE needs point-in-polygon. A KYE cell is arithmetic on
a coordinate — inside the box or not. So the usual caveats about interpolation do
not apply, and the *evidence* is as strong as evidence gets.

One caveat does survive, and it is the same one as everywhere else: **a
coordinate is not a visit.** A photo taken from seat 27A puts a coordinate in a
mid-ocean cell, and on this profile several single-point cells are exactly that.
Grade by point count and by time spread, show the counts at several thresholds,
and let the user pick — the rule from §6 for series applies unchanged.

### Finding the endpoint, since it took three wrong turns

`/kye/` is a JPEG. The page is `/earth/`, and its API is invisible in that HTML
because the app is injected: `nm-toolkit.js` reads `target-engine-page="my-earth"`
off a div, fetches `/wp_pages/my-earth` for the markup, then `/wp_pages/my-earth.js`
for the behaviour. **That is the general pattern for this site** — `/wp_pages/<key>`
and `/wp_pages/<key>.js` for modern pages, `/nm_pages/<page>` for older ones.
Grep the `.js`, do not guess function names against the API.

---

## YES, in full

**This is the only YES section. If you find another one anywhere in this repo
that disagrees with it, this one is right and the other is a leftover** — that
happened once already, and an agent read the stale copy.

**YES = "Years Elapsed Since".** For each of the 196 countries (193 UN members
plus Palestine, Taiwan and Kosovo), score it:

| situation | score |
|---|---|
| visited in the current calendar year | 0 |
| visited in the previous calendar year | 0 — an explicit "gift" |
| visited before that | current year − year of last visit |
| **marked visited, no year recorded** | **8** (measured, not published — see below) |
| never visited | the traveller's age in years |

Sum all 196. **Lower is better** — it measures how *recently* you travel, not
how widely. Nothing is computed for anyone under 20.

### The undated row is measured, not documented

NomadMania publishes the first, second, third and fifth rows. It says nothing
about a country marked visited whose year is unknown. On one profile, across one
batch run, those read **8** — before the batch every visited country read 8, and
afterwards only the genuinely undated ones did. `UNDATED_YES` in `client.py` is
that number.

That is one account on one night. It has not been checked against a second
profile, a different age, or a different year. **Do not present it as the rule**,
and if a recomputation ever disagrees with `yes_stored` on undated countries,
suspect this constant before suspecting the server.

### Consequences, in the order they bite

1. **Undated costs 8, not your age.** The gap between "claimed but undated" and
   "dated recently" is 8 points; between "never been" and "dated recently" it is
   your whole age. Backfilling is therefore worth far less than it looks, and
   travelling somewhere new is worth far more.

2. **Dating a visit can gain or lose, and you must compute which.** Use
   `yes_delta(current, year)`. With an undated country at 8 in 2026: a 2026 or
   2025 visit gains 8, a 2019 visit gains 1, **2018 breaks even, and anything
   earlier is a loss** — a country goes 8 → 13 by being dated thirteen years back. The
   break-even moves every January, so do not carry "eight years" around as a rule.

3. **It may be worth nothing at all.** YES reads a country's *most recent* visit.
   Dating one region of a country that already has a later year elsewhere changes
   the country score by zero. Check `yes_scores()[cid]["last_year"]` first.

4. **A remembered year beats an invented day, and costs nothing.** YES reads only
   the year, so a `YearOnly` visit scores exactly what a precise date would.
   There is never a scoring reason to manufacture a day.

### The stored field lags — read it twice

`slow/get-slow-app`'s `yes` is batch-computed. It is **correct**, but between a
write and the next batch it reports the old world, and a single reading of it
misleads badly: at 02:00 it returned a flat 8 for all 100 visited countries; at
03:00, after a batch, 189 of 196 matched the rule above and the total had fallen
4736 → 4036. An afternoon went into concluding from the first reading that the
field was inert.

So: **read, write, wait for the batch, read again.** `region_years()` is the live
signal in between. `yes_scores()` recomputes the rule as a cross-check, but where
the two disagree the server is usually right — its territory handling (Greenland
under Denmark, Åland under Finland) beats matching regions to countries by flag.

Seven countries still disagree on the profile this was measured on, and nobody
has enumerated them. If you are relying on the recomputation, do that first.

---

## Derived scores

Countries, UN, ATLAS, SLOW and YES are all computed from marked regions. There is
nothing to write. To *read* them, use `profile/get-profile-data` — they are its
`scores` — rather than recomputing.

- **ATLAS** replaced UN+ on 11 November 2026 (nomadmania.com/launching-atlas-list/):
  137 "Additional Territories, Lands and States", with the 193 UN members and
  England taken out, reviewed every year, scored from marked regions (Juan
  Fernandez from DARE). `score_atlas` is the score and `atlas_count` beside
  the scores is the size. `score_unp` is still in the answer, read 2026-11-25,
  and the profile page no longer offers UN+: do not quote it. UN itself is now
  the 193 members; Kosovo and the Vatican left it in June 2026.
- **UN+**, until then, was NomadMania's "UN countries and territories", 265 of
  them (the figure was in the profile page's tooltip; the API returned no
  denominator). It is not the 196-row `slow/get-slow-app` list. On one profile: 102 UN,
  104 visited rows of the 196, 108 ids from `get-visited-countries-ids-simple`,
  114 distinct region flags — and 121 UN+ on the page. None of the first four
  reproduces the fifth, which is why the card quoted `score_unp` until
  ATLAS replaced it. The lesson carries over: quote the profile's own score.

- **YES** — "Years Elapsed Since". Per country: 0 if visited this calendar year,
  0 if visited last calendar year (an explicit "gift"), otherwise the years
  since the last visit; and **your age in years for a country never visited**.
  Sum over all 196. **Lower is better.** Filling in old dates makes it worse,
  which surprises people; say so before doing it. A country marked visited but
  carrying no year anywhere scores the full age too, so it costs exactly as much
  as never having gone.

  See **YES, in full** above — the whole account lives there, including the
  fact that the stored field lags and that an undated country scores 8. Nothing
  about YES is repeated here on purpose.

- **SLOW** — countries where 11 / 31 / 101 days were spent.
- **DEEP** — depth of coverage within countries.
- **KYE** — "Know Your Earth". 434 scoring quadrants; see its own section above.
- **DARE** — extreme-travel areas, 1701 in the catalogue, marked binary.

`user/get-settings` also carries `homebase` and `homebase2` — the user's
declared home regions. Trip segmentation otherwise has to guess home from the
modal region of each year, so when these are set they are strictly better
evidence.

---

## Verification has no endpoint — do not go looking for one

Worth stating because an hour was spent looking. Badges are visible on a
profile, but **verification itself is out of band**: a committee picks a random
sample of what you claim — 60 regions, ~40 countries — and you answer by email
with documents, inside three months for countries and six for regions. Regional
verification wants at least 45 of the 60 answers to be *Class 1* evidence
(selfies with a landmark, serial photos within the region, dated diary entries,
hotel bills in your name, ATM slips with a place and a date); Class 2 — ordinary
photos, a friend vouching, a described route — covers the rest.

There is no `verification/*` module, nothing to upload, and nothing to poll. The
only thing a client can usefully do is what `wanderfill evidence` does: index
the user's own evidence against the regions they claim, locally, so the answer
exists before the question does.

The one API-adjacent consequence: verification is a *reason to be careful about
what gets written*, not merely to be careful about writing. A region added
without evidence is a region that has to be defended later by the account
holder, in person, to people who do this professionally.

---

## robots.txt

`Disallow: /webapi/`. That is a crawler directive; it does not bind an
authenticated first-party client acting on its own account. It is still a clear
statement of intent, and it should shape behaviour: no unauthenticated access,
no enumerating reads, no indexing, no touching anyone else's data.

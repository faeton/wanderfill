# Sources, current state and API

Required instructions for the matching task, continued from [AGENTS.md](../../AGENTS.md). Read the relevant guide in full before acting; the root rules still apply.

Before profile work, also read onboarding.md §1 for authentication. Before using photos as evidence, read evidence.md. Writes require applying.md and the relevant command guide.

Numbered section references (such as §5 or §7) use the [root section index](../../AGENTS.md#task-guides); guide filenames are relative to this directory, and code/data paths are relative to the repository root.

---

## 2. The three surfaces

| Surface | Base | Auth | What lives there |
|---|---|---|---|
| Modern API | `nomadmania.com/webapi/<module>/<action>` | `NMTOKEN` header | regions, visits, trips, DARE, countries, geocoding |
| Legacy AJAX | `nomadmania.com/ajax/V2/`, `/ajax/my_series/` | `token` **form field** | all 69 series: WHS, capitals, … — **not KYE** or **TCC**, which have their own |
| Tiles | `maps.nomadmania.travel/tiles/<layer>/{z}/{x}/{y}.pbf` | none | current polygons and every series object's coordinates |

All API calls are `POST` with `application/x-www-form-urlencoded`. Tiles are
gzipped MVT with no honest `Content-Encoding` — sniff for `1f 8b` and
decompress.

If you cannot find an endpoint for a feature, **do not guess function names**.
Check whether the page is an iframe: the series API was invisible for an hour
because `/series_single/22/` is a shell around `/nm_pages/series_single.html`.
Fetch the inner document and grep it.

---

## 3. Read the current state first, always

Never plan against a cached assumption. Snapshot before you think.

```
maps/get-visited-regions-ids-simple      -> flat id list, cheapest state check
maps/get-visited-dare-ids-simple         -> same for DARE (trust this one)
regions/get-regions-list-2               -> the live 1381-region catalogue
quickEnter/get-visits-to-region {region} -> EVERY visit record for one region
trips/get-trips-for-year-app {year}      -> what trips already exist
slow/get-slow-app                        -> 196 SLOW/YES countries, visited flags (not ATLAS)
profile/get-profile-data {profile_id}    -> the numbers the profile page shows: UN, ATLAS, NM, ranks
user/get-settings                        -> incl. `homebase` / `homebase2`
```

`user/get-settings` is worth reading before you segment anything: `homebase` and
`homebase2` are the regions the user has *told* NomadMania they live in. That is
a statement, and it beats inferring home from whichever region dominates a year.

**`quickEnter/get-visits-to-region` returns both standalone and trip-owned
visits and both kinds count.** Filtering to `trip_id is None` is the single
most expensive mistake available here — it created 50 duplicate visits.

---

## 4. Getting a location history in

Any source reduces to the same shape: `date, lat, lon`, one row per day
minimum. Photo libraries, GPX, Google Timeline, a CSV the user typed by hand.
Deduplicate to distinct coordinates before geocoding — a 4,868-day track is
usually only ~2,000 distinct points.

**Sources answer different questions. Open all of them, and know what each
cannot say.**

| source | resolution | blind spot |
|---|---|---|
| local Photos library | per photo, timestamped | thin or empty before iCloud; has *yesterday* |
| a day-level track (`track.csv`) | one row per day per city | no intra-day movement, so no speed; city labels are suburb-level and inconsistently spelled |
| user memory | a hypothesis | can be wrong, however sure it sounds |

The freshest source matters for a trip happening *now*: a phone that has not
synced means the server-side library stops weeks ago and the newest trip is
missing entirely. But "check the freshest first" is exactly wrong for old
travel — a library that begins in 2018 has nothing to say about 2013, and
reading only that one produced "no evidence either way" for a year the
day-level track covered in full. **A source that cannot see the year is not
evidence of absence.**

**On the road, resolve per photo, not per day.** One point per day is fine for a
stay and wrong for a drive: a day crossing three countries averages into one
region and the other two vanish. Never interpolate between points either — what
was crossed unphotographed stays unclaimed.

### Geocoding

```
location/get-region  {lat, lng, share:0}
```

**`share=0` is mandatory.** Without it this endpoint publishes the coordinate as
the user's live location. Geocoding an archive without it writes a nonsense
travel diary in public.

**`share` also changes the response shape.** With `share=0` the answer is
`{"result":"OK","region":181}`; without it, `{"nm":{"id":181},"dare":…}`. If
every coordinate comes back unresolved, you are parsing the wrong shape — do not
go looking for a data problem. And `-1` means open water, not a stale id.

### Repairing what comes back

Roughly **14% of the ids this returns no longer exist.** The geocoder runs on an
older polygon set than the catalogue. So:

1. Check every returned id against `regions/get-regions-list-2`.
2. For any id that is absent, re-resolve the coordinate by point-in-polygon
   against `tiles/regions/{z}/{x}/{y}.pbf` at z≈10–11.
3. For coastal points that fall in no polygon, widen to a 3×3 tile neighbourhood
   and take the nearest polygon within a stated tolerance.
4. Points still unresolved are **open ocean or flights. Leave them unresolved.**
   Do not snap them to the nearest land.
5. A tile that timed out or answered 500 is not an empty tile. The point is
   `tile_error`, whatever polygon is next door; it has no region, is not cached,
   and the next run asks again. Do not call it ocean, and do not plan from a run
   that has any near the place in question. A wrong `tile_nearest` cached by a
   version that did not know this looks like a right one: `--refresh` re-asks
   only points with no region, so delete the coordinate cache to re-ask them all.

---


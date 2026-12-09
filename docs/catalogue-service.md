# A catalogue service for the apps: design

Proposed 2026-12-09, for the owner to decide on. Nothing here is built or deployed yet.

## Why

The apps read NomadMania directly and keep doing so: the profile, ticks and every write
stay between the device and NomadMania (R11). Some things the apps want are not the
profile and are the same for every user, and fetching them from each device is slow,
repeats work, or tells third parties what each user looks at:

- **every series object's place** (`series-objects.bin`, 660 KB, harvested from the
  public `series2` tiles at z9). It is bundled now and goes stale with each build.
- **a picture and a short text for an object**, which NomadMania does not have: its
  catalogue text is rich for World Heritage Sites and mostly the name again elsewhere
  (the app now shows it, from the lists it reads anyway: `ObjectTexts`).
- later, other public, derived data: which objects have no place on the map per series,
  region and object search indexes, map tiles of our own.

## The one rule

**The service holds public catalogue data only.** Never a token, a profile, a tick, a
visit, a location or anything that says who uses the app. It is built from public
sources (NomadMania's public tiles, Wikimedia) on a machine with no token, and served as
files. An app that cannot reach it works as today, without pictures.

## Pictures and text from Wikimedia: measured

A prototype (2026-12-09, `docs/` keeps no copy of its data; method below) took 132
objects across 45 series from 14 z9 tiles on six continents, and judged every candidate
any rule produced by hand (110 pairs).

| rule | coverage | precision |
|---|---|---|
| nearest Wikipedia article within 500 m, title similar (≥ 0.6) | 54 % | 83 % |
| the same within 2 km | 61 % | 73 % |
| **E: Wikidata search, similarity ≥ 0.85 within 1 km, or exact (≥ 0.95) within 10 km; else Wikipedia geosearch 500 m at ≥ 0.85; else nothing** | **56 %** | **74 of 74 judged right** |

- A loose rule is wrong one time in five (a neighbouring museum, the city instead of its
  market, the ferry wharf instead of the ferry). A wrong picture is worse than none, so
  rule E is the one: no error in 74 (an upper bound of about 4 % on the error rate), and
  90 % of the objects that had a right answer anywhere. The thresholds were tuned on the
  same sample: **a fresh sample of 100 or more is checked before it ships.**
- 95 % of E's matches have a picture and 89 % an English extract. Museums and landmarks
  match well (65-71 %), festivals, dishes, roads and experiences poorly (about a third),
  airports not at all by name: match those on the IATA code (Wikidata P238).
- Reject disambiguation pages, and a city or administrative unit unless the series is
  one of cities. Keep the Wikidata id with every match, so one can be traced and fixed.

**Licences.** Images seen: CC BY-SA 2.0-4.0, CC BY 2.0-4.0, CC0, public domain, the Free
Art License; no non-free image (`pageimages` returns free images only; check `NonFree`
anyway). Most require attribution: the app shows the author (HTML stripped), the licence
linked to its text, and a link to the Commons page, under the picture. Extracts are
Wikipedia's, CC BY-SA 4.0: "From Wikipedia", linked. Wikidata descriptions are CC0.

**Cost.** About 2.3 requests per object batched, so a first crawl of all ~73,000 objects
is about 170,000-230,000 requests: a day at two a second, gently, then only refreshes.
About 640 bytes per match and 60 per "none": some 30 MB of records.

## Shape

```
builder (no token: dev, or a scheduled job)          service (static files + CDN)
  series2 tiles z9 ──► objects file, dated ─────────► /v1/objects.bin
  Wikidata / Wikipedia / Commons ──► matches ───────► /v1/media/<z6 x>/<z6 y>.json
                                                       (records for one z6 tile, gzip)
device: asks the z6 tile of the area it shows, keeps it in Caches; images either
  hotlinked from upload.wikimedia.org thumbnails, or proxied and cached by the service
```

- **Sharded by area, not by object.** A device asks for a z6 tile's records (a few
  hundred objects, tens of KB) when the map shows it, so the service learns only a coarse
  area, the same an ordinary map tile request tells a tile server, and never which object
  was opened. Per-object requests would tell it every tap.
- **Images.** Hotlinking Wikimedia's 640 px thumbnails needs no storage, and tells
  Wikimedia which picture is opened. Proxying them through the service keeps that with us
  and lets them be re-encoded (median 200 KB as served; 50-80 KB re-encoded, some 3 GB for
  the ~41,000 objects with a picture). Start by hotlinking only what the user opens, with
  the device's URL cache; move to the proxy if it matters.
- **Versioned and dated.** Every file says when it was built and from what; the app shows
  "pictures as of" and keeps working on an old one.

## Where it runs: the choice

| | Cloudflare (R2 + a Worker, or Pages) | de1 (the owner's server) |
|---|---|---|
| static files and CDN | built in, global, free tier ample | nginx, one location |
| image proxy and re-encode | a Worker with Images, or pre-encoded in R2 | a small service + disk |
| the builder | not here: it runs on dev or de1 and uploads | can run beside it |
| privacy | Cloudflare sees the coarse area requests | only the owner's server does |
| cost and care | near zero, no machine to keep | the machine is there already |

Recommendation: **Cloudflare R2 behind a custom domain for the files, the builder on
dev**, which needs no token and can reach the public sources. de1 if the owner prefers to
keep every request on their own machine.

## Order

1. The builder in Python, in the repo (`wanderfill catalogue build`): tiles to the objects
   file (Swift's `series-objects harvest` does this today), then rule E over every object,
   batched and gentle, resumable, writing the z6 shards. A fresh judged sample before
   anything ships.
2. Publish the files (the owner chooses where, and approves the first upload).
3. The app: the z6 shard for the area shown, the picture and attribution in the object
   sheet, Wikipedia's extract where NomadMania's text is only the name.
4. The objects file from the service instead of the bundle, with the bundle as fallback.

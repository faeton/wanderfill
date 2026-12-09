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
visit or anything that says who uses the app. Its access log is another matter: every
request carries an IP, a time and, for a shard, a z6 cell (about 5.6° across), so whoever
runs it processes coarse locations and is named as such in the app's privacy note. The
builder refuses to run with a NomadMania token in its environment. It is built from public
sources (NomadMania's public tiles, Wikimedia) on a machine with no token, and served as
files. An app that cannot reach it works as today, without pictures.

## Before anything is published: NomadMania's catalogue is theirs

The tiles are public to read, not licensed to redistribute. A file of every object's id,
series, name and place, served to every install, is a copy of NomadMania's catalogue.
**Ask NomadMania before the objects file is published**, and until then build it on the
device or keep it to the owner's own builds. The same question covers the bundled
`series-objects.bin` in any build given to others (TestFlight beyond the owner, the App
Store). Wikimedia's material is different: its licences allow reuse, with the conditions
below.

### Done instead: the device makes the file itself, when asked (2026-12-09)

The app no longer needs the file from us. Zoomed out with no file on the device, a line
offers "Groups of objects need every object's place: about 14 MB from NomadMania's map",
and the account screen has "Download object places". Tapped, the app reads NomadMania's
own public `series2` tiles at z6 (4,096 asked, about 1,070 with objects; 133 s and 16 MB
on the Mac's simulator) and writes the file on the device: the same tiles the map reads,
from NomadMania to this user, with nothing passing through us. Nothing is fetched until
it is tapped; a tile that did not arrive replaces nothing.

Against the z9 harvest, z6 has every object (72,933 of 72,933, same ids), at a median of
45 m and 95 m at the 99th percentile, finer than a group below z9 needs. 243 objects
(0.3 %) sit more than 1 km from their z9 place, 200 of them over 50 km: objects drawn at
more than one place (a site of several countries), where the two zooms keep a different
one. For the groups that is one dot in another group; it is not a place for anything else.

The bundled file stays in the owner's own builds and the downloaded one takes its place.
A build given to others carries none until NomadMania has said yes.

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

**What else the rule needs (review, 2026-12-09):**
- *Similarity* is defined: the object's name after the place prefix NomadMania puts
  before a colon ("Rome: Trevi Fountain" is "Trevi Fountain"), against the article's
  label, title or a matched alias, by token Dice and character ratio, the best of them.
- The 10 km arm is for exact names only, and not for generic ones ("Old Town", "Central
  Park", "St Mary's"): those need the 1 km arm.
- A type guard: no city or administrative unit, island or region wins unless the series is
  of those.
- An override file, object id to a Wikidata id or to *none*, applied after the rule, so a
  wrong pair is fixed without a recrawl.
- The fresh sample is judged per class (museums, landmarks, nature, events, transport,
  airports by IATA), not pooled: at 73,000 objects 1 % is hundreds of wrong pictures.
- A picture whose file changes under the same Wikidata id is held for a look before it is
  published (vandalism).

**Attribution is a record, not a caption.** Each picture carries its author (HTML
stripped), licence name and version, licence URL, Commons file page, and Commons'
`Restrictions` (personality rights, freedom of panorama), which `NonFree` does not show;
a restricted picture is not used. An extract carries the article's URL, its licence and
"excerpt". A re-encoded picture says it was modified. So a record is about 1-2 KB with an
extract, not 640 bytes: some 60-100 MB in all.

## Other sources of pictures and text: surveyed (2026-12-09)

Ranked, with what each needs and learns; sources linked in the survey, not repeated here.

1. **Wikimedia, further.** Commons "depicts" (`haswbstatement:P180=Q…`) for items with no
   lead image, Wikivoyage banners (P948), and OpenStreetMap's `wikidata` and
   `wikimedia_commons` tags (Overpass, on de1) to find Wikidata ids the name search
   missed. Free licences, a batch on the server, nothing about the user. Request only
   Wikimedia's standard thumbnail widths (120, 250, 330, 500, 960 px): other widths are
   rate-limited since February 2026.
2. **Text for every object.** The Wikidata description (CC0), else a template ("World
   Heritage Site · Peru"); where a Wikipedia lead exists, optionally a one-line summary of
   *that text only* by a small model in one offline batch (a few dollars for 73,000),
   rejected if it names anything the source does not. Labelled "summary of Wikipedia".
3. **The owner's own photos near the object**, on the device (PhotoKit, own camera only,
   within some metres), shown as "your photo here", never as the object's picture.
   Nothing leaves the device.
4. **On-tap buttons, labelled:** Apple's place card (`mapItemDetailSheet`, iOS 18) and Look
   Around, free, Apple sees the coordinate; the app cannot take Apple's photos out or keep
   them. Google Places photos only behind an explicit button: billed per view, no caching
   allowed, and it tells Google the object.
5. **Not used:** street-level images as the picture (the street, not the museum),
   "photos near" from Flickr, Openverse or Commons geosearch without a human check (near is
   not of), Foursquare, TripAdvisor and Yelp (no caching), grounded model output (its terms
   forbid showing one user's answer to others), and generated images (they mislead).
6. **Fallback:** the series' own icon.

## Decided (the owner, 2026-12-09)

- The server is **de1**.
- Pictures load **directly from Wikimedia** (standard thumbnail widths), from the device.
- NomadMania is asked about their data when the product is nearly ready, possibly as a
  collaboration (an official app, paid users, referrals).

## Shape

```
builder (no token: dev, or a scheduled job)          service (static files + CDN)
  series2 tiles z9 ──► objects file, dated ─────────► /v1/objects.bin
  Wikidata / Wikipedia / Commons ──► matches ───────► /v1/media/<z6 x>/<z6 y>.json
                                                       (records for one z6 tile, gzip)
device: asks the z6 tile of the area it shows, keeps it in Caches; images either
  hotlinked from upload.wikimedia.org thumbnails, or proxied and cached by the service
```

- **A manifest and immutable files.** `/v1/manifest.json` (small, no place in it) names the
  build, its date and each shard's hash; shards are served at hashed, immutable URLs, so
  no cache serves an old one by mistake. The manifest's date is what "pictures as of"
  shows; the manifest can also turn pictures off without an app release. An unreachable
  manifest leaves the app on what it has, and on the bundle.
- **The app trusts nothing it is given.** Picture URLs are accepted only on
  `upload.wikimedia.org` thumbnails; text is shown as plain text, never as HTML. The
  upload credential is the service's one secret: a bad publish reaches every install.
- **Its own session.** Requests to the service and to Wikimedia go through a URLSession
  that never carries the NomadMania token, its cookies, a user id or a Referer.
- **Sharded by area, not by object.** A device asks for a z6 tile's records (a few
  hundred objects, tens of KB) when the map shows it, so the service learns only a coarse
  area, the same an ordinary map tile request tells a tile server, and never which object
  was opened. Per-object requests would tell it every tap.
- **Shard size.** z6 cells over Europe hold thousands of objects: a cell over a size cap is
  split to z7 or z8 (a finer area, so only where needed). An empty cell is an empty file.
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
| privacy | Cloudflare logs IP, time and a z6 cell: a processor, named in the app's privacy note | the owner's server logs the same |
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

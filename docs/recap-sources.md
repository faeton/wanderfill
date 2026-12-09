# Recap sources: Apple Photos and Immich

Status: design, 2026-12-09. Nothing here is built. It extends `docs/recap.md` (its section
13, "Immich", is replaced by this file). The design was written by Codex and Grok
independently, advisory only, and merged after checking their claims against the code. The
Immich half was written without a running server. Section 10 lists what a live install has to
answer, and section 11 holds the answers once they are measured.

Marks: **code**: read in this repository or in [immich-my](https://github.com/faeton/immich-my)
(`immy`), not executed. **upstream**: vendor documentation, not checked on an install.
**live**: settle on a running server (section 10). **ours**: the engine computes it.

## 1. Decisions

1. **One engine, several products.** `wanderfill recap` is the entry point. A year recap and a
   trip recap are separate directors over shared material: selections, cached media,
   per-aspect framing and the renderer.
2. **Sources are read-only adapters.** Photos: a copy of `Photos.sqlite` (with its WAL) plus
   exports through Photos/PhotoKit for picked shots. Immich: bulk metadata from an export
   file made beside the server (section 6), per year or range, as the default; the HTTP API
   for asset-row deltas, media, and installs without that tool. The engine never writes to either library, never opens Immich's
   Postgres, and never imports `immy`.
3. **Five places, kept apart:** where the catalogue lives, where each rendition's bytes are,
   where analysis runs, where rendering runs, and what is reachable now. A local Immich does
   not mean local original paths, and a remote Immich does not mean remote rendering.
4. **Facts carry provenance, and unknown is a state.** A trip membership by time gives no
   place. A day in two countries keeps each photo's own country. A guess is stored apart,
   drawn with ≈, and becomes a fact only when the owner confirms it, in their words.
5. **Selections are the asset.** Picks, framings and verdicts are migrated losslessly, and no
   step regenerates them.
6. **The renderer gets a sealed bundle:** a timeline plus local files. It has no credentials,
   runs no queries and fetches nothing.

## 2. Five places

| | Photos only | Immich, media mounted | Immich, fast LAN | Immich, slow link | Offline | Both |
|---|---|---|---|---|---|---|
| Catalogue | `Photos.sqlite` copy | export file + API | export file + API | last export; one delta pass within a budget | local catalogue | both, linked |
| Bytes | local derivatives; picks exported (iCloud-only: ~1 a minute) | a confirmed path mapping, else HTTP | previews for candidates, originals for picks | thumbs on demand, previews for review, picks within a byte budget | cache only | cheapest source holding the needed *role* |
| Analysis | local (Apple Vision on a Mac) | local, on cached previews | local | on what is cached | on what is cached | once per rendition hash |
| Render | local | local | local | local | local | local |

`asset.originalPath` is a server locator. It becomes a local path only through an explicit
mapping, with root confinement and a volume check. A mapped original is still not the
server's edited render. Reachability is an observation with a time. A failed page, an
expired key or a missing mount is "unreachable", never "deleted".

## 3. The model

Python dataclasses in `recap/model.py`; JSON at the Remotion edge.

```python
@dataclass(frozen=True)
class Prov:
    kind: Literal["embedded", "library", "library_correction", "sidecar",
                  "user", "computed", "suggestion"]
    source_asset: str | None = None; field: str | None = None
    method: str | None = None        # "same-day-nearest", "bbox", ...
    said: str | None = None          # the owner's words, verbatim
    tentative: bool = False; observed_at: str = ""

@dataclass(frozen=True)
class Known(Generic[T]): value: T; prov: Prov
@dataclass(frozen=True)
class Unknown: reason: Literal["absent", "unsupported", "not_analysed", "not_fetched",
                               "denied", "conflict"]
Obs = Known[T] | Unknown

@dataclass
class Library:    id: str; kind: Literal["photos", "immich", "immich_export"]
                  native_key: str      # Photos library uuid; Immich server + owner + library id
                  version: str | None
@dataclass
class Connection: id: str; library_id: str; endpoint: str
                  credential_ref: str  # a name in Keychain/.env, never the secret
                  last_seen: str | None; reachable: bool | None
@dataclass
class SourceAsset:
    id: str; library_id: str; native_id: str
    revision: str                       # Photos modification + edit marker; Immich updatedAt
    media: Literal["image", "video"]
    time: CaptureTime
    places: list[LocationAssertion]     # every assertion, not one resolved value
    signals: dict[str, Obs]             # favorite, rating, edited, share_count, curation, ...
    origin: Obs                         # own-camera / glasses / airdrop / other / unknown
    lifecycle: Literal["active", "trashed", "hidden", "deleted", "unseen"]
@dataclass
class CaptureTime:
    instant_utc: Obs; wall: Obs         # wall is Unknown when the offset is unknown, never UTC
    offset_s: Obs; zone: Obs; clock_correction: Known[int] | None  # per camera per trip
@dataclass
class LocationAssertion:
    point: tuple[float, float] | None   # never (0,0), never Photos' -180 sentinel
    place: Place | None                 # namespaced: iso3166, nm-region, apple-revgeo, immich-geodata
    prov: Prov

@dataclass
class Capture:   id: str; members: list[str]; links: list[IdentityLink]   # same shot, any library
@dataclass
class Group:     kind: Literal["live_pair", "raw_jpeg", "burst", "stack", "scene"]
                 members: list[str]; representative: str | None; prov: Prov
@dataclass
class Rendition:
    id: str; source_asset: str
    role: Literal["thumb", "preview", "original_still", "edited_still", "raw",
                  "live_motion", "original_video", "video_proxy", "poster"]
    revision: str; digest: str | None; size_px: Obs; duration_s: Obs; colour: Obs
    geometry: str                       # orientation/crop space: framing and faces bind to it
    locators: list[str]

@dataclass
class Person:  id: str; names: dict[str, str]; is_me: Obs   # Photos' "me" or the owner; Immich has none
@dataclass
class FaceObs: source_person: str | None; person: str | None; rendition: str
               box: tuple[float, float, float, float]       # normalised, top-left, oriented
               landmarks: tuple[str, list] | None; detector_conf: Obs; quality: Obs

@dataclass
class EditorialGroup: id: str; kind: str; title: str; window: tuple[str, str] | None
                      source: str   # photos_highlight, immich_album, wanderfill_trips, user, engine
@dataclass
class Membership:     capture: str; group: str            # carries no place
                      basis: Literal["source_album", "time_window", "user", "computed_scene"]
@dataclass
class SelectedShot:   id: str; capture: str
                      status: Literal["proposed", "accepted", "rejected", "unresolved"]
                      rendition_policy: Literal["current_edit", "original", "explicit"]
                      motion: Literal["still", "live", "video"]; trim: tuple[float, float] | None
                      framing: dict[str, Framing]          # 9:16, 4:5, 1:1, 16:9, each reviewed apart
@dataclass
class Slot:           sid: str; output: str; shot: str; order_key: str
                      framing_override: Framing | None; timing: Timing | None; effects: list[str]
@dataclass
class Framing:        rendition_geometry: str; mode: Literal["fill", "whole", "pan"]
                      cx: float; cy: float; zoom: float; status: Literal["suggested", "reviewed"]
```

- **The place is a view, not a write.** It is resolved in this order: the owner's, then the
  asset's own point (resolved locally against the public NomadMania tiles or Immich's own
  geodata, never a public geocoder), then the library's geocode of that asset, then nothing. A
  same-day neighbour, a bounding box and a name table are `suggestion`s.
- In Photos a Live pair is one asset with two resources. In Immich it is two assets
  (`livePhotoVideoId`), and the motion asset is not a candidate. A burst is several captures. A
  stack holds whatever somebody grouped. RAW plus JPEG is one capture with two renditions.
- Original and edit are different versions of one capture, and neither satisfies a request
  for the other.
- People are linked across libraries only after their captures are, by overlapping boxes, and
  the owner confirms. A name alone never links them.
- Nothing editorial reaches `evidence`, the reviews or a plan.

## 4. Capabilities

**C** code · **U** upstream · **V** version-dependent · **E** ours · **?** unknown · **L** live check (section 10).

| Capability | Photos | Immich | When missing |
|---|---|---|---|
| Capture instant | C `ZDATECREATED` | C `dateTimeOriginal`, equal to `fileCreatedAt` on a measured year. L1 | keep the instant |
| Wall clock / zone | C `ZTIMEZONEOFFSET`, null = unknown | C `localDateTime` (a wall clock written with `Z`: parse naive); offset = it minus the instant; `timeZone` name for ~92–96%. L1 | E `zone_fits`; camera offset |
| GPS | C; -180 sentinel | C nullable | never snap or interpolate |
| Country / city | C reverse-geocode plist; holes | C strings from Immich geodata; renamed between versions | E from the point |
| Favourite / rating | C favourite; rating ? | C `isFavorite`, nullable `rating` | null ≠ 0 |
| Owner edited | C editor bundle id | C `isEdited`; editor in beta. L4 | signal only |
| Edited rendition | U PhotoKit `.current`; AppleScript export | U `edited=true` on original and thumbnail; default is the original; not yet seen on an edited asset. L4 | never substituted; always pass `edited` explicitly |
| Shared / viewed | C private counts | ? | left out of the rank |
| Aesthetic / curation | C private scores, lag after sync | ? | E optional, coverage shown |
| Highlights, bursts | C highlights, avalanche | C stacks (asset detail or export, not search); C memories, on-this-day only. L2, L9 | E scenes |
| People, "me" | C `ZPERSON`, me-confidence | C people on search (`withPeople`), no boxes; no "me". L3 | `is_me` from Photos or the owner |
| Face boxes | C normalised centre/size | C pixel corners, top-left, in the oriented preview, with its size; per asset only over an API key, in bulk from the export. L3 | normalised, bound to the preview geometry |
| Landmarks / quality | C quality; E Vision | ? | E |
| Albums / tags | C trips; albums ? | C albums, tags | editorial input |
| Captions | ? | C `description` | E optional |
| Semantic search | ? | C smart search, page-based, ~230 ms a query. L9 | cached result sets |
| Live motion | C playback style; key time in the .mov | C `livePhotoVideoId`; the motion file keeps still-image-time. Hidden ≠ motion. L5 | stills variant, not a silent swap |
| Video proxy | U PhotoKit | C `/video/playback`: 720p h264 when transcoded, else the full original (~21%); Range works. L6 | check `encoded_video` before fetching |
| Local availability | C original on disk | C `isOffline` (server view) | per rendition, timed |
| Incremental / deletions | U persistent change token | partial: `filter.updatedAt` moves on asset rows only (not EXIF, faces, albums); hard deletions invisible to an API key; sync stream refuses API keys. L8, L10 | fresh export or full reconcile of the scope; a failed page is never a deletion |

`recap probe <library>` records one `Capability` per row: support (`supported`,
`unsupported`, `unknown`, `denied`), via (`public_api`, `private_schema`, `export`,
`computed`), the source version, coverage (populated / examined) and the time it was
checked. A missing field disables that signal only. A 4xx is `unsupported` and a 401/403 is
`denied`. Fallback is **omission, never substitution**. Scores are normalised per source, so
that media with no Photos-private score (drone, camera) are not buried.

## 5. One capture in two libraries

| Evidence | Link |
|---|---|
| lineage: an export record says Photos asset X became Immich asset Y | automatic |
| same content digest, with the algorithm recorded on both sides (Immich `sha1-path` is a path hash, not a digest, and the API does not say which it is: L12) | automatic |
| original filename + byte size + instant within 2 s, unique on both sides | automatic; ambiguity goes to the owner |
| filename + size only | proposed |
| time only, perceptual hash, CLIP similarity | never; at most "related" |

Both source records stay, each with its own signals. Identity runs on metadata: nothing is
downloaded just to compare it.

## 6. Slow links: requests, not HTTP, are the cost

Measured beside the server for one year of ~27k assets (section 11), and estimated for media:

| What | Calls | Bytes |
|---|---|---|
| export file: assets, EXIF, faces, people, albums, stacks | 1 | 5 MB gzipped (~2 s to make) |
| metadata with EXIF over the API, paged by 1000 | 28 | 3.7 MB gzipped, no faces or stacks |
| faces over the API, per asset with faces | ~6,000 | small: the trap |
| thumbs for ~3k candidates (WebP, ~15 kB) | ~3k | ~45 MB |
| previews for ~500 under review (JPEG 1440, ~340 kB) | ~500 | ~170 MB |
| originals for ~100 picks | ~100 | MBs a photo, GBs a drone clip |

1. **Bulk metadata from one file.** An export made beside the server holds assets, EXIF,
   faces with boxes, people, albums, stacks, Live links and the checksum algorithm. It is one
   SQLite file per scope (a year or a range), compressed, copied once, and it works offline.
   It is the default, not a fallback. `immy snapshot` is the starting point for the code, not
   the format: it lacks most of these fields. Database coupling stays in the tool that already pins the schema.
2. **The API for asset-row deltas and general installs:** paged search with `filter`,
   `orderBy` and a cursor, `Accept-Encoding: gzip`. It cannot see EXIF, face or album changes,
   nor hard deletions, and the sync stream refuses API keys, so anything beyond asset rows is a
   fresh export. Never a per-asset loop: under `--network metered` a field that needs one
   (faces, stacks) is `unsupported`; on a fast link per-asset faces are allowed for
   `filter.hasPeople` assets only.
3. **One persistent connection** (keep-alive, or one tunnel), not a process per request;
   concurrency 4–8, measured.
4. **Thumbs in bulk** by `rsync`, from the `asset_file` paths the export carries (container
   paths mapped to the host), not from a computed layout. The API is the fallback.
   Previews are Display P3 with a profile: normalise to sRGB.
5. Previews only for review, originals only for picks.

## 7. Fetching, cache, sync, offline

Acquisition goes in this order: metadata, then thumbs for candidates, previews for review,
accepted shots in their requested version, Live motion and video, and effect inputs only for
outputs that were asked for. A selection is **one** acquisition requirement, shared by every
output.

Jobs are keyed by (asset, role, revision, transform): `queued → fetching → validating →
ready | retryable | blocked_offline | denied | missing`. Each is written to a partial file,
decoded or `ffprobe`d, hashed, and published atomically. Photos exports run one worker,
unattended.

```
recap/
  catalogue.sqlite  jobs.sqlite
  decisions/events.ndjson  decisions/snapshots/
  projects/<id>/
  objects/sha256/ab/<digest>     immutable bytes
  manifests/                      what each object is, and its inputs
  partial/  outputs/<project>/<render-revision>/
```

Source bytes, normalised media (sRGB, oriented, 8-bit), analysis, prepared effects,
timelines and encodes each have their own key. A crop change reruns no analysis, and a new
edit invalidates only geometry-bound results. Selections and logs are never cache garbage.

Sync: a cursor is used only once validated on that source and version, and otherwise the
scope is reconciled in full. A new generation is published only when complete. A vanished
source becomes a status, and nothing syncs back to either library. Readiness is reported per
output: review-, draft- or final-ready, or blocked with its missing inputs named. `--offline`
makes no requests, and a test holds it.

## 8. Renderer

The bundle holds: `timeline.json` (rational fps, integer frames, in/out points, Live landing
and hold, transitions, audio offsets, chapters), verified local objects, masks and plates,
fonts, the platform preset revision, and tool versions. The base renderer is ffmpeg plus GPU
transitions, and Remotion is an optional backend fed the same JSON. A year in parts is one
master timeline, sliced. Music: a local track, its hash and offset, beats detected locally,
and cuts placed from absolute timestamps. Effects declare their inputs and a fallback. Route
arcs are schematic, never a recorded route.

## 9. Order

0. Migrate the prototype's picks, framings and verdicts, with their status. 1. The model and
catalogue on Photos. 2. Cache and jobs. 3. The Immich live checks (section 10; answered in
section 11). 4. The Immich export (per scope, with faces) and API adapters. 5. Identity. 6. An offline rehearsal. 7. Products and music.
8. Effects.

The Immich adapter has an allowlist of read endpoints (GET, plus the POST searches), and a
test fails on any other call.

## 10. Live checks on a running Immich

Run beside the server (that measures server-side cost), and again later from a client over
the slow link (that measures the link). **Read-only:** no request that changes server state.
That means no uploads, edits, albums, tags, jobs, sync acks, key creation or settings, and
only `SELECT`s in a read-only transaction on the database. Downloads go to a temporary
directory, deleted afterwards.

| # | Question |
|---|---|
| L0 | Server version; where the OpenAPI spec for that version is (served, or in the image) |
| L1 | Time: which of `dateTimeOriginal`, `fileCreatedAt`, `localDateTime` the API returns, and how; the `timeZone` fill rate |
| L2 | Paged metadata search: max page size, `withExif`, ms and bytes per page, compression; which fields come back (rating, isEdited, livePhotoVideoId, stackId, checksum, visibility) |
| L3 | Faces: is there a bulk path (asset detail with people and faces, the people list, the sync stream), or only per asset? Box units and origin, checked on a rotated portrait against its preview |
| L4 | Edits: is editing on; how many assets have `isEdited`; does the original download return the original or the edit; is there a parameter for the other |
| L5 | Live: from still to motion; does the motion file keep the still-image-time metadata track (`ffprobe`), over the API and on disk |
| L6 | Video: playback endpoint transcode or original, codec, size; Range requests (206) on original and playback |
| L7 | Thumbnail and preview: format, pixel size, bytes, ms; concurrency 1, 4, 8 with keep-alive |
| L8 | Incremental: does metadata search accept an updated-after filter; how trashed and deleted assets show up |
| L9 | Smart search and memories: available, and their errors when off |
| L10 | Sync stream: does it work with an API key, which types, can it be read without acking |
| L11 | Derivative layout on disk: does it match `thumbs/<user>/<aa>/<bb>/<id>_thumbnail.webp`; `asset_file` types; `isOffline` count |
| L12 | Checksum: algorithm and encoding |
| L13 | Bulk export cost: time and size of a full metadata dump with faces for a year, SQLite, before and after compression |
| L14 | Aggregate counts for one recent year: assets, videos, with GPS, with faces, Live pairs, edited, rated, stacked, offline |

## 11. Results

Record **only** versions, field names, yes/no, counts, sizes and timings. Do not record asset
ids, file names, paths, host names, addresses, user names, person names, coordinates, place
names, keys or images: this repository is public.

| # | Answer | How measured | Date |
|---|---|---|---|
| L0 | Immich **v3.3.1** (history: 2.7.5 → 3.0.2 → 3.3.1). The matching OpenAPI spec is served by the server at `GET /api/spec.json` (≈534 kB, `info.version` 3.3.1; paths listed without the `/api` prefix). One user, one external library. | `/api/server/version`, `/api/server/about`, `/api/server/version-history`, `/api/spec.json`; every endpoint and parameter below taken from that spec | 2026-12-09 |
| L1 | All three come back. `fileCreatedAt` (`…Z`) is the capture instant: equal to `exifInfo.dateTimeOriginal` for 27,252 of 27,252 assets in 2025. `dateTimeOriginal` is always rendered in UTC as `…+00:00`, with 0–3 fractional digits. `localDateTime` is the **wall clock written with a `Z` suffix** (not an instant): `localDateTime − fileCreatedAt` is a whole number of quarter hours for every asset, 0 for 14%. `exifInfo.timeZone` filled for **92.1%** (2025) / **95.6%** (2026 so far), as an IANA zone (~53%), `UTC±H[H][:MM]` (~39%) or null; `dateTimeOriginal` filled for 100% / 99.98%. | full 2025 pass of `POST /api/search/metadata` (`withExif`), value shapes counted; fill rates by `SELECT` on `asset_exif` | 2026-12-09 |
| L2 | `size` max **1000** (1001 → 400). Two pagination styles: legacy top-level fields + `page` (deprecated in v3.2.0) return `nextPage` and no cursor; the new `filter` object (e.g. `takenAt: {gte, lt}`) + `orderBy: {field, direction}` returns `nextCursor`. A year (27,252 assets) = 28 pages of 1000: page median **107 ms**, p95 138 ms, 1.37 MB raw / **134 kB gzip** per page (server honours `Accept-Encoding: gzip`, ~10×); whole year 37.3 MB raw / **3.7 MB gzip**, 3.0–3.2 s. Fields per item: `checksum`, `isEdited`, `livePhotoVideoId`, `visibility`, `duplicateId`, `isOffline`, `isTrashed`, `width`/`height`, `duration` (integer, ms), `originalPath`, `thumbhash`, `people` (empty unless `withPeople`), and `exifInfo.rating` (present, nullable). **No stack field** in search results, even with `withStacked: true` (only `GET /api/assets/{id}` has `stack`). No checksum algorithm anywhere in the API. Hidden assets (Live motion parts) are included by default. | `POST /api/search/metadata`, one keep-alive connection; full 2025 at size 250 (110 pages) and 1000 (28 pages), gzip on and off, n = page count | 2026-12-09 |
| L3 | **No bulk face path for an API key.** `withPeople` on search and `people` on `GET /api/assets/{id}` give persons without boxes; `GET /api/people` has no boxes; the sync stream has boxes (`AssetFacesV1/V3`) but refuses API keys (403). Boxes only per asset: `GET /api/faces?id=<asset>` (median 5 ms, p95 11 ms, ~540 B; 169 req/s at concurrency 1, 1,235 req/s at 8). `filter.hasPeople` narrows a year to the assets that have faces (5,897 of 27,252 in 2025). Units: **integer pixels of the oriented preview**, origin **top-left**, `boundingBoxX1/Y1/X2/Y2` with `imageWidth`/`imageHeight` = the preview size (e.g. 1440×1920 for a portrait whose EXIF is 4032×3024, orientation 6). Box drawn on the preview: lands on the face. | one orientation-6 portrait with one face: preview from `/api/assets/{id}/thumbnail?size=preview`, box from `/api/faces`, drawn and inspected, image deleted; timings over 200 (c=1) and 400 (c=8) assets | 2026-12-09 |
| L4 | The editor exists (`/api/assets/{id}/edits`, Beta since v2.5.0), but **0 assets** have `isEdited` and `asset_edit` is empty, so edit-vs-original could not be observed. From the spec and the server code: `GET /api/assets/{id}/original` and `/thumbnail` take `edited` (boolean); the **default is the original** (`edited ?? false`), `edited=true` returns the edited file if there is one, and a shared-link session always gets the edit. For an unedited asset all three variants return identical bytes. Thumbnails and previews also default to the unedited rendition. | `/api/server/features`, `/api/system-config` (GET), `/api/assets/{id}/edits`, three original downloads compared by SHA-256; server source read in the container, read-only | 2026-12-09 |
| L5 | Still → motion via `livePhotoVideoId`; the motion part is a separate `VIDEO` asset with `visibility: hidden`. The motion file **keeps the timed metadata**: four `mebx` data tracks, two with one sample, and the `com.apple.quicktime.still-image-time` key (plus `live-photo-still-image-transform`). API original, `/video/playback` and the on-disk original are **byte-identical** (no transcode for this one). 4,735 Live pairs in 2025, 9,981 in 2026 so far. | one HEVC `.MOV` pair: `ffprobe` of the API download and of the on-disk original (`cmp` identical), keys found in the file | 2026-12-09 |
| L6 | `/video/playback` returns the transcode when one exists, else the **original file**. 2025 timeline videos: 5,189 with a transcode, 1,414 without (playback = original). Transcode settings: `transcode: required`, h264, **720p**, crf 23, HDR tone-mapped (hable). Sample: 98.5 MB HEVC 2160p 10-bit original → 16.7 MB h264 720×1280 8.3 Mb/s playback, rotation applied. **Range: 206** on both original and playback, suffix ranges too. Server-side throughput ~480–620 MB/s. | one 16 s phone video: 1 MiB range and suffix range on both endpoints, full playback ×3, full original ×1, `ffprobe`; transcode counts by `SELECT` | 2026-12-09 |
| L7 | Thumbnail: **WebP**, short edge 250, ~15 kB. Preview: **JPEG**, short edge **1440** (long edge 1920 for 4:3; smaller originals stay smaller), ~340 kB, **ICC tagged; library colourspace is Display P3**. `size=fullsize` → 302 to the original (fullsize generation is off). Server side, keep-alive: thumbnail c=1 median 3 ms (333 req/s), c=4 4 ms (751 req/s), c=8 6 ms p95 8 ms (1,233 req/s); preview c=1 4 ms (235 req/s, 87 MB/s), c=4 8 ms (461 req/s), c=8 6 ms p95 9 ms (1,191 req/s, 434 MB/s). Server is not the bottleneck at 8. | `/api/assets/{id}/thumbnail?size=…`, `http.client` keep-alive, one connection per worker, 80 distinct assets per run (n=80 each), sizes by decoding 120 samples | 2026-12-09 |
| L8 | Yes: `filter.updatedAt` (and deprecated `updatedAfter`) both work and agree with the DB (6,680 assets in 7 days, 0.3 s). But **`asset.updatedAt` does not move when EXIF, faces or album membership change**: 104,473 assets have EXIF updated >1 day after the asset row, 44,273 have newer faces, 84,580 album links are newer. Trashed assets: `filter.trashedAt` / `isTrashed`; 0 in trash now (trash 30 days). **Hard deletions are invisible to an API key**: they exist only in the audit tables that feed the sync stream (630 asset deletions in the last month). | `POST /api/search/metadata` with both filter styles vs `SELECT`s on `asset`, `asset_exif`, `asset_face`, `album_asset`, `asset_audit` | 2026-12-09 |
| L9 | Smart search on (`features.smartSearch`), CLIP embeddings for all assets: `POST /api/search/smart`, `size` ≤ 1000, page-based (`nextPage`, no cursor), accepts the new `filter`. Latency median **229 ms**, first query ~1 s (n=5, size 100). Missing `query`/`queryAssetId` → 400 with a message. Memories: `GET /api/memories` works, only `on_this_day` (427), unpaged by default: **4.7 MB** in one response. The error when smart search is off was not checked (that needs a settings change). | five queries; `/api/memories`, `/api/memories/statistics` | 2026-12-09 |
| L10 | **No.** `POST /api/sync/stream` answers **403 "Sync endpoints cannot be used with API keys"** for every type. The spec lists 31 request types, including `AssetsV2`, `AssetExifsV1`, `AssetFacesV3` (boxes, `isVisible`, `deletedAt`), `PeopleV1`, `StacksV1`, `AssetEditsV1`, `AlbumToAssetsV1`, `MemoriesV2`; reading needs a login session, which this check did not create. | one request per type with the API key | 2026-12-09 |
| L11 | Yes for **99.86%**: `thumbs/<user>/<aa>/<bb>/<id>_thumbnail.webp` and `_preview.jpeg` (150,479 of 150,697 each); 218 elsewhere. Encoded video `encoded-video/<user>/<aa>/<bb>/<id>.mp4` for 20,641 of 21,305; 342 under an `__offline_placeholder__` folder, 322 other. `asset_file.type` values: `thumbnail`, `preview`, `encoded_video`, `sidecar` (no `fullsize`, no edited files). Paths are stored as the **container** path, so a host mapping is needed. `isOffline`: 0. Derivatives total ~89 GB. | `SELECT` over all of `asset_file` against the computed layout; 20 sampled paths checked on disk | 2026-12-09 |
| L12 | Two algorithms in `asset.checksumAlgorithm`: **`sha1`** (369 uploads: SHA-1 of the content) and **`sha1-path`** (238,177 external-library assets: SHA-1 of `"path:" + originalPath`, **not a content digest**). Both stored as 20 raw bytes; the API returns them as base64 (28 chars) **with no algorithm field**, so an API client cannot tell which it has. | one asset of each: original downloaded and hashed, path hash recomputed, compared with the DB and the API | 2026-12-09 |
| L13 | One year (2025) into SQLite by `SELECT`s, read-only: assets + EXIF + time zone + checksum + algorithm + Live links + stack ids (27,253), faces with boxes (10,937), people (553), album links (22,220), albums (61), stacks (134): **1.9–2.2 s** (median 2.0, n=4), **17.7 MB, 5.0 MB gzip -6** (0.2 s). 2026 so far: 3.0 s, 20.9 MB / 7.0 MB. `immy snapshot` (whole library, 238,546 assets, no year scope): median **5.4 s** (n=3), 90.2 MB / 39.7 MB gzip; it has filename, size, checksum (no algorithm), taken_at, type, lat/lon, city, country and immy-cluster albums only. It lacks: local time and zone, visibility, Live links, stacks, faces, people, other albums, ratings, favourites, edits, dimensions/orientation, derivative paths. | scripted dump (server-side cursors, 5,000-row batches) into a temp file, deleted after; `immy snapshot` with `PGOPTIONS=-c default_transaction_read_only=on` into the temp dir | 2026-12-09 |
| L14 | 2025 / 2026 to date (by `localDateTime`, not deleted): assets **27,253 / 33,919**; images 12,795 / 16,481; videos excluding Live motion 9,737 / 7,460; Live pairs 4,735 / 9,981; with GPS 22,740 / 30,687; with faces 5,897 / 6,907 (with a named-or-clustered person 4,787 / 5,393); edited 0 / 0; rated 0 / 41; favourite 42 / 111; stacked 377 / 305; offline 0 / 0; in trash 0 / 0; in an album 17,583 / 15,671; hidden 7,855 / 12,977 (of which not a Live motion part referenced by a still: 3,134 in 2025). | one aggregate `SELECT` per year | 2026-12-09 |

Changes this design needs because of the answers (folded into sections 1, 4, 5 and 6 on
2026-12-09):

- **Faces come from the export only** on an API-key install. The API has boxes only per asset
  (`/api/faces`), and the sync stream that has them in bulk refuses API keys. Under
  `--network metered`, faces without an export are `unsupported`; on a fast link, per-asset
  calls are allowed only for `filter.hasPeople` assets (~22% of a year).
- **The sync stream is not a delta source** for an API key (403). Drop it from section 6.2 and
  from the L10-dependent rows in section 4, unless the adapter one day holds a login session,
  which is a different credential (a password), so not by default.
- **`updatedAt` is not a complete delta cursor.** EXIF, faces and album changes do not touch it,
  and hard deletions never appear. Deltas over the API can refresh asset rows only; anything
  else is a full reconcile of the scope, or a fresh export. Capability `incremental` =
  `partial` (assets only).
- **The export is cheap enough to be the default.** A year with faces is ~2 s beside the server
  and 5 MB gzipped (vs 3.7 MB gzipped for the API's assets+EXIF alone, with no faces, stacks
  or albums). Make it per scope (year/range), not whole-library: `immy snapshot` is 90 MB raw /
  40 MB gzipped for everything and lacks most fields, so it is a starting point for the code,
  not the format. New export tables: assets (with `localDateTime`, `timeZone`, `visibility`,
  `checksumAlgorithm`, `livePhotoVideoId`, `stackId`, rating, orientation, dimensions), faces,
  people, albums + links, stacks, and `asset_file` paths.
- **Paginate with `filter` + `orderBy` + `cursor`**, page size 1000, `Accept-Encoding: gzip`.
  The legacy top-level filters and `page` are deprecated and give no cursor.
- **Time:** take the instant from `fileCreatedAt`/`dateTimeOriginal` and the wall clock from
  `localDateTime`, parsed as a naive local time despite its `Z`. Offset = their difference;
  `timeZone` is an optional name and is missing for ~5–8%.
- **Checksums are not content digests** for external libraries (`sha1-path`) and the API does
  not say which algorithm it is. Identity (section 5) must take the algorithm from the export;
  over the API alone, a checksum links nothing automatically.
- **Edits:** request originals with `edited=false` and edits with `edited=true` explicitly,
  never the default. Previews and thumbnails default to the unedited rendition, so a pick shown
  from a preview may not match the edited still. Version-dependent and not yet observed on an
  edited asset: re-check when one exists.
- **Colour:** previews are Display P3 with an ICC profile; normalise to sRGB like Photos stills.
- **Face boxes** are pixels in the preview's oriented frame (top-left origin), with the preview
  size given; normalise by `imageWidth`/`imageHeight` and bind to the `preview` rendition
  geometry.
- **Live:** the motion part keeps `still-image-time`, and the API original is byte-identical to
  the file on disk, so the Live landing works from Immich too. The motion part is
  `visibility: hidden`, but hidden is not "motion": some hidden videos are linked from no still.
  Use `livePhotoVideoId`, never visibility.
- **Video:** use `/video/playback` (720p h264) for review and the original only for picks. When
  there is no transcode (~21% of timeline videos), playback is the full original, so the
  byte budget must check `asset_file` (`encoded_video`) or a range request first. Ranges work
  on both.
- **Stacks** come only from `GET /api/assets/{id}` or the export: search results carry no stack.
- **Thumbs by rsync** works for 99.86% from the layout, but the export should carry
  `asset_file.path` and map the container root, rather than compute paths.
- **Memories** are unpaged by default (4.7 MB): pass `size`/`page`, or skip them.

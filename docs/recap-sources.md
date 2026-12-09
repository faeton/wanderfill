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
   file made beside the server (section 6), and the HTTP API for deltas, media and installs
   without that tool. The engine never writes to either library, never opens Immich's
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
| Capture instant | C `ZDATECREATED` | C `dateTimeOriginal` (nullable); `fileCreatedAt` is file time. L1 | keep the instant |
| Wall clock / zone | C `ZTIMEZONEOFFSET`, null = unknown | C `localDateTime`, `timeZone`. L1 | E `zone_fits`; camera offset |
| GPS | C; -180 sentinel | C nullable | never snap or interpolate |
| Country / city | C reverse-geocode plist; holes | C strings from Immich geodata; renamed between versions | E from the point |
| Favourite / rating | C favourite; rating ? | C `isFavorite`, nullable `rating` | null ≠ 0 |
| Owner edited | C editor bundle id | C `isEdited`; U editing. L4 | signal only |
| Edited rendition | U PhotoKit `.current`; AppleScript export | U edited download, V. L4 | never substituted |
| Shared / viewed | C private counts | ? | left out of the rank |
| Aesthetic / curation | C private scores, lag after sync | ? | E optional, coverage shown |
| Highlights, bursts | C highlights, avalanche | C stacks; U memories. L9 | E scenes |
| People, "me" | C `ZPERSON`, me-confidence | C `person`, `asset_face`; no "me". L3 | `is_me` from Photos or the owner |
| Face boxes | C normalised centre/size | C pixel corners + image size. L3 | normalised to rendition geometry |
| Landmarks / quality | C quality; E Vision | ? | E |
| Albums / tags | C trips; albums ? | C albums, tags | editorial input |
| Captions | ? | C `description` | E optional |
| Semantic search | ? | U smart search, V. L9 | cached result sets |
| Live motion | C playback style; key time in the .mov | C `livePhotoVideoId`. L5 | stills variant, not a silent swap |
| Video proxy | U PhotoKit | U playback endpoint, V. L6 | probe the bytes |
| Local availability | C original on disk | C `isOffline` (server view) | per rendition, timed |
| Incremental / deletions | U persistent change token | C `updatedAt`, `deletedAt`; U/V filters, sync stream. L8, L10 | full reconcile of the scope; a failed page is never a deletion |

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
| same digest, with the algorithm recorded on both sides | automatic |
| original filename + byte size + instant within 2 s, unique on both sides | automatic; ambiguity goes to the owner |
| filename + size only | proposed |
| time only, perceptual hash, CLIP similarity | never; at most "related" |

Both source records stay, each with its own signals. Identity runs on metadata: nothing is
downloaded just to compare it.

## 6. Slow links: requests, not HTTP, are the cost

Estimates for ~30k assets in a year (to be replaced by section 11):

| What | Calls | Bytes |
|---|---|---|
| metadata with EXIF, paged | ~30 | ~60–120 MB |
| faces fetched per asset | ~30,000 | small: the trap |
| thumbs for ~3k candidates | ~3k | ~45 MB |
| previews for ~500 under review | ~500 | ~150 MB |
| originals for ~100 picks | ~100 | MBs a photo, GBs a drone clip |

1. **Bulk metadata from one file.** An export made beside the server holds assets, EXIF,
   faces with boxes, people, albums, stacks, Live links and the checksum algorithm. It is one
   SQLite file, compressed, copied once, and it works offline. `immy snapshot` is the
   starting point. Database coupling stays in the tool that already pins the schema.
2. **The API for deltas and general installs:** paged search, or the sync stream if it carries
   what is needed. Never a per-asset loop: under `--network metered` a field that needs one is
   `unsupported`.
3. **One persistent connection** (keep-alive, or one tunnel), not a process per request;
   concurrency 4–8, measured.
4. **Thumbs in bulk** by `rsync` of a known derivative layout, version-checked by the probe.
   The API is the fallback.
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
catalogue on Photos. 2. Cache and jobs. 3. The Immich live checks (section 10). 4. The Immich
export and API adapters. 5. Identity. 6. An offline rehearsal. 7. Products and music.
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
| L0 | | | |
| L1 | | | |
| L2 | | | |
| L3 | | | |
| L4 | | | |
| L5 | | | |
| L6 | | | |
| L7 | | | |
| L8 | | | |
| L9 | | | |
| L10 | | | |
| L11 | | | |
| L12 | | | |
| L13 | | | |
| L14 | | | |

Changes this design needs because of the answers:

- (none yet)

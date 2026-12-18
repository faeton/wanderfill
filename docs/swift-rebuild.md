# Rebuilding wanderfill in Swift

Written 2026-12-07. Status: phase 0 started (see the progress note in section 13). Reviewed
the same day by Codex and Grok
(advisory, no writes); section 19 records what each review changed.

This is the plan for rebuilding the Python package as a Swift core with a Swift
command-line tool, a macOS app and an iPhone app. It also sets the rules every later change
has to follow, for the Apple targets and for an Android port that may come later.

The Python package stays until the exit criteria of phase 6 are met. Until then it is the
reference: where the two disagree, Python is right and Swift is the bug. The exception is a
disagreement that turns out to be a Python bug: that gets fixed in Python first, with a
test, and then ported.

Sections:

1. Why, and what does not change
2. Targets and platforms
3. The rules (for this rebuild and for every change after it)
4. Architecture: products, modules, dependencies
5. Types: a wire model and an executable model
6. The file contract
7. Conformance: Python as the oracle
8. The write path
9. Photo sources and provenance
10. Map tiles, regions and the resolver
11. The apps
12. Token handling
13. Phases, each with its exit criteria
14. Port map, by responsibility
15. Testing and CI
16. Distribution and legal
17. Android, later
18. Open decisions
19. Review record

---

## 1. Why, and what does not change

**Why Swift.** The users are on Apple devices: the Photos library is on a Mac or an
iPhone, and the app the owner wants is a phone app with a map. One language for the CLI,
the Mac app and the iPhone app gives one core, one test suite and one implementation of
every trap. Swift also does three things Python can't here:

- it turns several of AGENTS.md's conventions into compile errors (section 5);
- it removes the Python install, which the README spends a whole section on;
- it reaches Apple frameworks Python can't: PhotoKit, Keychain, ImageIO, Vision, MapLibre
  Native, background tasks.

**What does not change.** Everything in AGENTS.md sections 0–9 holds for every Swift
target, apps included. In particular:

- compute, then plan, then apply, with the owner's yes to a plan they have read;
- the owner answers, verbatim, every option equal, nothing preselected (rule 7);
- one approval per kind of write, and per series (rule 5);
- every source that covers the year is read (rule 6);
- deletions only through `delete` and `sync-header`, one id named by the owner, never a
  plan op, never in an app;
- writes are sent once and never retried; an unknown outcome keeps the account blocked
  until the owner closes it;
- `share=0` on every geocoding call;
- the token never leaves the device's secret store or the owner's `.env`;
- a snapshot is not a backup: trips' own records, series, KYE and TCC are not in it, and
  nothing restores from it.

The CLI keeps the Python CLI's commands, flags, exit codes (0, 1, 2, 3, 130), and its
separate stdout and stderr contracts, so AGENTS.md keeps working for an agent driving it.
Where the Swift CLI has to differ, AGENTS.md changes in the same commit.

---

## 2. Targets and platforms

| Target | What | Minimum | Writes? |
|---|---|---|---|
| Wanderfill for iPhone | map, review cards, plan and apply, evidence, history, share | iOS 17 | yes. **For most owners this is the only device** |
| `wanderfill` CLI | every command the Python CLI has | macOS 14 | yes |
| Wanderfill for Mac | the iPhone app's features, with the Photos database as its source | macOS 14 | yes, sharing one work directory, lock and journal with the CLI |
| `WanderCore` on Linux | builds and passes conformance, no UI | Swift 6, Ubuntu LTS | CI only |
| Android | not in this plan; section 17 | — | — |

Any of them can write. Several devices on one account need no coordination of their own:
the live checks before every write make that safe (section 8.6).

Everything uses the Swift 6 language mode with strict concurrency. The minimums are iOS 17
and macOS 14, for Swift Observation, `ImageRenderer` and current MapLibre Native.

The Mac app is distributed outside the Mac App Store, not sandboxed. It needs Full Disk
Access to read the Photos database, as the CLI does today. Full Disk Access granted to
Terminal does not carry over to the app.

---

## 3. The rules

These are for the rebuild and for every change after it. A change that breaks one is not
merged, whatever else it fixes. Each rule says how it is checked.

**R1. The Python package is the oracle until it is retired.** A Swift module is done when
it reproduces Python's recorded behaviour (section 7), not when it looks right. A Python
bug found during the port goes through four steps in order:
1. fixed in Python;
2. given a Python test;
3. fixtures recorded again;
4. Swift follows.

*Checked by:* the conformance suite in CI.

**R2. Left of the plan file nothing writes, and the executor computes nothing.** The layer
order of AGENTS.md §10 becomes the product graph (section 4). The planner cannot reach a
write. The executor cannot reach the review or grading code. Nothing outside the executor
and the CLI's undo coordinator can reach authenticated POST transport at all. *Checked by:*
the product graph, plus a test that asserts each target's transitive dependencies.

**R3. The core uses no Apple framework.** Allowed: Foundation as swift-corelibs-foundation
provides it on Linux, zlib, and the packages listed in section 4.3. Everything Apple-only
lives in `apple/`: PhotoKit, Keychain, SwiftUI, MapLibre, ImageIO, Vision, CryptoKit and
GRDB. *Checked by:* the Linux CI job.

**R4. Bytes are exact where something hashes them or depends on them, and nowhere else.**
These must match Python byte for byte:
- hash preimages (`Op.key`, `Op.legacy_key`, `fingerprint`, list digests);
- journal lines and journal file names;
- plan files;
- review lists.

Answers files need compatible readers, and the digest of an answers file is always taken
over its raw bytes as found. Reports read by people (evidence, history, verify, snapshots)
must match by meaning, not by bytes. *Checked by:* golden-file tests (section 7) and the
inventory in section 6.1, which says which rule each file follows.

**R5. Writes are a capability, sent once.**
- No function that can send a write takes a retry policy.
- No write goes through a concurrent path.
- No public API takes a raw action name.

*Checked by:* the types (section 5.4), and negative tests that try to reach a write from the
read product.

**R6. Every incident gets three things:**
- the behaviour in the client;
- a test named after the incident;
- a row in the README's trap table.

During the port the Python test's name is kept, so the suites can be compared. *Checked
by:* review, and the parity report (section 15).

**R7. The ethos tests are ported first and never loosened.** They assert that:
- the undo methods are exactly these five, and `sync-header` is its own coordinator, not a
  sixth;
- deletions are not plan ops;
- only the reporting commands get a cache;
- the journal is append-only;
- `share=0` is on every geocoding request.

*Checked by:* those tests.

**R8. Unknown is not no.** Each of these stays its own state:
- a tile that did not arrive is `tileError`, not ocean;
- a photo whose owner can't be told is `unknown`, not `ownCamera`;
- a source that can't see a year, or a photo hidden by limited library access, is not
  evidence of absence;
- an unproven read-back is not a pass.

Every result type has the "could not tell" case, and no API turns it into a default.
*Checked by:* the types, with no `Bool` where three states exist, and the unread-case
fixtures.

**R9. The UI asks; it never answers.** No preselected option, no "recommended", no answer
set by a swipe or by moving on, no answer inferred from the map or the days nearby, no text
written for the owner. Every answer is stored with the owner's verbatim words beside it.
*Checked by:* the UI tests in section 15.

**R10. Platform adapters report what they can't see.** Each `PhotoSource`, `TrackSource`
and `TokenStore` declares:
- its coverage, including holes;
- the origins it can tell apart;
- whether it knows the local clock.

Every review prints these. *Checked by:* a protocol requirement and review output tests.

**R11. The server is the shared state between devices.** Every device writes, the phone
included, and for most owners the phone is the only device. Each device keeps its own lock
and journal; on a Mac, the CLI and the app share one. Duplicates between devices are
stopped by the live checks before every write (drift, second copies, already ticked), not
by device coordination (section 8.6). *Checked by:* a two-device test that applies the same
plan on two devices one after the other, where the second one sends nothing.

**R12. A plan rests only on photos whose provenance is established.** Two kinds qualify:
- `ownCamera` from the Mac's Photos database;
- `ownModel` on the phone: a photo whose EXIF names a camera model the owner has declared
  as theirs (section 9.3).

`unknown`-origin photos, photos received from someone else, and photos with an estimated
clock appear on the map and in labelled history, and support no plan. Limited library
access is printed as holes in coverage and doesn't block a plan, but the review says so on
every card. *Checked by:* the plan builder refusing a run that rests on photos that don't
qualify, with a test.

**R13. Dependencies are few and pinned.** Every third-party package is named in section 4.3
with its reason, and adding one changes this document. Exact versions are pinned and
`Package.resolved` is committed.

---

## 4. Architecture

### 4.1 Repository layout

The Swift code lives in this repository beside the Python package until Python is retired.
That keeps one history and one AGENTS.md, and lets one commit change a format in both
languages.

```
wanderfill/
  src/wanderfill/          Python: the oracle until phase 6
  tests/                   Python tests; they also record the conformance fixtures
  swift/
    Package.swift          the core and the CLI; builds on macOS and Linux
    Sources/
      WanderModel/         wire and executable types, canonical JSON, hashing, file
                           readers and writers, validate, manifest
      WanderGeo/           MVT decode, gzip, polygons, the resolver, KYE arithmetic
      WanderReview/        sources protocols and track files, grade, evidence grading,
                           runs and holds, series candidates, ask/answer, history, sweep
      WanderRead/          authenticated transport (reads), the read client, the
                           reporting cache
      WanderPlan/          trips plan, series plan: reads the profile, writes a plan
      WanderWrite/         write transport, write dispatch, WriteCoordinator (lock,
                           journal, settlement), apply, check, verify
      WanderUndo/          delete and sync-header coordinators (CLI only)
      WanderCLI/           the `wanderfill` executable
    Tests/                 one target per module, plus Conformance/ and Faults/
    Fixtures/              recorded by the Python suite; committed (section 7)
  apple/
    WanderApple/           Keychain, ImageIO EXIF, Vision hints, share renderer, writer
                           settings. (The Photos SQLite source is `WanderPhotosLibrary`
                           in `swift/`, for the CLI; the PhotoKit source is in `App/`.)
    App/                   SwiftUI, shared between Mac and iPhone where it can be
    Map/                   MapLibre integration and styles
    Wanderfill.xcodeproj
  docs/swift-rebuild.md    this file
```

Modules are grouped by what changes together. The boundaries that matter are the ones that
carry authority: reads, writes, undo.

### 4.2 Products and the graph

```
WanderModel ◄── WanderGeo ◄── WanderReview
     ▲                             ▲
     ├──── WanderRead ◄─── WanderPlan       (Plan: Model, Read, Review; reads, never writes)
     │         ▲
     ├──── WanderWrite   (Model and Read; not Geo, Review or Plan)
     │         ▲
     └──── WanderUndo    (Write's coordinator; only the CLI links it)
```

WanderRead depends on WanderModel only, as Python's `api/` imports nothing from `geo/` or
`plan/`. (The first draft had Read depend on Geo and Review, which let Write reach them
through Read; `swift/Tools/check-graph.py` caught it on 2026-12-07.) Gzip sniffing lives in
WanderModel, since both the transport and the tile reader need it.

| Product | Linked by | Contains |
|---|---|---|
| `WanderReadKit` | iPhone app, Mac app, CLI | Model, Geo, Review, Read, Plan |
| `WanderWriteKit` | iPhone app (from phase 4), Mac app, CLI | Write |
| `WanderUndoKit` | CLI only | Undo |

There is no umbrella module that re-exports all of them. Authenticated POST transport is
`internal` to `WanderRead` for reads and to `WanderWrite` for writes. No module exposes a
"post this action" function. The cached read client is a different type from the uncached
one, and only `history`, `evidence` and `share` can construct it. Plan, apply, check, undo
and export take the uncached type.

### 4.3 Third-party dependencies

| Package | Where | Why |
|---|---|---|
| `swift-argument-parser` | CLI | the command line |
| `swift-protobuf` | WanderGeo | MVT protobuf; the `.proto` is vendored. Geometry command decoding is ours and has its own fixtures |
| `swift-crypto` | WanderModel | SHA-256 on Linux and Apple alike. CryptoKit is never imported in the core |
| system zlib | WanderGeo | gzip tiles |
| system SQLite | WanderPhotosLibrary | reading the copied Photos database, read-only, through the macOS SDK's `SQLite3` module (no GRDB: the CLI is in `swift/` and cannot link `apple/`) |
| MapLibre Native (SPM distribution) | apple/Map | the map |

That is all, plus what these pull in themselves: `swift-asn1`, from `swift-crypto`, pinned in
`Package.resolved` like the rest. Versions are pinned exactly (swift-crypto 5.1.2,
swift-protobuf 1.41.0, swift-argument-parser 1.8.2), each at least two weeks old when
chosen. Polygon operations are written in WanderGeo. Networking uses `URLSession`
configured as in section 8.1.

---

## 5. Types: a wire model and an executable model

Byte parity needs a faithful model of the JSON. Safety needs types that can't hold a wrong
value. Those are two layers:

- the **wire model** decodes and encodes exactly what Python writes, including fields that
  are null or defaulted, and invalid-but-readable ops (`show` prints those);
- **validation** turns it into the **executable model**, which `apply` and `check` take.

`Plan.load` gives the wire model. `validate` gives the executable model, or the list of
problems Python's `validate` gives.

### 5.1 Ids

```swift
struct RegionID: Hashable, Sendable { let raw: Int }    // NomadMania region
struct DareID, QuadrantID, TCCID, SeriesID, TripID, VisitID, AccountID  // likewise
struct SeriesItem: Hashable, Sendable { let series: SeriesID; let item: Int }
```

- Each id has a custom codec that writes a bare integer. Synthesised `Codable` would write
  `{"raw":1}`.
- No initialiser takes another id type, so region 570 and quadrant 570 can't reach the same
  function.
- `regionsTouched` is an exhaustive switch on the op kind.
- Ids at or above 2^53 are refused where `manifest.whole` refuses them.

### 5.2 Quality: stored and planned

```swift
struct StoredQuality { let raw: Int }  // 0...6 as the server returns it; 0 is "no visit"
enum PlannedQuality: Int, CaseIterable { // 1...6 only, what a plan may send
    case transit = 1, minimal, good, worked, lived, travelguru
    var marksRegion: Bool { self != .transit }
    var siteWords: String { ... }        // QUALITY in api/client.py
}
```

- Reading a visit keeps whatever stored quality the server returns, 0 included.
- A plan can only send 1–6: there is no case 0 to send by mistake.
- `update_visit` builds the new record from the stored one and keeps the higher quality.
- `sync-header` resends each row with its stored quality unchanged.

### 5.3 Dates, by context

| Context | Rule |
|---|---|
| trip header | two full days |
| trip member row | absent, two full dates, or two bare years |
| standalone visit (`add_visit`) | each end independently absent, a year, or a full date, as `validate` allows |
| `update_visit` | as above, plus `allow_vaguer` as the explicit escape for making dates less precise |

Each context has its own type. The wire model holds the original date parts, so a round
trip changes no byte.

Civil dates are `struct Day { year, month, day }`, never `Date`. Instants are `Date` plus
the recorded offset, which is kept separately: day labels use the local clock, while
ordering and speed use UTC.

### 5.4 Op

The wire `Op` is a flat struct matching `plan/model.py`'s dataclass field for field. It has
a custom codec in that field order, and keeps `bucket`, `proof`, `evidence`, `confidence`
and `method`. The executable op is an enum:

```swift
enum ExecutableOp {
    case addVisit(RegionID, PlannedQuality, VisitDates)
    case updateVisit(RegionID, VisitID, PlannedQuality, VisitDates, allowVaguer: Bool)
    case createTrip(TripHeader, [TripMember])
    case markDare(DareID), markKye(QuadrantID), markTCC(TCCID), tickSeries(SeriesItem)
}
```

There is no delete case, and a test fails if one is added. `Op.key` and `Op.legacyKey` are
computed from the wire op, as Python computes them (section 6.3).

### 5.5 Endpoints as capabilities

```swift
// WanderRead (internal transport)
enum ReadEndpoint { case statusQuick, settings, profile(AccountID), regionsList, ... }
// WanderWrite
enum WriteEndpoint { case addVisit, updateVisit, newTrip, updateMQP, setKye, updateTCC,
                     seriesToggle }
// WanderUndo
enum UndoEndpoint { case deleteVisit, setNotVisited, deleteTrip, unmarkDare, unmarkKye }
struct SyncHeaderCoordinator  // the only holder of `trips/update-trip`
```

- The read client may retry reads, as `Transport._post` does.
- The write client sends each request once and returns:

  ```swift
  enum WriteOutcome { case accepted(Reply), refused(Refusal), unknown(Reason) }
  ```

- `WRITE_HINTS` and its substring match go away. They are replaced by a test that
  `WriteEndpoint` and `UndoEndpoint` together cover every write path `api/client.py` has.
- `trips/update-trip` exists only inside `SyncHeaderCoordinator`. That type runs the
  preview, takes the reason and the lock, and applies the settlement rule (section 8.2). It
  is not an `UndoEndpoint` case, so the "exactly these five" test stays as it is.
- The geocoder `ReadEndpoint.regionAt(lat:lon:)` always sends `share=0`. Its decoder
  accepts both reply shapes Python accepts (`{"region": N}` and the nested `nm.id`), so a
  stricter decoder is not a silent behaviour change.

### 5.6 Three-state results

```swift
enum Placement { case region(RegionID, method: Method, distance: Double, stale: Bool)
                 case unresolved, tileError }
enum Origin { case ownCamera, glasses, airdrop, other, unknown, addedWhenTaken }
struct Coverage { let spans: [ClosedRange<Day>]; let holes: CoverageHoles }
enum ReadBack<T> { case proven(T), mismatch(T, expected: T), unproven(String) }
```

- `unresolved` is open water or a flight. It is not ocean proven, and it is never snapped
  to land.
- `tileError` has no region, is never cached, and blocks a plan near it.
- `CoverageHoles` says when a source can't vouch for every photo in its spans. Limited
  library access is the main case.
- `addedWhenTaken` is the phone's origin (section 9.3's rule: added within a minute of
  being taken, the camera's file name, not a shared album). Python has the first five only.

### 5.7 Concurrency on the write path

- Swift actors are re-entrant: an actor that `await`s the network can start a second call
  on itself. So the write path isn't an actor method. It is one `WriteCoordinator` that
  owns the lock's file descriptor and a non-re-entrant permit, and holds both from the
  snapshot to the end of read-back.
- The UI, a second scene and an App Intent all go through that one permit.
- The write client is not `Sendable`, and it is created inside the coordinator's critical
  section.
- Reads before and after may run four at a time, as `client._many` does. Results come back
  in input order.
- The rate limiter keeps writes at 0.1–0.2 s apart.

---

## 6. The file contract

### 6.1 Inventory

| File | Producer | Encoding | Exact bytes? | Version |
|---|---|---|---|---|
| plan | `trips plan`, `series plan` (`_write_new`: private, never overwrites) | `json.dumps(asdict(plan), indent=1, ensure_ascii=False)`, dataclass field order | yes | `schema: 1` (exists) |
| trips list, series list | `trips review`, `series review` | indent 1, UTF-8, `allow_nan=False`; digest = canonical `_content()`, excluding `created` and the digest | yes | `format` (exists) |
| answers (CLI) | `trips answer`, `series answer` | indent 1, no trailing newline | readers compatible; digest of raw bytes | `format` (exists) |
| answers (page) | the two HTML pages | `JSON.stringify(…, null, 1)` plus a newline | readers compatible; digest of raw bytes | `format` |
| answers (app) | the apps, through the same writer as the CLI | as the CLI | as the CLI | `format` |
| journal | `apply`, `delete`, `sync-header` | one line per entry, unsorted keys, `default=str`, newline, UTF-8 `backslashreplace` | yes | none (keys carry identity) |
| journal name | `apply` | `journal-<account>-<fingerprint(plan.basis)[:12]>.ndjson`; `deletes-<account>.ndjson` | yes | — |
| snapshot, verify report | `apply` | indent 1, `default=str`, ASCII escapes | meaning | — |
| export snapshot | `export` | its own form | meaning | — |
| `stats.json` | `share` | with a trailing newline | meaning | — |
| evidence, history output | `evidence`, `history` | their own forms | meaning | — |
| track/span provenance | `trips review` | SHA-256 of the file's raw bytes | yes (the hash) | — |
| `regions_json` in a POST | `create_trip`, `sync-header` | as `client.py` builds it | yes (request fixtures) | — |
| caches | resolver, tiles, `api/cache.py` | implementation's own | no | — |

Rules that follow from the table:
- Swift never reads a Python cache as its own.
- An answers file is never rewritten by the tool: re-formatting it would change its digest,
  and with it the plan's sources.
- New version fields are added only when a format actually changes. Until then the
  existing `schema` and `format` fields are enough.

### 6.2 Canonical JSON

`WanderModel` has one JSON encoder with an explicit `Dialect`, one constant per producer
in 6.1. It never uses `JSONEncoder`. Things that must match Python, each with fixtures:

- floats as Python's `repr`: shortest round-trip, `1e-05`, `1e+16`, `-0.0`, `0.0`;
- `sort_keys` order by Unicode code point, which is not Swift's `String.<`;
- `ensure_ascii=True` writes non-BMP characters as surrogate-pair escapes;
- lone surrogates are replaced as `manifest.text` replaces them. Swift `String` can't hold
  one, so this happens in the byte-level parser;
- `default=str`: a `date` gives `2026-12-07`, a `datetime` gives
  `2026-12-07 10:00:00+00:00`;
- `backslashreplace` in journal lines;
- composed and decomposed Unicode stay as written: no normalisation anywhere;
- keys that look numeric are still strings and sort as strings.

### 6.3 Hash preimages

Each of these is ported with exact preimage-and-digest fixtures:

- **`Op.key`** (`plan/model.py` `_hash`):
  - a positional array `[kind, region, visit_id, series, item, date_from, date_to,
    quality, allow_vaguer, regions]`, encoded with default separators, `sort_keys=True`
    and ASCII escapes;
  - SHA-256, first 16 hex characters;
  - for a trip, `regions` is the normalised member rows: absent, null and empty date parts
    treated as equal, `hidden` defaulting to 0, sorted by id and then by the row's JSON;
  - bucket and provenance fields are not in the key.
- **`Op.legacy_key`:** trips only. Sorted `(id, quality)` pairs, same encoding.
- **`fingerprint(state)`:** of `basis_of(snapshot, regions)`, the reduced snapshot, with
  `default=str`; first 32 hex characters. The journal name uses the first 12 hex
  characters of `fingerprint(plan.basis)`, and the basis may include `taken_at`.
- **List digest:** canonical compact JSON of `_content()`.

There is one fixture set per op kind (seven), plus both trip keys, the reduced basis and
the journal name.

---

## 7. Conformance: Python as the oracle

### 7.1 Recording

A pytest plugin (`tests/conformance.py`, run with `pytest --record-conformance DIR`)
records fixtures while the existing suite runs, without changing any assertion.

1. **Request fixtures.** For each test using `FakeTransport`:
   - the requests it sent, grouped into **batches**: a declared concurrent read batch
     (`_many`) is recorded as a multiset, and everything else in order, every write
     included;
   - the canned replies;
   - the outcome: return value, exception type and message, files written.
2. **Function fixtures.** Inputs and outputs of the pure entry points:
   - `grade`, the resolver stages, `plan/trips`, `plan/review`, evidence grading, `history`
     queries, `segment` and `sweep`;
   - the manifest digest, `Op.key`, `fingerprint` and `validate`.

   Inputs are kept as raw JSON text, so integer-versus-float, duplicate keys and invalid
   spellings survive.
3. **Adapter fixtures.** Below the pure functions:
   - Photos SQLite files for each schema variant the tests build;
   - MVT tile bytes, gzipped and not, with polygon holes, shared edges, wrapped longitude,
     stale ids and failed neighbours;
   - track files, malformed ones included.
4. **File fixtures.** Every plan, list, answers file, journal and verify report a test
   writes, byte for byte. Malformed and adversarial files are kept as raw bytes: duplicate
   keys, invalid UTF-8, a final line with no newline.

**Determinism.** The suite injects wall clock, monotonic clock, "today", time zone,
filesystem root and random sources, and the recorder uses a synthetic root path
(`/conformance-root/`). Generated values (temporary names, `created`, `taken_at`) are
recorded as properties, such as "a hex string of 12" or "after the plan's created", unless
they are part of a hash preimage. In that case the test freezes them.

**Clock cases.** Missing offsets, fractional-hour offsets, DST changes, the date line, and
inclusive local-day bounds.

**Safety of the fixtures.** The recorder refuses to write any fixture that contains a real
home path, or anything matching the token's shape. The suite never reads a token, and each
request fixture uses a synthetic token that is asserted absent from every recorded error,
journal and snapshot.

### 7.2 Running

`swift/Tests/Conformance` walks the fixture tree and runs the Swift counterpart of each
fixture:

- request fixtures: the same batches, the same requests per batch, the same outcome;
- function and adapter fixtures: equal output, exact floats, except distances measured
  against polygons, where the fixture records a tolerance;
- file fixtures: exact bytes where section 6.1 says so; otherwise equal meaning.

A fixture with no Swift counterpart yet is `pending`. The fixture inventory is a committed
file. CI fails if a Python test that should record produced none, so "zero pending" can't be
reached by not recording.

### 7.3 Tests that don't record

Four kinds of Python test don't produce fixtures, and each is handled directly:

- **The HTML pages.** The two node DOM harnesses (`review_page_dom.js` and the trips page
  harness) run against the HTML Swift writes. Answers the pages export are fed to both the
  Python and the Swift loaders.
- **CLI output.** Executable fixtures check argv, stdout, stderr, exit status, files written
  and `--json` output. Plain text must match exactly; rich formatting and progress lines
  must match by meaning.
- **Filesystem behaviour.** Exclusive creation, mode `0600`, symlink refusal, atomic
  answers replacement, rollback, keeping an existing page, and journal recovery are tested
  by asserting file metadata and directory contents.
- **Races, faults and the architecture.** These are ported as tests directly.

The parity report (section 15) lists Python test names with no Swift test covering the same
scenario. A Python test can be marked as covered by a named Swift test, or excluded with a
reason in this file.

### 7.4 Shadow runs

From phase 4, the Swift CLI accepts `--shadow PYTHON_PLAN` for `trips plan`, `series plan`
and `check`. It builds its own result from the same inputs and sends nothing.

- **With frozen inputs and time:** the bytes must be equal.
- **Live:** the results are compared by digest of the hash-relevant parts and by meaningful
  fields. Volatile fields (`created`, `taken_at`) are listed, and any live drift seen
  between the two runs is reported, not hidden.
- **Sources first:** if the sources and their coverage differ, the run stops and says so.

---

## 8. The write path

AGENTS.md §7 is ported as it is. This section lists what the port has to get right that
Python gets right because of its platform, or that the first draft of this plan got wrong.

### 8.1 Transport

**URLSession configuration.**
- An ephemeral configuration with `urlCache = nil`, `httpShouldSetCookies = false` and no
  credential storage.
- `waitsForConnectivity = false`, a finite timeout, and **no background sessions ever**:
  those can send a request later, or again, after the outcome was already classified.
- A task delegate refuses every redirect. Before cancelling, it records the status and
  the `Location` host, and only the host is ever printed. A redirected write is `unknown`;
  a redirected read is an error.
- Redirect, resend and connection-loss behaviour is tested on Darwin against a local test
  server that counts requests. Linux Foundation is not evidence for this.
- Phase 0 checks whether nomadmania.com redirects any API path today. If it does, every
  write would come back `unknown`, and that has to be known before the first write.
  **Measured 2026-12-07, by the owner (`apple/Spikes/Redirects/check_redirects.py`):** no
  redirect on the forms we use. `https://nomadmania.com/webapi/user/status-quick` with the
  token, 200; `https://nomadmania.com/ajax/V2/` (series 22) with the token, 200; a regions
  tile, 200. `http://nomadmania.com/webapi/…` answers 301 to `https://nomadmania.com`, and
  `https://www.nomadmania.com/webapi/…` answers 200 itself (sent without the token). So the
  base URLs stay exactly `https://nomadmania.com/webapi/` and `/ajax/`, as in Python: a
  plain `http://` base would turn every write into `unknown`, and `www.` is a second host
  that nothing here has measured as the same server.

**Gzip is undone by the magic bytes (`1f 8b`), never by the header**, for tiles and the API
alike, as `_inflate` does. The header lies both ways: the tile server sends gzip without
saying so, and a hotel proxy can decompress a body and leave `Content-Encoding: gzip` on
it. URLSession's automatic decoding trusts that header, so on such a proxy it would fail a
write the server applied and leave an unknown outcome. So the session asks for gzip itself
(`Accept-Encoding: gzip`, as Python does) in a way URLSession does not decode, or the
phase 0 spike shows how to turn its decoding off; until then, automatic decoding is not
trusted. (Found 2026-12-07 while porting `_inflate`; the first draft said "automatic
decoding stays on".)

**Measured 2026-12-08 on Linux (FoundationNetworking, libcurl), against a local server
(`Tests/WanderReadTests/WireTests.swift`; the same tests run on macOS in CI):**
- our own `Accept-Encoding: gzip` is what is sent, and no other;
- gzip under an honest header arrives decoded, and gzip with no header arrives as gzip and
  is inflated by its magic bytes;
- **a body that is not gzip under `Content-Encoding: gzip` never arrives.** `URLSession`
  decodes by the header before any byte reaches us, and fails the task ("Error while
  processing content unencoding"; Darwin has `cannotDecodeContentData` for it). There is no
  way to ask it not to. So the wire reports this as its own answer, `garbled`, and:
  - a **read** answered like that is asked again with `Accept-Encoding: identity`. The
    server compresses only when asked, so there is then no header for a proxy to leave
    behind;
  - a **write** (phase 4) must not find out this way: it is sent with
    `Accept-Encoding: identity` from the start. Its answers are a few bytes, so nothing is
    lost, and an applied write is never turned into an unknown outcome by a proxy;
- a redirect (301, 302, 303, 307, 308) is refused and the next address is never asked;
  this needs delegate-driven tasks, since on Linux a task with a completion handler
  follows redirects without asking its delegate;
- a request is sent once: the wire has no retry in it. Reads are retried one layer up;
- an answer cut short (fewer bytes than its `Content-Length`, then the connection closed)
  is a failure, never a short body.

**On macOS the same** (CI, macos-26, 2026-12-08): every test above passes there, the read
behind such a proxy included, which is asked twice and answered the second time. So
Darwin's `URLSession` does not hand over a body that is not gzip under a gzip header
either. Not measured on Darwin: a connection lost in the middle of a request's own bytes,
which is phase 4's fault test for writes (section 8.5).

**Outcome classification is layered, as in Python.** Each layer is its own table test:

| Layer | Python | Decides |
|---|---|---|
| HTTP | `Transport._post` | redirect, 5xx, 408, timeout, reset are unknown; 401, 403 and other 4xx are refusals |
| reply body | `_write_reply`, `webapi` | the body must be a JSON object; a modern `ERROR` body is a refusal |
| endpoint | `NomadMania._write` | `result: OK`, plus a positive whole `trip_id` or `visit_id` where the endpoint answers with one; anything else is unknown |
| legacy toggle | series toggle | the stripped text `OK` is accepted; any other text is unknown at apply |
| undo settlement | `cli/undo.py`, `plan/apply.py` | see 8.2 |

**The token** goes in the `NMTOKEN` header for `/webapi` and in the `token` form field for
`/ajax`, and nowhere else.

**Errors carry no request fields and no raw reply text** that could reflect them. This
covers the error types' descriptions, underlying errors, journal results and snapshots.
Tests send a synthetic token that the fake server echoes back in headers and bodies, and
assert that it appears nowhere in output, files or errors.

### 8.2 Journal

**File handling.** The journal is append-only NDJSON. An `open` line is written before the
request, and a `done` line after a known outcome. The sequence is Python's:

- the resolved directory and its parent are synced before the first line;
- newly created ancestors of the work directory are synced;
- an empty journal left behind by a failed run is retried against;
- a hand-edited final line with no newline is handled when appending;
- each line is written with POSIX `write` plus `fsync`. It is never written through
  `Data.write`, and never by atomic replacement.

**Settlement.**
- A write is settled only by a refusal (ours before sending, or the server's).
- An unknown outcome stays `open`.
- For `sync-header`, a refusal closes the entry only if the trip, its visits and the
  listings of its years all read as they did before. A save that got no answer stays open
  even when they do read the same.

**On iOS** the journal directory gets explicit settings:
- file protection `completeUntilFirstUserAuthentication`, set on the directory, so new
  files inherit it;
- `isExcludedFromBackup`, set again after every create.

**The tool never rewrites a journal line.** The Mac app shows an open entry, the
`uncertain` hint, and how to close it. Closing it means the owner appends the `done` line
and states whether the write landed. The app never infers which.

### 8.3 Lock

- The lock is `flock(LOCK_EX | LOCK_NB)`, the same system call as Python's, never
  `fcntl` record locks. It is taken on `.lock-<account>` in each directory Python locks:
  the existing directories among the selected work directory, the extra ones given, and
  `~/.local/share/wanderfill`. Duplicates are dropped and the order is fixed.
- The file descriptor stays open in `WriteCoordinator` for the whole run, across every
  `await`. Two `open` calls are two locks; a `dup` is one.
- A busy lock means a refusal, not a wait.
- Lock files are left in place.
- Only local APFS paths are allowed. On iCloud Drive or a network volume, `flock` doesn't
  exclude another machine, so such a work directory is refused.
- Interop with Python is tested in both directions:
  - Python holding the lock makes Swift refuse, and Swift holding it makes Python refuse;
  - an `open` line left by Python, in an apply journal or a delete journal, makes Swift
    refuse, and the reverse.

### 8.4 Apply and check, in Python's order

**`apply` (from `plan/apply.py`):**
1. Validate.
2. Check the account.
3. With no `--confirm`, return here (dry run).
4. Take the lock, and scan the journals for open or unreadable entries.
5. Read the strict snapshot and keep it on disk.
6. Compare the basis fingerprint (drift).
7. Check the cap against every op in the apply bucket.
8. Open the journal named after the plan.
9. Refuse trips that are done only under a legacy key.
10. Refuse a second copy of a visit or trip already on the profile or in the plan.
11. Read the tick lists, and refuse ops that are done but whose result is gone.
12. Read the lists and their membership; skip items already ticked; refuse items not in
    their series. The tick snapshot may be written again here.
13. Send the writes at human pace.
14. Verify. This also runs after an early end, with `partial: true`.

Exit codes: 0, 1, 2, 130.

**`check` (from `cli/plans.py`)** runs its own read sequence. It collects every blocker
instead of stopping at the first, and sends nothing.

Fixtures cover blockers that compete, behaviour without `--confirm`, the cap applied before
skips, and which files exist after each kind of failure.

### 8.5 Faults

A thrown error tests cleanup, but a killed process runs none. So the tests that matter use
a child process and a local test server:

- the CLI is killed with `SIGKILL`:
  - after the `open` line and before the request;
  - after the request bytes leave and before the reply;
  - after the reply and before the `done` line;
- after a restart, the tests check the server's request count (never more than one per
  op), the journal lines, and that the next run refuses while an entry is open;
- the reply is lost, the server redirects, or the server answers 200 with a body that is
  not JSON, with an `ERROR` body, or with `OK` and no id: each tested for every write kind
  that is enabled;
- two writers race through the coordinator: two scenes, or CLI against app.

**On the iPhone**, an interruption test runs on a real device: the app is backgrounded,
locked and killed in the middle of a run. Unit tests check two things
around the background-task expiry handler:
- it may forbid the next op but never cancels a request in flight, because a request
  cancelled after its bytes have left is `unknown`;
- a killed run's entry stays `open`, and is never resumed by a background task.

Fault tests ship in the same phase as the endpoints they cover.

### 8.6 Several devices

Every device writes: the phone, the Mac app, the CLI. No lease, no designated writer, no
coordination service.

**Why that is safe.** Before every write, `apply` reads the live profile again and refuses:
- a plan made against a profile that has changed since (drift);
- a visit or trip with the same region and full dates as one already there (second copy);
- an item already ticked (skipped, never toggled again).

So the same plan applied on the phone and then on the Mac sends nothing the second time.
Two devices would only collide if a person pressed apply on both within the same seconds.
The historical incidents (50 duplicates, a downgraded "lived here") were logic errors on one
device, and the live checks are what caught them.

**Per device:** its own lock (section 8.3) and its own journal. On a Mac, the CLI and the
app share one work directory through a local Application Group container, so they see each
other's journal.

**The one narrow gap.** A write on device A ends with an unknown outcome, so its journal
entry stays `open` on A only. Device B doesn't see that entry.
- If the write did land with full dates, B's live checks see it and refuse.
- If it didn't land, B sending it is correct.
- The gap: undated and year-only visits, which the live checks don't compare (as in Python
  today). That is the same gap one device has after its owner closes an entry by hand.

**What covers the gap is a warning, not a lock.**
- When iCloud is available, each device mirrors its `open` entries to a small record in
  the owner's private CloudKit database.
- Another device shows them before apply: "an earlier write from iPhone has an unknown
  outcome".
- The owner reads the server and decides.
- Without iCloud, nothing is mirrored, and the warning is absent.

Every device still writes either way.

---

## 9. Photo sources and provenance

### 9.1 The protocol

```swift
protocol PhotoSource: Sendable {
    func describe() async throws(PhotoSourceError) -> SourceDescription
    func points(in window: PhotoWindow, origins: Set<Origin>?) async throws(PhotoSourceError) -> [PhotoPoint]
    func assets(in window: PhotoWindow, origins: Set<Origin>?) async throws(PhotoSourceError) -> [PhotoAsset]
    func withoutLocation(in window: PhotoWindow, origins: Set<Origin>?) async throws(PhotoSourceError) -> [DatedPhoto]
}
struct SourceDescription {
    let name: String
    let coverage: Coverage                 // spans and holes
    let tellsOrigin: OriginResolution      // .full, .captureSourceOnly, .arrivalOnly, .none
    let localClock: ClockResolution        // .recorded, .estimated, .none
    let excludesReceived: Bool
    let excludesScreenshots: Bool
    let writeEligible: Bool                // R12
}
struct PhotoWindow { let since: Day?; let until: Day? }   // days on each photo's own clock
```

`PhotoPoint` and `PhotoAsset` are our own value types. A `PHAsset` is not `Sendable`, so
the PhotoKit adapter converts each asset on PhotoKit's side and returns our own structs.

As written in `swift/Sources/WanderReview/Sources/` (2026-12-09), with three changes from
the first sketch of this section:
- **The window is days on the photo's own clock, not a `DateInterval`.** A review's days
  are labelled in the clock where each photo was taken, so the cut is drawn in it too.
  Cutting the absolute time at this device's midnight trims or pads the edge days by the
  gap between the two zones, which is the bug `WINDOW` in `photos_app.py` was written to
  end. An adapter filters on `PhotoAsset.date`, after reading a day more at each end.
- **`describe()` is a call that can fail**, not a property: the days a library covers are
  known only by reading it, and "may not be read" (`accessDenied`) must never look like a
  library with nothing in it.
- **`withoutLocation`** is Python's `without_location()`: the dated photos with no
  coordinate, which prove no place and whose days still stand between two stays.

`origins: nil` reads every origin; an empty set is refused, as Python refuses it, and so
is an origin the source cannot tell (`OriginResolution.origins`), because both would read
as an empty library. `PhotoAsset` holds two moments, the clock where it was taken and UTC,
and the seconds between them, each to the microsecond as Python's `datetime` (`Moment`);
`PhotoClock.zoneFits` and `Origin.of(importer:captured:)` are Python's `zone_fits` and
`origin_of`, held to the recorded fixtures.

### 9.2 Sources

| Source | Where | Origin | Clock | Plans? |
|---|---|---|---|---|
| Photos SQLite (`PhotosLibrarySource`) | Mac CLI, Mac app | full: bundle id, `ZIMPORTEDBY`, `ZSAVEDASSETTYPE`, shared flags; per library, as `records_origin` | recorded | yes. Without Full Disk Access it stops, and does not fall back to PhotoKit |
| PhotoKit (`PhotoKitSource`) | iPhone; Mac app as a fallback | `ownModel` from EXIF and the owner's declared models, otherwise `unknown` (section 9.3) | `OffsetTimeOriginal` from the same EXIF read | yes, for `ownModel` photos with a recorded clock (R12) |
| Mac export (`MacExportSource`) | iPhone, optional | as the Mac read it | as the Mac read it | yes, if the export says so |
| track files | all | n/a | per row | never on their own |
| EXIF folder, Google Takeout | CLI, later | to be measured | from EXIF | later decision |

The SQLite reader copies `Photos.sqlite` with its `-wal` and `-shm`, as
`_copy_database` does, and opens the copy read-only (`query_only`). A library with neither
origin column is `.none` for origin: the review prints that and refuses to plan, as Python
does today.

### 9.3 PhotoKit, measured, never assumed

Phase 0 builds a test app with its own bundle id, separate from any later build that writes.
It reads a library prepared with one photo of each kind:
- the camera, back and front;
- AirDrop from another phone;
- saves from Messages, WhatsApp and Telegram;
- a Meta glasses import;
- a shared-library photo from another participant;
- a shared-album photo;
- a screenshot;
- an edited photo;
- an original that is only in iCloud.

For each photo it records what public PhotoKit exposes:
- `sourceType`, `mediaSubtypes`, and the `PHAssetResource` types and `originalFilename`;
- the EXIF of the original: make, model, `OffsetTimeOriginal`, software;
- whether reading that EXIF downloaded the original;
- whether it came back as a degraded image without EXIF (`PHImageResultIsDegradedKey`);
- the `PHCloudIdentifier` mapping.

**Measured (2026-12-07, macOS 27.2, the Mac half; the iPhone run is next).** The spike
(`apple/Spikes/PhotoKit`) read an album of 76 photos picked from the owner's library by
their true kind, which only the Mac's database knows (the importing app's bundle id, the
capture source, the sharing marks): about four each of the camera (back, front, edited,
pre-2024, iCloud only), AirDrop (three capture sources), Telegram with and without a
location, WhatsApp, Messages, other messengers, the Meta glasses, a drone app, screenshots,
downloads and an AI app's saves, plus 24 photos of shared albums.

What public PhotoKit gives **without downloading anything**:
- `sourceType` is `cloudShared` for every shared-album photo and `userLibrary` for the
  rest. It tells shared albums apart and nothing else.
- **`addedDate` (iOS 26+) minus `creationDate`.** Every camera photo was added within a
  minute of being taken. Most received photos were added minutes to months later.
- **`PHAssetResource.originalFilename`.** The camera writes `IMG_` and four digits.
  WhatsApp saves are a UUID, the glasses `photo-…_singular_display_fullPicture.heic`, the
  drone app its own name. But AirDrop, Messages and Telegram-as-file keep the sender's
  `IMG_` name.
- `mediaSubtypes` (Live Photo) and the resource types (a paired video).
- `location` is on the asset even where the original's EXIF has none: Photos keeps it
  apart from the file.

Those values equal the Mac database's columns (`ZADDEDDATE`, `ZORIGINALFILENAME`,
`ZKINDSUBTYPE`): 100 of 100 matched. So the rule could be scored over the **whole
library** against the database's truth (`apple/Spikes/PhotoKit/score_library.py`), every
photo with a location, not just the album:

| rule (shared albums excluded) | own camera kept | other located photos let in |
|---|---|---|
| added within 60 s | 100% | about 10%: the glasses (a quarter of them), the drone, a few AirDrops |
| added within 60 s, and an `IMG_9999` name | 100% | **0.6%**, nearly all AirDrops, several of them from the owner's own current phone |
| the same, and a Live Photo | 77% | 0.5% |
| added within 10 s, and an `IMG_9999` name | 99.96% | 0.4% |

From 2018 on the second rule still keeps 99.97% of the camera and lets in about 1% of
the rest.

What needs the original (EXIF), and so a download when only iCloud has it:
- `LensModel` "iPhone … back/front … camera", `{MakerApple}` and `OffsetTimeOriginal`
  were on every camera original read. They were absent from the glasses, the drone,
  WhatsApp, downloads and screenshots.
- They were also on AirDrop, Messages and Telegram-as-file originals from other people's
  iPhones. Only the model told those apart, and that is the declaration the owner turned
  down.
- The glasses write `Make` "Meta AI", no lens and no offset. WhatsApp strips EXIF and the
  location entirely.
- **Downloading is the cost.** With "Optimize Mac Storage", 41 of the 76 originals were not
  on the Mac. On a poor link, one original took minutes and the run stalled. The spike
  now never downloads unless asked (`-network YES`). Without downloads the whole album
  read in 3 seconds.

What it means (the owner, 2026-12-07: the model declaration "is not it, and inconvenient";
which photos fit better has to be found by experiment; and a person who put all the photos
in the library themselves is a working case, and their business, not ours):
- the declaration of camera models is dropped;
- the candidate for the phone is the cheap rule: a photo added within a minute of being
  taken, with the camera's filename, not from a shared album. It needs no download and no
  question;
- EXIF stays available as a second look at the few photos a plan rests on, where the
  original is already on the device.

**Measured on the iPhone (2026-12-08, iPhone Duo, iOS 27.2.1).**
The same 76 photos, synced to the phone by iCloud, joined to the Mac's run by
`PHCloudIdentifier` (76 of 76 matched):
- `addedDate` minus `creationDate`, the original filename, `mediaSubtypes`, `sourceType`
  and whether a location is present are the same on the phone as on the Mac, for every
  photo of every kind (76 of 76). The cheap rule gives the same answer on both devices;
- the original was on the phone for 6 of the 100 photos read (the 24 shared-album ones
  included); the other 94 would need a download, so EXIF is as costly on the phone as on
  the Mac, and the rule must not need it;
- no photo came back degraded;
- shared albums are `cloudShared` there too. The spike takes the first 8 of each, which
  were other photos on the phone, so they are not joined photo by photo.

A screenshot AirDropped from another phone straight to this one (2026-12-08): `userLibrary`,
the screenshot subtype, the sender's `Screenshot … .png` name, added 2 s after its creation
date (it was sent as soon as it was taken), the original on the phone. **The asset has a
location although the file has no GPS**: something on the way, AirDrop or Photos on the
receiving phone, gave it one, so `location` on an AirDropped asset need not be the place
it was taken. Whose position it is was not told apart: both phones were in one room.

A camera photo taken on another iPhone and AirDropped at once (2026-12-08): `userLibrary`,
an `IMG_9999.heic` name, **added 12 s after it was taken**, so the cheap rule lets it in,
as the Mac's 0.6% said it would. Its location is the file's own GPS (accuracy 9 m, fixed
3 s before the shot), the original is on the phone, no paired video (`mediaSubtypes` 528:
not a Live Photo, so the Live Photo variant of the rule would have kept it out, but only
because this one was not live). The EXIF names the sending phone's model, lens and clock
offset; nothing in public PhotoKit outside the original does.

**Decided (the owner, 2026-12-08): that is not an error.** AirDrop starts only within a few
metres, so a photo received within a minute of being taken was taken next to the owner,
by a guide or a friend, and proves the place as well as their own would. The rule keeps
it, and the "added within 60 s" bound is what makes that true: an old photo AirDropped
later fails it. This concerns the minute only; an AirDrop added later is still not the
owner's, as the CLI has it.

**Open: the Python CLI does not do this yet** (noted by the owner, 2026-12-08). Today
`trips review` and `series review` read `own-camera` (and `glasses` when asked) only, so
every AirDrop is dropped there, a fresh one included: the same photos would carry a stay
on the phone and not on the Mac. On the Mac the importer is known
(`com.apple.sharingd`), so the CLI can take exactly an AirDrop added within 60 s of its
creation date, and no Telegram or Messages save. A change to the Python package, with its
test and AGENTS.md section 6a; until it lands, phone and CLI answers differ there.

**The window stays 60 s (the owner, 2026-12-08).** Scored on the Mac library, located
photos of 2024 on: with an `IMG_9999` name, 60 s keeps all 26,266 camera photos and lets in
19 others (14 AirDrops); an hour lets in 330 (13 from Telegram); a day 1,477 (200 of the
279 located Telegram photos). The camera gains nothing from a wider window, and on the
phone public PhotoKit cannot tell an AirDrop from a Telegram or Messages save: both keep
the `IMG_` name. A later AirDrop, a guide's photos sent in the evening, would need its own
path (the Mac knows the importer; the phone could ask the owner), not a wider window.

Still to be confirmed on the iPhone:
- the shared library, which this library doesn't have.

The draft below is the one written before these measurements. Its declaration of models
is superseded by the paragraph above.


**The policy (`ownModel`).** The phone is the main device, so its photos have to be able to
carry a plan. The policy follows what the Mac CLI already does with `ZIMPORTEDBY`: it
prints the camera models year by year, and the owner says which ones were theirs.

- **The EXIF read.** It covers only the photos inside candidate runs, not the whole library.
  It reads, from the original:
  - `Make`, `Model` and `LensModel` (an iPhone writes, for example, "iPhone 15 Pro back
    triple camera …");
  - `OffsetTimeOriginal`;
  - `Software`.

  For an iCloud-only original this is a download, so the review shows how many have to be
  fetched, and it runs only on Wi-Fi unless the owner allows otherwise.
- **The owner's declaration.** The review lists the models it found, year by year, with
  counts. The owner marks which were theirs ("iPhone 12 in 2021–2023, iPhone 15 Pro from
  2023"). That is their answer, stored with their words like any other. The app suggests no
  model, not even the phone it is running on.
- **`ownModel`** means all of these:
  - the model is one the owner declared for that year;
  - the lens is a built-in camera (back or front);
  - `sourceType` is the user's library, not a shared album or shared library;
  - the photo is not a screenshot.
- **What it can't tell, and how that is handled.** An AirDropped photo from a partner with
  the same model passes as `ownModel`. Two things make that visible:
  - the existing cross-check: two `ownModel` photos far apart at a speed nobody travels are
    `conflict`, as the glasses check works today;
  - the card shows the model and the lens on each photo.

  Messenger saves (WhatsApp, Telegram) usually have their EXIF stripped, location included,
  so they place nothing at all. Phase 0 confirms that.
- **The clock** comes from `OffsetTimeOriginal`. A photo without it can't be `ownModel` for
  a plan. It shows on the map with an estimated clock, labelled as such.

**Other rules:**
- If the table shows `ownModel` is less reliable than this, the policy tightens. It doesn't
  loosen without a decision by the owner (section 18).
- A photo that doesn't qualify is `unknown`. It appears on the map and in labelled history,
  and supports no plan (R12).
- **Private PhotoKit properties are never used.**
- **The clock.** `OffsetTimeOriginal` is used when it can be read. Otherwise the offset is
  estimated from the coordinate with a bundled time-zone boundary file and marked
  `estimated`.
  - A photo with no GPS has no estimate. It never falls back to `TimeZone.current`, which
    would stamp old travel with today's zone.
  - No coordinate is ever sent to a reverse geocoder to find a zone.

### 9.4 Mac to iPhone

`wanderfill export-photos --since DATE --out FILE` writes the photo points the Mac read:
- time, offset, coordinate;
- origin, importer, model;
- the local identifier and the cloud identifier.

It never writes the images. The file is versioned.

The iPhone imports it as `MacExportSource`, and shows the images through PhotoKit by
matching cloud identifiers. A photo that doesn't match is a third state, shown as "not on
this phone". It is not dropped, and it doesn't count against the run.

This is optional. It is for owners who have a Mac and want the Mac's stronger provenance
(the importing app's bundle id) on the phone. The phone doesn't need it to make plans.

---

## 10. Map tiles, regions and the resolver

### 10.1 Tile reading

`WanderGeo.TileReader` ports `geo/tiles.py`. It covers fetching, gzip sniffing, protobuf
decoding, our own geometry command decoder, the disk cache, and `failed`: a tile that
timed out or answered 500 is `tileError`, is not cached, and is asked for again next run.

### 10.2 Resolution

The resolver ports `geo/resolve.py`, stages, methods, tolerance, staleness and distance
included. It keeps Python's per-command choice:

| Command | Python today | Swift |
|---|---|---|
| `trips review`, `series review` | tiles only (`RegionResolver.from_tiles`, `cli/trips.py`) | the same |
| `evidence`, `history`, reports | tiles only (`resolve_many`, `cli/reports.py`) | the same |
| the geocoder stage | exists in `resolve.py`, with `share=0` | ported, used where Python uses it, nowhere else |
| the apps | — | tiles only |

Two rules carry over exactly:
- a covering polygon that is known proves placement even if a neighbouring tile failed;
- without proven containment, a failed tile blocks the nearest-polygon match.

### 10.3 The map

MapLibre Native, with these layers:

- **Base map.** Decided on 2026-12-07: section 10.4. NomadMania's tiles are an overlay,
  never the base.
- **Regions.** The `regions` layer. Visited regions (from
  `maps/get-visited-regions-ids-simple`) get one fill and the rest are muted, applied as an
  expression on the id, so restyling downloads nothing.
- **Gzip.** Measured in phase 0 (2026-12-07, MapLibre Native iOS 7.0.0): the tile server now
  answers `Content-Encoding: gzip`, whatever `Accept-Encoding` asks, over HTTP/2 and 1.1, so
  MapLibre draws the tiles as they come. It does **not** inflate by the magic bytes: the
  same gzip bytes served with no header draw nothing, and log no error. The header was
  missing when AGENTS.md was written and may go missing again, so the fallback we control
  stays built and is a switch, not a rewrite:
  1. a local tile server on `127.0.0.1`, inside the app, that fetches, sniffs and inflates
     (`apple/Spikes/Map/MapSpike/LocalTileServer.swift`, using `Gzip.inflateIfGzip`), shown
     to draw the same 189 features as the direct source;
  2. pre-inflated tiles written to an offline store the style points at.

  A custom URL scheme is used only if a later spike shows that the MapLibre version in use
  routes its own session through our `URLProtocol`; this one did not test it, since the
  local server works.
- **Every screen size.** The map and every screen around it lay out properly on iPhone Pro,
  Pro Max, the Duo folded and unfolded, and iPad, in portrait and landscape (owner,
  2026-12-07). Size classes and the available width decide the layout, never a device
  model.
- **Series.** The `series2` layer, filtered by series, with ticked and unticked styled
  apart.
- **DARE.** The `dare` layer, from `maps/get-visited-dare-ids-simple`.
- **Photos.** A GeoJSON source built on the device, clustered, never uploaded.
- **Offline.** The regions layer at z0–z6, cached with its snapshot time shown.

**A tile request is a location disclosure.** At the zoom we ask for, the tile id is a
coarse position. The privacy statement says so (section 16).

### 10.4 The base map: decided

The owner's decision of 2026-12-07 (open decision 1, section 18). It rests on two
research passes over the providers' own pages and on screenshots rendered on dev the same
day: MapLibre with each candidate style and NomadMania's real `regions` tiles drawn over
it, plus Google's and Apple's own map pages for comparison.

**The renderer is MapLibre Native, on iOS and macOS.** The others were ruled out for
this app:
- Apple MapKit draws no vector tiles, only raster overlays. Our regions would have to be
  decoded into polygons by hand, hit-tested by hand, and drawn as 1,381 overlays. There is
  no offline mode and no control over the base style.
- Google Maps SDK styles only Google's own boundaries, or datasets uploaded to Google with
  a billing account. It cannot draw NomadMania's tiles. Google's tiles inside another
  renderer are raster only, and caching or offline use is forbidden.
- Mapbox requires its own SDK in place of MapLibre, with telemetry that cannot be turned
  off, and has no macOS build.

**The base map comes in two steps.**
1. **Internal TestFlight: OpenFreeMap**, style `positron` (light) and `dark` (dark mode),
   from `https://tiles.openfreemap.org/styles/<name>`.
   - No key and no account; OpenMapTiles schema from OpenStreetMap.
   - Attribution: "OpenFreeMap © OpenMapTiles Data from OpenStreetMap".
   - No SLA: one maintainer, funded by donations, "may discontinue at any time".
   - Offline downloads are allowed in pieces: at most 3,000 tiles and 50 MB per download
     the user starts, a distinct User-Agent, at most 4 requests at once.
2. **Then: Protomaps at every zoom, with no hosting of our own.**
   - **z0–z6:** a world extract bundled in the app and read as `pmtiles://file://…`. It
     works with no network, so the map never comes up empty. Measured: 45 MB for the build
     of 2026-12-06, made by `pmtiles extract https://build.protomaps.com/<date>.pmtiles
     world-z6.pmtiles --maxzoom=6` (go-pmtiles 1.31.2) in 3 seconds.
   - **z7–z15:** Protomaps' hosted API, `api.protomaps.com`, with a key. It is free for
     non-commercial use, with a soft limit of about 1 million tiles a month.
   - The same flavor (`light`, `dark`) at every zoom, so there is no visible seam.
   - Attribution: "Protomaps © OpenStreetMap" (ODbL Produced Work).
   - If the soft limit is reached: copy the planet to our own R2 and change one URL. The
     style stays the same. Our own storage is not needed before that.

**Alternatives allowed for the online part, at the owner's choice later.**
- MapTiler: prettier styles, satellite included. Free for non-commercial use up to 5,000
  sessions and 100,000 requests a month, after which the plan pauses and the map stops
  loading for everyone. Bulk download is forbidden without an agreement, so the offline
  z0–z6 still comes from the Protomaps file.
- Stadia Maps: free for non-commercial use up to 200,000 credits (about tiles) a month.
- A different look online and offline would show a seam at z7. Choosing one of these is a
  decision about looks, not a technical need.

**Not to be used.**
- `build.protomaps.com` as a live source: Protomaps asks not to hotlink it, and it
  refuses browsers.
- Third-party copies of the Protomaps planet: Source Cooperative's is from July 2026 and
  stale, `tiles.jasontally.com` is one person's server with no guarantees, and Protomaps'
  `demo-bucket` is for demos.
- CARTO: a key since September 2026, a 30-day cache cap and no offline.
- OpenStreetMap's own tile servers: bulk and offline use are forbidden by their policy.

**Conditions this rests on.**
- **The app stays non-commercial: no ads, no paid features, no subscriptions.** Every
  free tier above assumes it. If that changes, this section is decided again (Protomaps'
  commercial access is through GitHub Sponsors).
- **The key ships inside the app and can be extracted.** Anyone who extracts it spends
  our soft limit. Accepted for now: the bundled z0–z6 keeps the map usable if the API
  stops answering.
- **A tile request discloses an area** to whoever serves it (section 16). The bundled
  z0–z6 sends nothing. Above z6, OpenFreeMap and then Protomaps' API see which area the
  owner looks at. Our own R2 copy would keep that from any third party, which suits
  section 16 best (the Mac agent's note of the same day): a reason to move to it
  besides the soft limit.

**Measured on dev, 2026-12-07.**
- MapLibre GL JS 5.24.1 draws NomadMania's `regions` layer over OpenFreeMap, Protomaps
  and Stadia styles. The id is the feature's `id` property.
- The tiles' gzip without a `Content-Encoding` header is handled by a protocol handler
  that inflates by the magic bytes. That is the approach section 10.3 takes for
  MapLibre Native, through a `URLProtocol` or a local tile server; whether Native needs
  it is the Mac spike's question.

**Not verified; for the spike or before release.**
- What the Protomaps API does past the soft limit (their FAQ was not read), and whether
  its terms say anything about mobile apps.
- Whether MapLibre Native's offline packs work with a `pmtiles://` source. A secondhand
  report says they do not; the bundled file makes that moot for z0–z6.
- The exact definition of "non-commercial" in each provider's terms.

**R13.** The extract is a data asset, not a package. Record its build date and the
go-pmtiles version that made it, and refresh it at each release.

---

## 11. The apps

**Devices.** One iOS app for iPhone and iPad (`TARGETED_DEVICE_FAMILY` 1,2), every
orientation. It lays out properly on iPhone Pro, Pro Max, the Duo folded and unfolded, and
iPad, including the Duo changing posture while a screen is open, without losing an answer
or a scroll position (owner, 2026-12-07). The layout follows size classes and the width
available: compact width is the phone layout; regular width (iPad, the Duo unfolded) puts
the map beside its sheet or the review card beside its photos, never a stretched phone
screen. Nothing branches on a device model. Every screen is checked on all of them before
its phase ends.

### 11.0 Navigation, launch, and the signed-out app

Decided by the owner on 2026-12-07. Mockups: `docs/design/screens/` (rendered PNGs, their
HTML, and how to re-render them), also on the "Wanderfill screens" design canvas (claude.ai
artifact `ddd1c432-cb35-4046-8197-51e9587c5889`). The mockups follow this section, and where
they differ this section wins.

**Launch.** The logo is on the system launch screen and stays only while the app loads.
There is no splash screen that waits, and no animation held for its own sake. The app opens
on the map.

**Three directions of work**, in the order they ship:
1. **From photos:** add trips (regions and visits) and series ticks from the owner's photos.
   This is the review, plan and apply flow of 11.3 and 11.4.
2. **Explore:** the map around the owner, or anywhere they search. Regions and series objects
   that are near, what each one is, and whether it is on their profile.
3. **Routes, starting with the phase 2 field trial:** sketching a trip, with advice from an agent the owner opts into, and
   then tickets from wanderfind (11.6). Nothing here writes to the profile.

**Tabs (phone):** Map and From photos. Routes is a third tab and stays hidden until it
ships. On regular width (iPad, the Duo unfolded) the same items are a sidebar.

**The avatar** sits at the top right of every tab and is not a tab. Signed out, it opens the
sign-in sheet (11.1). Signed in, it opens the profile: the profile map (11.2), the numbers,
Proof (evidence), History, Share, sources, journals and past runs, and the account.

**Signed out**, the app is useful at once, because the tiles are public and the photos are
read on the device:
- the map of all regions and series objects, search, and "around me";
- "what is this" on a region or an object (11.2);
- with photo access, the owner's photo dots, and a line such as "your photos are in N
  regions". Those regions are not called visited and get no visited fill: having a photo
  somewhere is not a visit (rule 1). The line is the reason to sign in, not a claim.

Signing in is asked for only when it is needed: the profile, the numbers, and any review
that ends in a plan. From photos can be explored signed out up to its first question (the
window, the coverage of the photos); the answers are bound to an account, so the review
asks for sign-in before the first one, keeps the window chosen, and carries on after reading
the live profile.

**After sign-in** the avatar shows the account, and the map's bottom sheet offers From
photos as the next step. The first time, the profile opens once, so the numbers, Proof,
History and Share are seen where they live.

**First launch explains itself in one card** over the map, dismissed once: what the app
reads (public map, your photos on this device), what it writes (nothing until you sign in
and approve a plan), and where the account is (the avatar, labelled "Sign in" until
signed in).

**Persistent banners.** An open or unreadable journal entry shows a red banner on every tab
and blocks every write until the owner closes it (section 8). Limited photo access and a
stale snapshot are grey banners in the views they affect.

**Look.** The apps use the site's "Atlas" brand, not a new one: the tokens of
`site/assets/site.css` (ink, atlas, sheet, parcel, river, contour, unread, muted, in light
and dark), its three typefaces (Bricolage Grotesque, Atkinson Hyperlegible Next, IBM Plex
Mono, all OFL, bundled), the logo and app icon from `site/brand/`, and the map key of
`site/brand/map.svg`: parcel fill is a visited region, hatching a transit only, a dotted
outline a held stay; "not read" is a grey wash with the words. Parcel means a filled region
and nothing else; actions and "you are here" are river. The tokens become one asset catalog
shared by the iOS and macOS targets.

**Not colour alone.** Visited, transit-only, held and not read differ in pattern or outline
and carry a word in the legend and the sheet, not only a hue.

**Not in the app, v1:** `delete` and `sync-header`. They stay in the CLI, where rule 2's
preview and `--confirm` already work.

### 11.1 Account and sign-in

1. **Sign-in sheet**, opened from the avatar or from the first review question:
   - what this is, in three lines: an unofficial client, it writes to a public ranked
     profile, NomadMania may suspend accounts, and that risk is the owner's (AGENTS.md §0a);
   - "Sign in on nomadmania.com" opens the site's own login page in the app (section 12);
   - "Paste a token", an equal way in that stays in every build: for anyone who prefers
     not to sign in inside the app, and for sign-ins the web view can't do (owner,
     2026-12-07).
2. The account `whoami` names, and "is this you?". Every plan is bound to it.
3. A snapshot, called a snapshot and not a backup.
4. Photo access. Full access is asked for. Under limited access every review says so at the
   top, and the coverage carries holes. Photo access can come before sign-in.
5. Sources: what each one covers, read and shown. Tracks are imported from Files.

### 11.2 Map: one engine, several views

One MapLibre map (section 10.3) with one set of sources. A view is a choice of layers,
overlays and chrome, not a second map. The view is switched by where the owner is in the
app, not by a toggle on the map.

| view | where | what it shows | header |
|---|---|---|---|
| **Explore** | Map tab, the default | all regions; the owner's visited ones in a light fill (signed in); series objects nearby; "around me" and search | none |
| **Profile** | the avatar | visited regions, transit-only hatched, held stays dotted (the site's map key), DARE, KYE, the year scrubber over photo dots, held stays, tiles not read | UN, ATLAS, NM, ranks, DARE, KYE |
| **Review** | From photos | on a card, that stay's region and photo dots only; in the group overview, the stays the list shows and nothing between them (rule 7) | the review's window and progress |
| **Route** (later) | Routes | the sketch on its own hatched layer, labelled "sketch — not on your profile" | the route's name |

The numbers header lives only in the profile view. The owner knows their numbers; Explore
and Review use the screen for the map (owner, 2026-12-07).

**Explore view:**
- Opens on the last place viewed. "Around me" is a button the owner presses, and location
  permission is asked then (when in use only). The exact position stays on the device: it
  is never sent to NomadMania, and the region under it is found from the tiles, never by
  `location/get-region` (AGENTS.md §4: without `share=0` that call publishes the
  coordinate). Online tiles do reveal the area on screen, and the IP, to the tile hosts;
  the first "around me" says so once. The bundled z0–z6 map works with no tile request.
- Search: regions, countries and series objects, from the catalogue and the series lists.
- **Signed out, names may be missing.** The tiles carry ids, not names, and series titles
  come from `/ajax/V2/` with the token (AGENTS.md §6). Phase 2 measures which names can be
  read without a token (the catalogue, a public series page, the tiles themselves). What
  can't is shown as "sign in to see its name", never guessed.
- **Empty states.** Location denied: the map opens where it was, and "around me" explains
  how to allow it. Photos denied: no photo layer and no "your photos are in N regions" line,
  with one line on how to allow it. Offline: the bundled map and the last snapshot, with its
  time shown.
- Each view keeps its own camera and filters, so leaving the profile doesn't move Explore.
- Visited regions have a light fill and nothing else, so the unvisited ones read first.
- Series objects are dots by series, ticked and unticked apart; a filter picks the series.
- **"What is this"** (tap a region or an object): a sheet with the name, the series, whether
  it is on the profile, the owner's photos near it, and a short description from Wikipedia
  or Wikidata. Only the object's Wikidata id (or, where none is curated, its name) is sent
  there, never the owner's location, and only when the sheet is opened. An ambiguous name
  match shows no description rather than a wrong one. Descriptions are cached by id and
  language, labelled with their source and licence, and never invented. Photos near it are
  matched on the device and labelled as nearness, not as a visit.
- "Nearest not visited" from where the map is: a plain list by distance, no score and no
  notification.

**Profile view:**
- **Header:** UN, ATLAS, NM, ranks, DARE and KYE, quoted from `profile/get-profile-data`,
  never recomputed (§6b).
- **Region sheet** (tap a region):
  - name and country;
  - visited or not;
  - every visit, standalone and trip-owned, with its dates and its quality in the site's
    words;
  - when the best visit is a transit, the line that it is stored but doesn't mark the
    region;
  - the trips that include it;
  - the series items inside it;
  - the owner's photos inside it, with the evidence facts.
- **Timeline:** a year scrubber that filters the photo layer only. The profile layer
  doesn't move with it, and a label says so.
- **Layers** for held stays from the last review, with the reason on tap, and for tiles not
  read: uncoloured and labelled "not read", never drawn as ocean.
- **Later, after the first Swift apply:** offline packs beyond z0–z6.

### 11.3 Review cards

The cards are built from the same ask and group output the CLI prints (`trip_ask`,
`series_ask`). The app adds no question and leaves none out.

**Navigation**
- Left and right swipes move between cards. There are also Previous and Next buttons, since
  the edge-swipe for back, the photo strip and VoiceOver all compete for swipes.
- Moving on never sets, clears or changes an answer. An unanswered card stays in the queue.

**Front of a stay card**
- Region and country, first and last day, and the hold reasons in AGENTS.md §5's words.
- The photos of this stay only, with an origin badge on each. Photos of other days, other
  regions, or the gap around the stay are not shown (rule 7).

**Flight days** come in two kinds with different controls, as in Python:
- a day attached to the run, which the owner can leave out ("Leave this day out");
- a day beside an impossible jump, which the owner can include ("Include this day").

Each is labelled with its day and why it is in question, and the button starts unpressed.

**Swipe up** shows the region polygon with the stay's photo dots, and the evidence facts:
count, span, distance, `evidence thin`, and how many photos are glasses or `unknown`.

**Answer chips**
- `1 transit`, `2 minimal visit`, `3 good visit`, `4 worked here`, `5 lived here`,
  `6 travelguru`, `no`, `?`, in that order.
- None selected, all the same size and colour. They wrap onto two rows on a phone, never
  into a horizontal scroller.
- One line says that below 2 the visit is stored and the region is not marked.
- On the Mac the chips are not in the initial keyboard focus, so Return can't choose
  `transit`.

**Words**
- An empty field, "Anything you want to say about it?".
- No placeholder sentence, no suggestions; autocorrect, autocapitalisation and predictive
  text are off.
- Stored verbatim as `words`, and everything the owner entered on the card as `said`.

**Boundaries**
- There is a card for every boundary the owner can act on, including cuts that nothing
  suggests. The A, B, A case through one hub needs a cut before it can be planned, and the
  owner picks where.
- "Same trip" and "New trip here" are equal, and neither is pressed.
- The standing rule is shown as text: blank is the same trip, or a new trip before a stay
  that may be open. Whether the app should require an explicit tap instead is an open
  decision (section 18).

**Series cards**
- The item and its series; the owner's photos within the radius they chose (20 km at most);
  the marks `thin`, `conflict`, `one spot` and `fast` as facts.
- `y` / `n` / `q`, none selected.

**Exhibits.** A long press marks a photo as an exhibit for the dossier. A Vision hint (a
face, or text in the image) can be shown, but it can't select a chip or mark an exhibit by
itself. Vision hints are deferred until after the first Swift apply.

**Saving**
- Each tap is written at once through the same writer `answer` uses.
- A change of mind is a replace, and every earlier reply is kept.
- A held stay's quality isn't saved until the owner has written words for it.

**Long lists.** Over about twenty questions, the app says how many and offers a narrower
window, several sittings, or carrying on. It doesn't choose for the owner.

### 11.4 Plan and apply (iPhone and Mac)

1. **The plan** is built by `trips plan` or `series plan`, from the answered trips. Held and
   unanswered groups stay out, as they do today, and are listed with the reason. The screen
   shows it as `show -v` does, plus:
   - regions that will be marked;
   - visits that will only be stored;
   - the 50-row cap on region visits, which is separate from the cap on writes.
   - before the approval, the surprises of AGENTS.md §0a step 8 that apply to this plan: a
     transit is stored and doesn't mark the region; a stay is written only after it has
     ended; dating an old country's visit can make YES worse.
2. **`check`** runs and shows its findings. Any refusal stops here.
3. **The owner approves this plan:** its digest is shown, along with its kind (trips, or the
   one series). They confirm by typing the account name. A plan that changes after that
   needs a new approval, because the approval is bound to the digest.
4. **The run** shows progress op by op. On expiry, the background-task handler stops the
   run before the next op and never cancels a request in flight (section 8.5).
5. **The read-back** shows matches, mismatches, `unproven` (presented as not done) and
   `not_counted`.
6. **After a trips plan** the app offers a series review over the same days, as a hint, as
   `apply` does.

If another device has mirrored an `open` entry (section 8.6), the screen shows it before
step 3.

On the iPhone, the run in step 4 keeps the screen awake. If the app is about to be
suspended, the expiry handler stops the run before the next op and never mid-request.
Stopping between ops leaves the journal consistent, and the next run carries on from the
journal as `apply` does today. The run screen has "Stop after this trip", which stops the
same way.

**An open journal entry, in the app** (mockups: "Writes blocked" and "An unconfirmed
write"). A dark bar at the top of every tab says a write wasn't confirmed and leads to one
screen for the entry:
- what was sent, when, and what came back, from the journal;
- "Look at my profile now": a read of the server shown as a hint, not proof, with the line
  that a visit with those dates may be one the owner added on the website;
- the owner's judgement, two equal unpressed buttons, "It reached my profile" and "It
  didn't". This is the owner appending the `done` line by hand, as AGENTS.md §5 and §7
  ask; "It didn't" appends it with an `error`. The app never closes an entry by itself,
  never picks a button from the read, and never sends the write again: to try again, the
  owner builds a new plan.
- Until then answering, planning and `check` go on; approving and writing are blocked on
  every device that sees the entry.

**Tracks in a review** (mockup: "Tracks for the dates"). Before a trips review reads
anything, it lists every source with its first and last day against the chosen dates, and
says when one can't see them. The owner imports a track from Files, or states "I have no
track for these dates" (the CLI's `--no-track`); with neither, the review is marked
incomplete, as rule 6 requires.

### 11.5 Evidence, history, share

- **Evidence:** the grade per region and the exhibits, with the projection given as a range
  and never as "ready".
- **History:** the queries, with the coverage line and unread days listed separately. The
  output is text to copy.
- **Share:** a card rendered from the live profile only.

All three live behind the avatar, in the profile.

### 11.6 Routes

The island field trial is the next iPhone milestone (§13, phase 2a). Direct agent
connections, embedded turn-by-turn guidance and ticket search follow field testing.

- **A route is a sketch.** Places and days on the route view's own hatched layer, labelled
  "sketch — not on your profile". It has no apply and can never become a plan, an answer or
  a share card. A visit comes only from the photos afterwards, through From photos (rule 1).
- **Agents, opt-in.** The owner may connect an agent of their own choosing to suggest where
  to go and what to do. The prompt can carry the owner's visited and unvisited regions near
  the route and the series items there, so the advice is concrete. That sends profile data
  to a third party, and a route's future places and dates are more private than a public
  score, so:
  - each provider is switched on by the owner, and profile context is off until they turn it
    on;
  - before each send the screen shows the payload and the recipient;
  - the token, raw photos, review lists and answers are never sent, and an agent gets no tool
    that writes to the profile (AGENTS.md rule 4);
  - an agent's "go here" is advice on a sketch. It never appears on a review card or in a
    plan, where it would read as a proposed place (rule 7).
- **wanderfind.** Our own multi-leg ticket search, offered from a route: it builds the legs
  and says how to buy them. The app sends it the places and dates of the route, and the send
  button says so; nothing from the profile goes unless the owner turns that on.

### 11.7 Writing the UI for every screen at once

The owner's concern (2026-12-07): the Duo is not a standard layout. Folded it is wider than a
phone, with system UI on a side rather than only at the top; unfolded it wants two views
side by side. The UI is written so that one code path serves the Pro, the Pro Max, the Duo in
both postures, the iPad in both orientations, and an iPad window in Split View or Stage
Manager, from the first screen of phase 2. Mockups of three screens on all of them: the
"Wanderfill screens" canvas, row "Every device".

**Measure the Duo first** (phase 2, before the first screen; nothing here has measured it).
On the Mac, from the Duo's device type in Xcode
(`xcrun simctl list devicetypes`, then the `profile.plist` in its `.simdevicetype`):
the folded and unfolded sizes in points, the scale, and in Simulator.app, folded and
unfolded, the safe-area insets on all four edges, the size classes reported, and whether
UIKit reports where the fold is. The canvas uses placeholder sizes taken from the phase 0
screenshot's proportions (folded about 420 × 610 pt, unfolded about 840 × 610 pt) until then.

**Measured on the device (2026-12-08, iPhone Duo, iOS 27.2.1, the app's `-measure YES`).**

| posture | screen (pt, @3x) | window given to the root | safe area (t, l, b, r) | size classes (h, v) | layout | chrome |
|---|---|---|---|---|---|---|
| unfolded | 951 × 669, landscape | 867 × 635 | 0, 0, 34, 84 | regular, regular | `medium` | `bottomTrailing` |
| folded | 466 × 678, portrait | 382 × 644 | 0, 0, 34, 84 | compact, regular | `compact` | `bottomTrailing` |

- In both postures the system UI (clock, battery, the call pill) is a column on the
  **right**, 84 pt wide, with nothing at the top: so `ChromePlacement` is `bottomTrailing`
  in both, read from the insets alone. The owner's report is confirmed.
- The thresholds stand as they are: 382 pt is under 500 and 867 pt is under 900.
- UIKit reports the hinge (`UIHingeInteraction`, iOS 27.1+): its status (closed, partially
  open, fully open) and its `angle`, **in radians** (about π open, 0 closed). It does not
  report where the fold is on the screen, so the panes do not split at it.
- While it folds, the left half of the unfolded screen blurs and the right half stays
  sharp, being the part that becomes the folded screen (the owner): what has to stay
  readable through the change, a detail column or a panel, goes on the right.
- The app moves from the inner display to the outer one: the screen size changes, not
  only the window. A `devicectl` screenshot needs `--display-unique-id` for the inner one.

**Layout classes come from the window's width, never from the device.** One value,
`LayoutClass`, is computed from the width the root view is given:

| class | width | what it gets | typical window |
|---|---|---|---|
| `compact` | under 500 pt | one pane; detail in a bottom sheet; tab bar | Pro, Pro Max, Duo folded (to confirm), an iPad window at a third |
| `medium` | 500–899 pt | two panes: the primary view and a trailing detail column (320–400 pt); tabs as a top bar | Duo unfolded, iPad mini portrait, an iPad window at half |
| `wide` | 900 pt and over | sidebar, primary view and detail column; the sidebar collapses to an overlay in portrait | iPad portrait and landscape, Mac |

Size classes are read too, but don't decide alone: the Duo may report a compact width while
it has room for two panes, or the reverse. The thresholds are constants in one file and are
set from the measurements above.

**Panes, not screens.** Every screen is written as a primary view plus a detail view, and the
layout decides where the detail goes:
- the region sheet, "what is this", the stay card's answer area and a profile section are
  each one view, placed in a bottom sheet in `compact` and in the detail column in `medium`
  and `wide`. There is no second iPad version of a view;
- the map is the primary view of Map and of the profile, and it never sits under a sheet in
  `medium` and `wide`: the detail column takes width from it instead;
- From photos: in `compact` the group list and the stay card are two screens; in `medium` the
  list is the primary pane and the card the detail, so the Duo unfolded shows both; in `wide`
  the card's photos and its answers split again into two columns.

**State lives outside the views.** Selection, answers in progress, the open group, sheet
detents and scroll positions (by item id, not by offset) are held in observable models keyed
by ids. A posture change rebuilds the layout and the same selection shows up in the new
place: the region open in a sheet is open in the column after unfolding, and the card being
answered stays the card being answered. Nothing is lost, and no answer is sent or changed by
a layout change.

**Safe areas on every edge.** Floating controls on the map are placed inside the safe area on
all four edges, never at fixed offsets from the top or the right, so system UI on the Duo's
side has room. The map alone ignores the safe area. Touch targets stay 44 pt.

**Navigation controls, the same on every screen** (owner, 2026-12-07):
- a pushed screen has Back, labelled with the screen it returns to ("‹ Group 2"), and the
  edge swipe back always works;
- a sheet has its grabber, a Close button (✕), and closes when swiped down. The map's own
  bottom sheet in Explore is part of the map and has no Close;
- a modal flow (sign-in, export, approval) has Cancel, and its last step has Done;
- nothing is reachable only by a gesture: every swipe has a button beside it (as the review
  cards already require).

**Where those controls sit is a layout decision too.** On the phones they are where iOS puts
them: Back and Cancel top-leading, Close and Done top-trailing. On the Duo folded, the owner
reports that navigation usually sits at the bottom right, by the thumb and away from the
system UI on the side. So `LayoutClass` comes with a `ChromePlacement`: `top` (iOS default)
or `bottomTrailing`, where Back, Close and Done move into one cluster at the bottom-trailing
corner, inside the safe area, and the screen's own actions (Previous, Next) stay on the
bottom bar to their left. The placement is chosen from what the measured safe areas say
(system UI on a side rather than at the top), never from the device's name.
- First measure whether iOS on the Duo folded already places the system back button there.
  If it does, we use the system `NavigationStack` controls as they are and add nothing.
- If it doesn't, the custom cluster replaces the system back button only in that placement,
  and the interactive edge-swipe back is kept working (hiding the system back button turns
  it off in UIKit unless it is re-enabled). A UI test checks both on every pushed screen.

**The fold.** If UIKit reports where the fold is, the two panes of `medium` split at it.
If it doesn't, the split follows the detail column's width and nothing is placed across the
middle that would be cut by the crease: no chip row, no text field, no photo's face.

**Checked by tests, not by eye only.**
- Snapshot tests of every screen at a fixed set of window sizes: Pro, Pro Max, Duo folded,
  Duo unfolded (the measured sizes), iPad mini portrait, iPad 13" portrait and landscape, and
  an iPad window at a third and at half. They run in CI with each layout class's thresholds.
- A test per screen that changes the window size across a threshold with a selection open
  and checks that the selection, the answers and the scroll position survive.
- Before each phase ends, the owner checks the Duo folding and unfolding on a device or in
  Simulator.app (phase 0 found that `simctl` can't fold it).

### 11.8 Starred places, "I was here", and export

Asked for by the owner on 2026-12-07. Three things on any series object or region in
Explore, each on its own button in the "what is this" sheet: **Star**, **I was here** and
**Share**. Mockups: the canvas, row "Starred, marked, exported".

**Star: places the owner wants to go.**
- A star is the owner's own list, kept on the device and in their private iCloud (CloudKit
  private database), never sent to NomadMania: the site has no such list, as far as we know.
- Starred objects and regions get their own map style in Explore (a star on the object, a
  ring on the region) and their own filter, "Starred". A starred object that is ticked on the
  profile keeps its star until the owner removes it.
- Lists: one list, "Want to go", in the first version. Named lists (one per future trip)
  come with Routes (11.6), where a list becomes the start of a route sketch.

**I was here: a mark made on the spot.**
- The owner opens the object and taps "I was here". That is their own statement, made
  without being asked, like `series named` (AGENTS.md §6): the app never prompts it, never
  suggests it from the location, and sends no notification when the owner is near a starred
  place (rule 7).
- At the tap the app records, on the device only, the time and the device's location and
  shows the facts next to the mark: "you are 0.4 km from it", or "you are 31 km from it",
  as a fact and not a refusal. Location off: "no position recorded".
- It offers "Take a proof photo now", which opens the camera. The photo goes into the
  library like any other and can be marked as an exhibit; a selfie with a landmark is
  Class 1 evidence (AGENTS.md §6a).
- A mark is not a tick. It goes into **To write**, a list in From photos beside the
  reviews, as the answer "I was here" to that item, with the mark's facts as its evidence
  (said: "marked on the spot", the time, the distance, the photo if one was taken). From
  there it goes through the same series plan, `check`, approval and apply as every other
  tick, one series per plan (rule 5). A mark can be removed until it is applied.
- Regions get no "I was here": a region visit comes from the photos once the stay is over
  (§5, finished stays only). The mark on a region's sheet would read as a visit that is
  still going on.
- **Contract first.** The answers file has no kind for a mark made on the spot. It is
  added in Python first (a new `source` on a series answer, with the time, the position's
  distance and the photo id), with a test, and then ported, as section 1 requires.

**Share: one place, or several in order.**
- **One place:** the system share sheet with the object's name and coordinates, an Apple
  Maps link and a Google Maps link, so Waze, Google Maps, Apple Maps or a message all work
  from the sheet as usual.
- **Several places** (from the Starred list, or a selection on the map): the owner puts them
  in order by dragging. The app can sort them by "nearest next" from where the map is, as a
  button the owner presses; it never reorders by itself. Then "Open as a route":
  - Google Maps: one directions link with the places as waypoints. Google's links carry a
    limited number of waypoints (the documentation gives 9, fewer on some mobile
    browsers; measure in the app before relying on it). A longer list is split into legs,
    each one link, said so on the screen;
  - Apple Maps: the places opened as pins in Maps (`MKMapItem.openMaps(with:)`); whether
    Maps then routes through several stops from a link or an API is to be measured on the
    iOS version we target;
  - Waze: one place at a time (its links take one destination);
  - a GPX file (waypoints and a route) through the share sheet, for Organic Maps, OsmAnd,
    Google My Maps and anything else that imports one.
- Sharing sends the places' names and coordinates to whichever app the owner picks, and
  nothing from the profile; the sheet says so the first time.

---

## 12. Token handling

**Lookup order in the CLI**, kept as today and then extended:
1. `NM_TOKEN` in the environment;
2. `.env`, found as Python finds it;
3. the Keychain.

The CLI says which one it used. A Keychain error such as `errSecInteractionNotAllowed`
(locked, or over SSH) is an error, not a reason to fall through. Only an absent item falls
through, so a locked Keychain can never switch accounts silently.

**Keychain item:**
- generic password, `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, not synchronised;
- shared between the Mac app and the CLI only through one `kSecAttrAccessGroup` under our
  team ID, which means a CLI signed with Developer ID and that entitlement;
- **the CLI ships as the executable of an app bundle** with its own Developer ID
  provisioning profile, linked onto `PATH` by a symlink. A bare Mach-O that claims
  `keychain-access-groups` has no profile to carry, and macOS kills it at launch (measured
  in phase 0, section 13);
- an unsigned CLI (`swift run`, a plain Homebrew build) can't see the app's item, and uses
  `NM_TOKEN` or `.env`. Measured in phase 0: it gets "not found", not an error;
- every query sets `kSecUseDataProtectionKeychain`, the delete included: in phase 0 a
  `SecItemDelete` without it removed the data-protection item as well.

**Entry in the apps: sign in on the site, in a web view** (owner, 2026-12-07; this replaces
the earlier "no web-view login").
- "Sign in on nomadmania.com" opens a `WKWebView` on the site's own login page, with a
  non-persistent `WKWebsiteDataStore`, so nothing of the site's session is kept by the view.
- The owner signs in there as they would in Safari. The app injects no script into the page
  before login, reads no form field, and never sees or stores the password.
- Each attempt gets a fresh non-persistent store. The view can't see Safari's cookies, so a
  session in Safari doesn't carry over; every web sign-in is a full login.
- The view shows the page's full host at all times, and refuses any main-frame navigation
  off the nomadmania.com login hosts (a list fixed in the app, measured in phase 2). An
  external sign-in provider that needs another host is not followed; the sheet offers paste.
- **When the token is read.** Not on "a navigation finished": a redirect finishes too, and
  the site may sign in without navigating. After each main-frame navigation, and on a short
  bounded poll after the login form is submitted, the app checks that the main frame's
  origin is exactly `https://nomadmania.com` (or a measured `www` variant), then runs one
  script, `localStorage.getItem('token')`, in the page content world and never in a frame.
  The shape check is a sanity check only. The script's result and any JavaScript error are
  never logged, printed or put in a crash report: an exception string can hold the token.
- **Saved only after the owner confirms.** The token is held in memory, `whoami` runs with
  it, the sheet shows the account it names and asks "is this you?". Only a yes saves it to
  the Keychain. Cancel, timeout, no network, a refused token and a different account each
  have their own message, and none of them saves anything. The view and its store are then
  discarded.
- The sheet says in one line that the login page runs inside this app, so the owner is
  trusting the app with it, and offers paste beside it as an equal button, not a footnote.
- ASWebAuthenticationSession can't be used: it needs the site to redirect to our URL scheme,
  and NomadMania doesn't. A supported callback would need NomadMania's cooperation (§18.2).
- Checked in phase 2 (2026-12-08): the login page offers a username or email and a password
  only, no Google, Facebook or Apple button. Google would refuse OAuth in an embedded web view
  (`disallowed_useragent`) in any case; two-factor and pop-up flows are unverified, and an
  owner whose sign-in needs them uses the paste path.
- **App Review.** Internal TestFlight is not reviewed for this. Before anything wider, the web
  view is judged against guideline 5.2.2 (third-party services need permission) and 4.8, and
  that is part of the decision in §18.2. Paste may have to become the default there.

**Entry by paste** stays, in the apps and as the CLI's only way: the owner runs
`copy(localStorage.getItem('token'))` on nomadmania.com and pastes into a secure field. The
pasteboard is read only on that paste, and cleared afterwards if it still holds the token.
No password, ever.

**Never:** in logs, crash reports, analytics (there are none), URLs, screenshots of
settings, the share sheet, or any file other than the owner's own `.env`. Section 8.1's
echo tests enforce this.

**Sign out** ("Forget token") removes the Keychain item, and that only ends the app's access.
The token itself stays valid on the server for up to a year, so the screen tells the owner
to log out and back in on the site to revoke it. Whether a site logout really invalidates a
token that was copied out is measured in phase 2, and the screen says what was found. The
app keeps no other copy of the session.

---

## 13. Phases

A phase is done when its exit criteria are met, not when its work list is.

### Phase 0: spikes

Work:
- **MapLibre** showing the regions layer with the visited fill on an iPhone, the gzip
  question settled, and a fallback that works.
- **PhotoKit measurement** (section 9.3), on its own bundle id, including the `ownModel`
  EXIF read: what it costs for iCloud-only originals, and whether messenger saves really
  have no location.
- **Canonical JSON** in Swift against hand-picked values in every dialect of section 6.
- **`flock`:** Python holds the lock and a Swift binary refuses, and the reverse.
- **Keychain access group** shared between a Developer ID-signed CLI and the Mac app.
- **Redirects:** whether any nomadmania.com API path redirects today (a read, sent once by
  hand by the owner).
- **Linux CI** building a core package with swift-crypto, swift-protobuf and zlib.
- **Base map** chosen, licence recorded.

Exit:
- a screenshot of the map;
- the PhotoKit table committed into section 9.3;
- the JSON spike byte-identical;
- `flock` and Keychain both working;
- redirect behaviour known;
- CI green on macOS and Linux.

**Progress (2026-12-07, on dev, Linux, Swift 6.4.3):**
- done: canonical JSON byte-identical. `swift/Tools/record-json-fixtures.py` records 107
  inputs (51 of them malformed) in all nine dialects, plus 37,775 floats; Swift matches every
  byte, every `repr` and every error message (`WanderModelTests`). The trap it caught:
  Swift's `String ==` calls `"é"` and `"e\u{301}"` equal, so they were one object key;
  `JSONString` now compares code points;
- done: `flock` interop with the real `account_lock`, both directions, with Python's own
  words in the refusal (`WanderWriteTests`). Linux only so far; macOS runs in CI;
- done: the core builds on Linux with swift-crypto, swift-protobuf and zlib; the module
  graph is checked by `swift/Tools/check-graph.py`, which found the Read → Geo/Review
  edge corrected in section 4.2;
- done: `.github/workflows/swift.yml` green on Linux and macOS (macos-26, Xcode 26): the
  Python suite, fixture freshness, the parity count, the Swift build and tests. The
  macOS job runs the `flock` interop too, so `flock` is done on both systems;
- done: the base map, decided by the owner (section 10.4), with its licences recorded
  there;
- left for the Mac or the owner: see the m5x note below, and the brief after it.

**Progress on m5x (2026-12-07, Xcode 27.2, Swift 6.4.2, iOS 27.2 simulators):**
- done: `cd swift && swift test` passes on macOS, the `flock` interop with the real
  `account_lock` included;
- done, MapLibre: `apple/Spikes/Map` (`xcodegen generate`), MapLibre Native iOS 7.0.0
  pinned exactly (7.1.0 was 12 days old). OpenFreeMap's `positron` as the spike's base map,
  the `regions` overlay with made-up visited ids filled by `["in", ["id"], ...]` on the
  feature id, the rest muted. `screenshot.png` (iPhone 18 Pro) and `devices.png` (Pro Max,
  iPad Pro 13", iPad mini, the Duo folded) are committed. Gzip, as section 10.3 now says:
  the server's header is honest today and MapLibre draws directly; with the header removed
  it draws nothing, and the local tile server (launch argument `-tiles local`) draws the
  same 189 features. URLSession decodes the honest header by itself (the bytes it hands
  over have no `1f 8b`), which is section 8.1's concern, not the map's;
- the Duo unfolded is not shot: this Xcode has no Simulator.app, and `simctl` cannot fold.
  Powering the Duo's displays on and off with `simctl io … screenConfig` is **not** a fold:
  it left SpringBoard crashing in a loop (`FBSDisplayMode` in its classic-mode display
  lies) until the simulators were shut down. Do not do that again; unfold it in
  Simulator.app or on a device. On the device (2026-12-08, iPhone Duo): the spike installs,
  and draws the base map and the visited fill. Folded, confirmed by the owner, the screen
  is 1398×2034 and the map fills it (`duo-folded.png`). Unfolded (the inner display,
  2853×2007 in landscape, captured with `devicectl device capture screenshot
  --display-unique-id`; the default captures the outer display only, black when unfolded)
  it first showed Svalbard, zoomed in: a camera set while the view had no size, kept by its
  top-left corner through the resize. `FittingMapView` now sets the camera only once the
  view has a size and fits the area last seen on every size change. Seen on the device,
  folded and unfolded and back, by the owner: the same area stays in view
  (`duo-unfolded.png`). So the Duo is done on a device;
- measured, PhotoKit: section 9.3's "Measured", on the Mac and since 2026-12-08 on the
  iPhone. To install on a phone, build for its id with `DEVELOPMENT_TEAM=BKY9R5336T
  -allowProvisioningUpdates -allowProvisioningDeviceRegistration`: a build for
  `generic/platform=iOS` signs with a profile that lacks the device (`0xe8008012`). What follows is how the spike was first built: `apple/Spikes/PhotoKit`, one source for an iOS
  and a macOS target, bundle id `…spike.photokit`. It reads the album `wanderfill-spike`
  only (a regular or a shared album of that name), shows the values on screen for the
  owner, and copies or saves (`Documents/photokit-table.md`) only the committable table:
  present or absent, kinds, a filename's shape (`AAA_9.HEIC`), size buckets. It first asks
  for the original without the network, so "downloaded" is measured, not guessed. Needs the
  album prepared and, for the iPhone, a signing team in Xcode;
- done, Keychain access group (2026-12-08): `apple/Spikes/Keychain`, one probe built as a
  Mac app (bundle id `…spike.keychain`) and as a bare tool, both with
  `keychain-access-groups` = `$(AppIdentifierPrefix)com.faeton.wanderfill.spike.keychain`,
  the team passed at build time. A made-up secret, the data-protection keychain,
  `WhenUnlockedThisDeviceOnly`, not synchronised. Measured:
  - the app stores and reads it, Apple Development and Developer ID builds alike (the
    Developer ID one exported with `method developer-id`, which made a "Mac Team Direct"
    profile for it), and each reads the other's item: the group is the team's, not the
    certificate's;
  - **the bare tool with the entitlement is killed at launch** (`Killed: 9`): a restricted
    entitlement needs a profile and a bare binary has nowhere to carry one;
  - **the app's executable run from a shell, through a symlink, reads the item**: that is
    how the CLI ships (section 12);
  - a bare tool signed by the team with no entitlement, and an ad-hoc build (as `swift
    run`), get `-25300` (not found): they can't see it, and nothing errors;
  - deleting from the app removes it for the CLI (`-25300` after);
  - a `SecItemDelete` without `kSecUseDataProtectionKeychain` removed the data-protection
    item too;
  - the file-based login keychain is no way round: a team-signed tool reading the app's
    item there got `-128` (a dialog, cancelled), as did the ad-hoc build;
  - not measured over SSH, and not needed (the owner, 2026-12-08: the Mac is used only at
    the Mac, and is off otherwise). The rule of section 12 stands without it: a Keychain
    error is an error, never a fall-through to another token source;
  - with the screen locked (2026-12-08, read every 5 s through the app's symlinked
    executable): readable for the first 5–10 s, then `-25308`
    (`errSecInteractionNotAllowed`) on every read for as long as it stayed locked, and no
    dialog; after the unlock it read again at once. So an agent working on while the owner is away loses the token about ten
    seconds after the lock, and the CLI has to stop there with that error (section 12),
    not fall through to `.env`. A run that started before the lock and reads the token
    only once at its start goes on; one that reads it per request does not;
- done, redirects: the owner ran `apple/Spikes/Redirects/check_redirects.py` (the token
  only over https to nomadmania.com; the `http://` and `www.` forms without it). No API
  path we use redirects; only plain `http://` does, to https. Section 8.1 has the results;
- decided, base map: section 10.4 (owner, 2026-12-07). The spike's OpenFreeMap `positron`
  is step one of it. The bundled z0–z6 Protomaps extract is shown on a device (2026-12-08,
  iPhone Duo in airplane mode, Wi-Fi off): `pmtiles extract
  https://build.protomaps.com/20261207.pmtiles --maxzoom=6`, 45 MB, 5 requests, bundled
  (gitignored) and read as `pmtiles://file://…` by MapLibre Native 7.0.0 with a style
  written in the app (earth, water, boundaries; no labels, since glyphs would need the
  network). Launch argument `-base offline`; `offline.png`. The NomadMania overlay drew
  too, from MapLibre's cache of the earlier online runs: offline, the overlay is only what
  was seen before. A development build installed while offline does not launch ("profile
  has not been explicitly trusted") until the phone has been online once to verify it.

#### Phase 0 on the Mac: the brief for the agent on m5x

Written 2026-12-07 for a Claude Code (or Codex) session on m5x. Everything else in phase 0
was done on dev (Linux) and is in CI. This is the part that needs a Mac, Xcode, an iPhone
or the owner.

**Before starting.**
- Read AGENTS.md in full, then this document's sections 3 (rules), 9.3 (PhotoKit),
  10.3 (the map), 12 (token handling) and 16 (distribution). The rules hold for spikes too.
- Work in a worktree of branch `faeton/swift`, never by switching the shared checkout:
  `git -C ~/work/wanderfill fetch && git -C ~/work/wanderfill worktree add
  ~/work/wanderfill-swift faeton/swift`. Dev pushes to the same branch, under `swift/`,
  `tests/` and `src/`: keep to `apple/` and to this document, and
  `git pull --rebase` before every push.
- Check the toolchain: Xcode 26 or later (`swift --version` 6.2 or later; the pinned
  swift-crypto and swift-protobuf need tools 6.2). `cd swift && swift test` must pass
  before anything else; it runs the conformance suite and the lock interop
  (`WANDERFILL_PYTHON` or `.venv/bin/python` at the repository root).
- Spikes go under `apple/Spikes/<Name>/`, each its own Xcode project or package, each with
  its own bundle id (`…wanderfill.spike.map`, `…spike.photokit`, `…spike.keychain`),
  never the id a later app that writes will have. They are throwaway code. What they
  measure goes into this document, and only that has to last.

**Never, in any spike.**
- No write to NomadMania of any kind, and no read that needs the token except the
  owner's own redirect check below. A spike that needs the owner's visited regions takes
  them from a snapshot the owner made (`wanderfill export`, in their `workspace/`) or uses
  a handful of made-up ids. Commit neither.
- The token is never asked for, printed, pasted, put in a command line you write or
  committed (AGENTS.md section 1). The Keychain spike uses a made-up secret.
- No private PhotoKit API, no web view in a spike (the app's sign-in web view is section 12,
  built in phase 2), nothing that uploads a photo or a coordinate.
- Nothing from the owner's library is committed: no image, no coordinate, no EXIF dump.
  The PhotoKit table holds property names, kinds and yes/no answers only.

**1. MapLibre (exit: a screenshot of the map).**
- An iPhone app (iOS 17+) with MapLibre Native from its Swift package, pinned to an exact
  release at least two weeks old (R13).
- The `regions` overlay from `https://maps.nomadmania.travel/tiles/regions/{z}/{x}/{y}.pbf`
  (no auth) with a visited fill applied as an expression on the feature id, everything
  else muted.
- Settle gzip: those tiles are gzipped with no `Content-Encoding`. First find out whether
  MapLibre draws them as they come. If not, build the first fallback of section 10.3: a
  tile server on `127.0.0.1` inside the app that fetches, sniffs `1f 8b` and inflates,
  using `Gzip` from the core package (`WanderModel`, `Gzip.inflateIfGzip`). Try a custom
  URL scheme only if the MapLibre version in use is shown to route its requests through
  our `URLProtocol`.
- The base map is decided (section 10.4): use OpenFreeMap `positron` for the spike, no
  key. Also show the second step working: a z0–z6 extract made with `pmtiles extract
  --maxzoom=6` (about 45 MB, not committed), bundled and read as `pmtiles://file://…`,
  with the network off. The hosted API part needs the owner's key and waits for it.
- Commit the screenshot as `apple/Spikes/Map/screenshot.png`, and in this note what
  MapLibre did with the gzip and which fallback works.

**2. PhotoKit measurement (exit: the table in section 9.3).**
- Ask the owner to prepare the photos of section 9.3, one of each kind, and to put them
  in an album named `wanderfill-spike`. The spike reads that album only, not the library.
  Preparing them is the owner's work: some need a second phone, Messages, WhatsApp,
  Telegram, the Meta AI app, a shared library and a shared album.
- On the owner's iPhone (a development build from Xcode), and once on the Mac, record per
  photo what section 9.3 lists: `sourceType`, `mediaSubtypes`, the `PHAssetResource` types
  and `originalFilename`; from the original's EXIF, make, model, lens model,
  `OffsetTimeOriginal`, software, and whether a GPS block is present (present or absent,
  never the values); whether reading it downloaded the original, how long that took and
  how big it was; whether a degraded image came back (`PHImageResultIsDegradedKey`); and
  whether a `PHCloudIdentifier` maps both ways.
- Put the table into section 9.3 under "Measured", one row per kind. Then say, in this
  note, what it means for `ownModel` as section 9.3 drafts it: confirmed, or tightened,
  and how. Loosening it is the owner's decision (section 18, decision 5), not the spike's.

**3. Keychain access group (exit: shared between a signed CLI and the Mac app).**
- Needs the owner's Apple Developer team (a paid membership) and a Developer ID
  certificate on m5x. If either is missing, stop here and say so; nothing else in phase 0
  depends on it.
- A tiny Mac app and a tiny command-line tool, both signed with the team and the same
  `keychain-access-groups` entitlement. The app stores a made-up secret as a generic
  password, `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, not synchronised; the CLI
  reads it.
- Show three more things: an unsigned build (`swift run`) cannot see the item; over SSH,
  or with the keychain locked, the CLI gets `errSecInteractionNotAllowed` and reports it
  as an error, never falling through to another token source (section 12); deleting the
  item from the app removes it for the CLI.

**4. Redirects (exit: redirect behaviour known).**
- One read per surface, run by the owner, never by you, with the token read from their
  `.env` inside the command so it never appears in the conversation. Write the command
  for them to run with `!` in Claude Code. It prints only the status code and any
  redirect target, follows no redirect (`--max-redirs 0`), and posts to a read endpoint:
  `webapi/user/status-quick` (the `NMTOKEN` header), `ajax/V2/` with
  `action=getData&type=seriesSingle&id=22&lang=en` (the `token` form field), and one
  tile GET. Also try `http://` and `www.` for the first, to see which forms redirect.
- Write what came back into section 8.1's "Phase 0 checks whether nomadmania.com
  redirects" point. A redirect on any API path today means every write would come back
  `unknown`; say so plainly if it does.

**When done.** Update this progress note: each item done, with what was measured. Then
the phase 0 exit list is met, and the Mac part of phase 2 (the read-only apps) can start
from the map spike.

### Phase 1: foundations

Work:
- The conformance recorder, its determinism hooks (section 7.1), and the committed fixture
  inventory.
- `WanderModel`: wire and executable types, the codecs, canonical JSON, hashing, the file
  readers and writers, `validate`, the manifest.
- The ethos tests (R7) and the product-graph tests (R2).
- The parity report.

Exit:
- zero pending in the manifest, key, legacy key, fingerprint, journal name and `validate`
  fixtures, and in every recorded plan, list and answers file;
- Swift reads every Python-written plan and list and writes it back byte-identical;
- Swift reads every answers file Python and the pages write.

**Progress (2026-12-07):**
- done: the recorder, `tests/conformance.py`, run as
  `pytest -q --record-conformance=swift/Fixtures/conformance` (with `=`: given apart,
  pytest takes the directory for a test path). It captures inputs while the suite runs,
  then runs each Python function again on a normalised copy (times fixed, temporary and
  home paths to `/conformance-root`), so the fixtures are true pairs and two runs give the
  same bytes. 4,084 fixtures: `op_key` 484, `basis` 72, `fingerprint` 86, `validate`
  1,870, `plan_file` 112, `plan_load` 117, `list_file` 167, `answers_file` 27, `json_of`
  1,149. About 5 MB; large adversarial inputs are stored gzipped;
- done: WanderModel's wire plan and op (`Plan.load` with Python's `TypeError` words),
  `Op.key`, `Op.legacy_key`, `basis_of`, `fingerprint`, the journal name, `validate`, the
  strict reader `json_of`, the list digest. All 4,084 fixtures pass (`ConformanceTests`).
  What that took: Python's `==`, `<` and `repr` over JSON values, CPython 3.13's small-list
  sort (`count_run` and binary insertion, so a `TypeError` names its operands in Python's
  order), `date.fromisoformat` with its errors, and a parser without recursion that stops
  where CPython's scanner does (9,998 levels);
- done: the executable model (section 5): typed ids per namespace, `PlannedQuality` 1 to
  6, a date type per context, `ExecutableOp` with no delete case, made only through
  `validate`. Checked on every recorded plan: it is made exactly when Python's `validate`
  is empty, and its regions are Python's `regions_touched`. One deliberate difference:
  an id past `Int` (Python takes any integer) is refused, with its own message;
- done: `journal_name` and `regions_touched` are recorded too (4,230 fixtures in 11 kinds),
  and the 18 answers files the pages wrote are among the inputs, with a test that fails if
  they stop being;
- done: the parity report, `swift/Tools/parity.py`, from the tests each fixture came from:
  of 1,238 Python test functions, 420 reach a Swift fixture and 818 do not yet
  (`swift/parity.txt`). CI fails if the number grows. It measures reach, generously: a
  test that reaches a fixture may assert more than Swift does yet;
- two Python bugs found on the way, fixed in Python first with a test (R1): `_write_pair`
  took a file for its own by device and inode alone, and a freed inode can be reused at
  once; `regions_touched` skipped region 0, which `validate` accepts, so such an op was
  outside the drift check;
- done: the R7 test that deletions are not plan ops;
- CI pins Python to 3.13.5, the version the fixtures hold the messages of;
- known gaps: lists of 64 or more items are sorted by binary insertion, not CPython's
  merges, so only the operands named in a sort's `TypeError` could differ there; Swift's
  Unicode tables may be newer than Python's 15.1, so `repr` of a character assigned since
  could differ; the other R7 tests (undo methods, cache, journal, `share=0`) wait for the
  modules they guard.

Phase 1's exit criteria are met: no pending fixture of the kinds it names, every plan and
list written back byte for byte, every answers file read, pages' included.

### Phase 2: reads and the read-only apps

Work:
- `WanderRead` (transport, read client, reporting cache) and `WanderGeo` (tiles, geometry,
  resolver).
- CLI: `whoami`, `export`, `state`.
- Keychain token store, the sign-in sheet (web view and paste, section 12) and setup
  screens; the signed-out app and the explore and profile map views (11.0, 11.2).
- First, the Duo measured (11.7), `LayoutClass` and the pane placement, with the snapshot
  matrix and the posture test in CI before any second screen is built.
- iPhone, iPad and Mac apps, read-only: the map, the region sheet, the header, the series
  layer, photo dots from PhotoKit, the timeline. Laid out for iPhone Pro, Pro Max, the Duo
  folded and unfolded, and iPad, portrait and landscape (section 11).
- Internal TestFlight for the owner.

Progress (2026-12-08, on m5x with the owner's Duo):
- The Duo is measured (11.7), and `LayoutClass` and `ChromePlacement` are in
  `apple/App/Wanderfill/Layout.swift`, the thresholds unchanged.
- The app scaffold `apple/App` (xcodegen, `com.faeton.wanderfill`, iOS 17, iPhone and iPad)
  runs on the Duo: the map with the regions layer and a tap that picks a region; the region
  detail in a sheet (`compact`) or a trailing column (`medium`, `wide`); the tabs Map and
  From photos; the sign-in and From photos placeholders. It reads no token and writes
  nothing. `-measure YES` shows and logs the window, insets, size classes and hinge.
- Owner-tested on the Duo, folded and unfolded: the pick survives a fold. Fixed on the way:
  a fold no longer remembers the half-rotated map's area (only a gesture is remembered);
  the picked region is moved into the part of the map the sheet and the search bar leave
  free; one sheet stays up while the pick changes (`sheet(item:)` re-presented it nearly
  full height); a new pick opens it at a 180 pt peek, then half, then full height.
- Sign-in and the Keychain (section 12), in the app, tested in the simulator: the sheet's
  two equal ways in, the web view on `https://nomadmania.com/login/` (non-persistent store,
  the full host always shown, any other main-frame host refused with the offer of paste),
  paste through `PasteButton` with the clipboard cleared if unchanged, "is this you?", and
  "Forget token" with the revocation note. The token is a type that prints as
  `Token(redacted)` in every form; the Keychain item is data-protection,
  `WhenUnlockedThisDeviceOnly`, not synchronised, and carries the account id and name as
  attributes, so the avatar names the account without reading the secret. A Keychain error
  other than "absent" is shown as one, never as signed out. Unit tests (`WanderfillTests`,
  hosted on a simulator) cover the redaction, the shape check, the origin rules, the
  Keychain round trip and every ending of the flow saving nothing.
- Measured on 2026-12-08: the site's login page offers a username or email and a password
  only, with no Google, Facebook or Apple button; `/login` answers 301 to `/login/`. The form
  is drawn by the page's script, so the token is read after every main-frame load and once a
  second while the page is open (15 minutes at most), not only after a submitted form.
- The app reads through one protocol, `AccountReads`, and links `WanderReadKit`
  (2026-12-09): `LiveReads` asks `whoami` for the id and `profile/get-profile-data` for
  `user_data.first_name` and `last_name`, so "is this you?" shows the name the profile page
  shows. A refused token (`auth`) and no answer (`transport`) have their own endings; every
  other read error is "could not be checked". `-fakeReads YES` (debug only) gives a made-up
  account, labelled as such. `check-graph.py` passes, and `--binary` passes on the
  simulator and the device builds.
- Compared on the owner's Mac (2026-12-09), the Swift CLI against Python on the same
  branch, from the clone with the owner's `.env`: `export --full` byte-identical
  (186,872 bytes); `whoami` and `state --series 1` identical on stdout. On stderr only the
  "KB on the wire" figures differ: Swift's are 3 to 6 times Python's (406 KB against
  127 KB for the export), so it counts the bytes after URLSession has inflated the gzip,
  not the bytes on the wire. Fixed in `swift/` the same day: the note of 2026-12-09 under
  the dev progress below.
- The Explore map (2026-12-09): "around me" (location when in use, asked on the press, the
  position kept on the device, the note about the tile hosts shown once); every series
  object from `series2` at z9 and above, whose tiles carry the object's name, series and
  member count without a token; signed in, the visited regions in a light parcel fill and
  the ticked objects filled, read once per launch (visited ids, the catalogue's names, and
  all 69 series four at a time; a series whose list did not arrive shows its objects grey,
  "not read"). A tap picks the nearest object within 44 pt, else the region. The avatar
  shows the account's initials.
- Not yet: photo dots, search, snapshot tests,
  the iPad and Mac runs; on the device, a real sign-in, and whether a site logout revokes
  a copied token.

Progress (2026-12-08, on dev, Linux):
- The read API an app codes against is in `WanderRead` before any networking:
  `ReadClient` (`whoami`, `regionCatalogue`, `visitedRegionIDs`, `visitedDareIDs`,
  `visits(in:)`, `trips(year:)`, `seriesIndex`, `series`, `profile`), its result types,
  each with a public initialiser and the server's answer beside the typed fields (`raw`),
  and `ReadError`. Every read of the protocol is strict: a list that did not arrive throws
  and is never an empty one. `Tests/WanderReadTests` holds a client that answers from
  memory, written against the public API only.
- `series/get-list` was untyped (`SeriesIndex.raw`) until an answer of it was on record:
  its field names were not guessed. Typed on 2026-12-09, below.
- `WanderRead` reads: the wire (`URLSessionWire`, one POST, never a redirect, never twice),
  the read transport over it (the two token conventions, reads retried as Python retries
  them, the closed list `ReadEndpoint` in place of a raw action name), the reads of
  `api/client.py` (`Reads`, `package`: the command line and the planner use it, an app
  cannot), the typed `LiveReadClient` an app is handed, and the cache as its own type
  (`ReadCache`, `CachedReads`): `Reads` has no cache in it, so what plans or checks cannot
  be given one.
- The recorder records phase 2 (`tests/conformance_reads.py`): each read of the client as
  a test called it, with the answers its transport gave, run again against a transport
  that replays them with the clock fixed; the real `Transport` over a scripted wire; and
  the tile and resolver kinds. 849 read requests, 59 transport reads, 159 visit rows, 246
  strict lists pass in Swift. A kind that is recorded and not replayed yet is listed in
  `swift/Fixtures/conformance/pending.json`, which the Swift suite and the parity report
  both read; a recorded kind that is in neither list fails the suite.
- Two deliberate differences from Python, both stricter. Where Python falls over a reply of
  another shape (`KeyError`, `TypeError`), Swift throws `ReadError` of kind `malformed`.
  Of several failures in one batch of reads Python raises whichever finished first; Swift,
  and the recorder's second run, the first by position.
- The token is taken out of an error's words where a reply is quoted in them (Python
  quotes up to 200 characters of a reply that lacks its list).
- `WanderGeo`: the tile arithmetic, the MVT decoder (swift-protobuf on the vendored
  `vector_tile.proto`, generated with the `protoc` and `protoc-gen-swift` of the pinned
  swift-protobuf; the geometry commands decoded here as `mapbox_vector_tile` 2.2 decodes
  them), polygons with holes and islands (`GeoShape`: covers, distance, bounds, ours),
  `TileReader` (the disk cache, two tries, `failed`, nothing kept that does not decode),
  the resolver's three steps, `region_extent_km` and the coordinate cache. All nine geo
  kinds replay: 1,009 tile arithmetic, 82 resolver calls, 57 readers, every load in turn.
  `pending.json` is empty.
- Three things found on the way:
  - `math.radians` and `math.degrees` multiply by a constant; dividing by 180 after
    multiplying by pi rounds otherwise for about one value in four. And `x ** 2` is the C
    library's `pow`, which is not always `x * x`. Both are matched, and tile arithmetic is
    exact on Linux; elsewhere it is compared to a part in a million million, since another
    C library may round `tan` or `sinh` otherwise;
  - `neighbourhood` is a set in Python, and the resolver walks it and stops at the first
    polygon that covers the point, or the first tile that failed. So which tiles are
    asked for follows a set's order. Swift follows the same order (`PySetOrder`: CPython
    3.13's tuple hash and set table), pinned by a test with Python's own orders;
  - the Python tests drew only boxes. `tests/test_geometry.py` adds a lake, a region in
    it, islands, a notch, a point on a border and a grid of points, each checked against
    where it was drawn; they are recorded, so Swift's point-in-polygon and distance are
    held to GEOS's.
- Real tiles, by hand (2026-12-08): five public tiles (regions at z5, z8 and z10, DARE at
  z6, series at z9; 33 features in the largest) decode to the same bytes of JSON as
  `mapbox_vector_tile` gives, and each of 576 points over each tile is covered by the same
  features and is as far from the nearest as GEOS says. `swift/Tools/real-tiles.py` and
  `WANDERFILL_REAL_TILES` repeat that on any tiles; nothing of the tiles is committed.
  One tile fetched through `URLSession` on Linux is kept on disk and read from there.
- The Swift command line has `whoami`, `export` and `state`. The token is read from
  `NM_TOKEN` and from `.env` (here, then above, up to the repository's root), and from
  nowhere else; which file it came from is said, the token never. Exit statuses are
  Python's: 0, 1 with no token, 2 for an error and for a command line that cannot be
  read. `tests/test_account.py` is new in the Python suite: those three commands had no
  test. Each run of `cli.main` there is recorded (`cli`: the arguments, what the client
  was answered, stdout, stderr, the status, the file written), and Swift prints the same
  and writes the same bytes of export.
- Where the Swift command line differs: a usage error is in ArgumentParser's words, not
  argparse's (the status is 2 in both); and where Python ends in a traceback over a reply
  of another shape, Swift prints `error:` and ends with 2.
- A Python bug found by the port, fixed in Python first (R1, 2026-12-09, the owner's
  call): `export` read the visited regions and the DARE areas leniently, so a reply
  without its list was exported as an empty profile. It reads them strictly now
  (`visited_dare_ids(strict=True)` is new), with tests in `tests/test_account.py`, a row
  in the README's trap table and a changelog entry; the fixtures were recorded again and
  Swift's `export` follows. Python's lenient reads still have callers (`share`, the
  reports, `delete dare`), so they stay recorded and ported.
- Still to do for the phase's exit, and not doable on dev: `whoami`, `export` and `state`
  compared with Python on the owner's account, by the owner on their Mac
  (`cd swift && swift run wanderfill whoami`, with the same `.env`).
- Conformance: 6,865 fixtures in 25 kinds, none pending (`pending.json` is empty, and a
  kind recorded with no Swift test to replay it fails the suite). The parity report went
  from 818 Python tests that nothing in Swift covers to 605 of 1,262: 648 reach a fixture
  Swift replays, and 9 are named in `swift/parity.json` with the Swift test that covers
  them directly (the token lookup, the cache rule, the client that does not print its
  token).
- The R7 tests that had been waiting for their modules are in: `share=0` on every
  geocoding request, with no way to send anything else; only the reporting commands may
  make a cache, asserted on the source of every module; and no read endpoint is a write.
- `swift/Tools/check-graph.py` checks the whole authority graph now: the package's targets
  and products as before; every `project.yml` under `apple/`, where a target that depends
  on this package may name `WanderReadKit` and nothing else (a target that gets a write in
  phase 4 is named in the tool, in that commit); and no source file of the read kit holds
  the path of a write. `--binary FILE` looks for those paths in a built binary: that half
  of the exit criterion is run on the Mac, against the built apps.

Progress (2026-12-09, on dev, Linux), from the Mac's list of that day:
- **The bytes on the wire are counted as they come.** `URLSession` inflates a gzip body
  before the first byte reaches us, so `body.count` was the size after inflating. The wire
  now says how many bytes it received (`WireAnswer.response`'s `received`), from the task
  metrics' `countOfResponseBodyBytesReceived` on Darwin. Measured on Linux
  (swift-corelibs-foundation 6.4.3): the metrics delegate is never called and
  `countOfBytesReceived` stays 0, so there the count is the body's own length where no
  `Content-Encoding` was sent, and the `Content-Length` header where one was. A chunked
  gzip body with no metrics cannot be sized; it is counted after decompression and the
  line says so ("under N KB on the wire (1 answer counted after decompression)") instead
  of passing the inflated size off. The Darwin half compiles here and is run by the macOS
  job; the figure against Python's on the owner's account is the Mac's to compare again.
- **`SeriesIndex` is typed** from the seven recorded keys: `id` and `name` are required
  (a row without them throws, as does an answer with no `data` list or an empty one), and
  `count`, `icon`, `new_icon`, `label` and `new` are `nil` where a row leaves one out or
  sends another type. `label` and `new` keep the server's names: what they mean was not
  established.
- **`ReadClient.profileMarks()`** is the app's map read moved into the core, as an
  extension of the protocol, so the live client and a client that answers from memory
  share it: the visited regions, the catalogue's ids and names, and for each series of
  `series/get-list` its objects and what is ticked, four at a time, in the order of the
  list. A series that did not arrive is `notRead` with the kind of failure, and so is the
  list of series itself (`SeriesMarksList.notRead`): neither is ever an empty one (R8).
  The visited regions and the catalogue must arrive, and a refused token stops the read
  wherever it turns up. `tick(_:)` answers `ticked`, `notTicked` or `unknown`.
  - No lighter read of the ticks was found. `seriesTicked` asks the same `seriesSingle`
    and gets the same bytes; nothing else on record lists ticks. Two things would make
    one, and both need a measurement on the owner's account, key names only: what
    `data.series` of `profile/get-profile-data` holds, and whether a series' `score`
    there (or in `series/get-list`) changes with a tick, so that only the series whose
    count moved would be read again. `profileMarks(only:)` already reads a chosen few.
  - **Found on 2026-12-09, in the owner's browser, and built the same day:** the site's
    Series page reads every series' ticked count in one request,
    `series/get-series-with-group` with `group=all` (docs/nomadmania-api.md, "Ticked
    counts"). It is `ReadEndpoint.seriesTickCounts` and `ReadClient.seriesTickCounts()`,
    typed as `SeriesTickCounts`, and `series_tick_counts()` in Python. The app keeps
    each series' count beside the list it read (`apple/App/Wanderfill/TickRefresh.swift`,
    tested): at launch it reads the counts, keeps the lists whose count has not changed,
    labelled with the time they were read and never as read now, and reads the others;
    with no counts, or a snapshot over a day old, it reads every series. The counts also
    name series `series/get-list` leaves out (Culinary Delights, 67, with objects on the
    map), and the app reads those too. A plan never uses a count: `series review` and
    `apply` read the lists.
- **`MarksSnapshot`** is the marks for when there is no network: the account they were
  read for, the time the read began, and the marks, with `encoded()` and
  `init(decoding:)` (JSON, sorted keys, `format: 1`; some 75,000 object names make it a
  few megabytes). The marks cannot be had from it without the time beside them. A file
  of another format, with an id twice, or with a series that is neither read nor said to
  be unread, throws and is not shown as a profile. It is a cache of reads: nothing is
  planned or checked from it.
- **Search** (`SearchIndex`, in WanderModel, pure): regions, the countries their names
  begin with (the words before the dash, as `countries.py` splits them), and series
  objects. Names are compared folded: no case, no accents or other marks, `ß ø ł æ đ þ`
  spelled out, an apostrophe both joining and separating (`d'ivoire`, `divoire`,
  `ivoire`; `nukualofa`). Every word of the query must be found, in any order; the kinds
  of match, best first, are the whole name, its beginning, the beginnings of its words,
  inside its words, and a letter or two wrong. No score. `SearchIndex(marks:)` builds it
  from the marks.
- **Geometry for the region sheet** (`RegionGeometry`, in WanderGeo, tiles only):
  - `walk` finds the z9 tiles a region is drawn in, from a point inside it, through every
    neighbouring tile that holds a part of it; `objects(_:in:)` then says which objects
    (`SeriesPoint`, or anything with an id and a place) the region covers in their own
    tile. A tile that did not arrive is named, an object in it is `notRead`, and the list
    is then not `complete`. Known limit: a part of the region that no chain of
    neighbouring tiles joins to the starting point is not walked to.
  - `nearestNotVisited` lists the regions of the catalogue that are not visited by
    distance in kilometres, with `provenKm`: how far the tiles that were read vouch for
    the list. A region farther than that, or past a tile that did not arrive, is not
    listed, for one that was not looked at may be nearer.

#### Phase 2 on the Mac and the iPhone: what dev leaves

Written 2026-12-09, after the dev half was pushed and green in CI (python, swift-linux,
swift-macos).

- **Before anything else:** `git pull --rebase`, then `cd swift && swift test` (it needs
  `.venv/bin/python` at the repository root, or `WANDERFILL_PYTHON`).
- **The exit criterion only the owner can meet:** in the clone with the owner's `.env`,
  run each of `whoami`, `export --full --out workspace/swift-export.json` and
  `state --series 1` with `swift run wanderfill` from `swift/`, and the same three with
  `.venv/bin/wanderfill`, and compare. `export` should be byte-identical; `state` and
  `whoami` line for line. A difference is a Swift bug unless Python is wrong (R1). These
  are reads only.
- **Linking the package in the app:** in `apple/App/project.yml`, as the Map spike does:
  `packages: Wanderfill: path: ../../swift` and, on the target, `- package: Wanderfill`
  with `product: WanderReadKit`. `python3 swift/Tools/check-graph.py` then counts the
  target, and fails on any other product.
- **What the app is handed:** `LiveReadClient(token:)` conforms to `ReadClient`; a preview
  or a test uses a client that answers from memory (`Tests/WanderReadTests/
  ReadClientTests.swift` has one). Every read throws `ReadError`; `kind == .auth` is a
  refused token, `.unproven` a list that did not arrive. Tiles and placing a coordinate
  are `TileReader` and `RegionResolver` in `WanderGeo`, with no token in them.
- **The token on Apple's side** is the Keychain store and the sign-in sheet of section 12,
  both written in `apple/` on 2026-12-08 and signed in with on the Duo both ways (the
  progress note above). `LiveReadClient` takes the token as a string and keeps it; nothing
  gives it back.
- **`series/get-list`** had one answer recorded on 2026-12-09 (the names of the keys of a
  row, never the values, in docs/nomadmania-api.md), and `SeriesIndex` is typed from it.
- **Once an app is built:** `python3 swift/Tools/check-graph.py --binary <the app's
  executable>` for the other half of "no write path string is in either binary".

Exit:
- zero pending in the read request fixtures and the geo and resolver fixtures;
- `whoami`, `export` and `state` agree with Python on the owner's account, compared by the
  owner on their Mac;
- neither app target links `WanderWriteKit`, checked by a target-graph assertion, and no
  write path string (`add-visit`, `new-trip`, `my_series`, …) is in either binary;
- screenshots of every screen on iPhone Pro, Pro Max, the Duo folded and unfolded, and
  iPad, portrait and landscape, with nothing clipped, overlapping or letterboxed;
- two weeks on the owner's phone without a crash.

### Phase 2a: island field trial (next on the Mac)

**Local checks first.** The `Wanderfill` scheme includes `WanderfillTests` and
`WanderfillUITests`. Generate the project in `apple/App`, select **iPhone 18 Pro under
iOS Simulators in Xcode's toolbar destination picker**, then use Product → Test
(Cmd-U). A connected physical iPhone requires a development
team for all three targets, and the UI location-injection tests skip there. A terminal
run's `-destination` does not change the destination selected in Xcode. From `apple/App`:

```sh
xcodegen generate
xcodebuild test -project Wanderfill.xcodeproj -scheme Wanderfill \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  -parallel-testing-enabled NO -resultBundlePath /tmp/wanderfill-nearby.xcresult
```

Use an installed simulator name and a new result-bundle path for each run. Leave signing
enabled: the existing hosted Keychain tests need the app's entitlements, even on a
simulator. The UI tests supply `-nearbyProbe` themselves, reset only the simulator app's
location permission, and inject synthetic locations through `XCUIDevice.location`.
They skip on physical devices and clear simulated location afterwards. No account or
destination file is needed. To run just this feature, add
`-only-testing:WanderfillTests/NearbyProbeGateTests`,
`-only-testing:WanderfillTests/ProbeLocationTests`,
`-only-testing:WanderfillTests/ProbeNotificationsTests` and
`-only-testing:WanderfillUITests` to the command.

The gate tests cover the exact 50 m arming / 20 m arrival boundaries, one notification
per transition, and repeated nearby fixes. The
location tests use an injected manager and clock to cover permission requests, denial
and restriction, start/stop, the 20 m accuracy and 15 s freshness limits, an anchor fix
that ages before the tap, invalid departures and returns, batched/empty callbacks, GPS
errors and recovery, resetting the anchor while armed, and background updates starting
only after an explicit anchor and ending on Stop. Notification tests cover permission
denial/revocation, alert/sound settings, message contents and delivery failures.
The screen tests deny then
grant permission, walk out and back twice (counts 0 → 1 → 2), linger on both sides of
20 m without rearming, rotate, and reset the anchor. A background walk checks actual
SpringBoard notification banners for the test message, arming and arrival, then checks
that Stop ends the session. They attach simulator screenshots to the result bundle.
Real GPS drift, delivery timing, battery use and locked-screen behaviour remain device
checks.

**Initial foreground-probe results (m5x, 2026-12-10, Xcode 27.2):** the Swift core's 211 tests passed.
The full app suite on the iPhone 18 Pro simulator (iOS 27.2) passed all 36 tests,
including the nine probe unit tests and two UI tests; parameterized cases give 56
individual runs. An initial unsigned run failed only the existing Keychain tests with
missing-entitlement error `-34018`; rerunning with normal simulator signing passed.
Xcode's own Test action was also verified: after changing its toolbar destination from
the connected phone to iPhone 18 Pro Simulator, all 36 tests passed. The phone selection
had failed immediately with missing-development-team errors, before running any test.
Both UI scenarios then passed on the iPhone 17e, iPad mini (A20 Pro) and iPhone Duo
simulators, also iOS 27.2: six further test runs, no failures or skips. Portrait and
landscape captures on the 17e and iPad, and the Duo's folded layout (which stays upright
when landscape is requested), were inspected with no clipped probe text or controls.
No fold/unfold transition was simulated. The screenshots show count 2 after two walks
and count 0 after an anchor reset. They are attached to
`/tmp/wanderfill-nearby-matrix-run2.xcresult`; the full app run is
`/tmp/wanderfill-nearby-iphone-signed.xcresult` on this Mac.
The Release simulator build passed for arm64 and x86_64; its binary contains none of
the probe's launch-argument, screen-title or type-name strings. The read-kit dependency
and write-path checks passed for the Debug app executable, its debug dylib, and the
Release executable. This is local simulation evidence, not a completed outdoor trial.

**App icon (2026-12-10).** `Wanderfill/Assets.xcassets/AppIcon.appiconset` contains an
opaque 1024×1024 rendering of the existing `site/brand/app-icon.svg`; the app target
selects it with `ASSETCATALOG_COMPILER_APPICON_NAME`. To regenerate it from the root:

```sh
rsvg-convert -w 1024 -h 1024 \
  -o apple/App/Wanderfill/Assets.xcassets/AppIcon.appiconset/AppIcon.png \
  site/brand/app-icon.svg
```

The signed Debug build with this icon was
installed over the existing app on the owner's Duo; no uninstall or data reset was
needed. Device launch requires the phone to be unlocked.

**Device session with notifications.** A Debug launch argument, `-nearbyProbe`, opens a
GPS test. On the Mac, in `apple/App`, run `xcodegen generate`, open
`Wanderfill.xcodeproj`, select the Wanderfill scheme, signing team and connected iPhone.
Add the argument under Edit Scheme → Run → Arguments Passed On Launch and run.
Allow precise location and tap “Enable notifications” → Allow. Use “Send test
notification” to verify a banner before walking. Outdoors, wait for a fix and tap
“Use my position as test point”. You may now lock the screen or use another app.
Walk at least 50 m away: expect “Test point armed”. Return within 20 m: expect
“Test point nearby” and count 1. Stay nearby: the count remains one. Repeat the walk:
expect two. Tap “Stop test” when finished. Do not force-quit the app during a walk;
the test point is in memory and does not survive a relaunch. Record the device, iOS
version, accuracy and counts. Remove the launch argument to reopen the ordinary map.
This test takes no account or destination file. Location and notification failures
are visible on the screen.

Only Debug declares the `location` background mode. Setting a test point starts an
explicit session with `allowsBackgroundLocationUpdates`, the location indicator and
automatic pausing disabled; Stop ends it. This uses When In Use authorization, following
[Apple's background-location guidance](https://developer.apple.com/documentation/corelocation/cllocationmanager/allowsbackgroundlocationupdates).
Local notifications contain no coordinates or account data. Foreground banners are
presented by the notification delegate; background banners are delivered by iOS.

**Notification-build results (m5x, 2026-12-10):** all 45 app tests passed on iPhone
18 Pro Simulator, including 17 probe unit tests and three UI tests (65 runs including
parameterized cases). The background UI test observed both arming and arrival banners
on two simulated walks, checked counts 1 and 2, and verified Stop. Foreground test
notifications also appeared. Screenshots were inspected. Results:
`/tmp/wanderfill-notifications-second.xcresult`. The Release simulator build passed;
it has no location background mode or probe strings. Dependency/write-path checks
passed for the device Debug executable and debug dylib and the Release executable.
The signed Debug notification build was installed over the existing Duo app and
launched with `-nearbyProbe`. The owner subsequently reported that the walk worked.

**KML trips on the development app (2026-12-10).** Debug builds now have a Trips tab
beside Map and From photos, with a route symbol; wide windows include it in the sidebar.
The selected tab is remembered, and `-ride` opens Trips initially. The floating Ride
button was removed at the owner's request. It reads `Documents/ride.kml`
or previews a KML selected through Files before saving it. Point names and notes,
LineStrings and polygon rings (including holes) remain local. NomadMania series/item
IDs in the supplied descriptions become stable place IDs; other points get a content
hash. The supplied stop numbers group co-located series objects without dropping any
place. Area/event labels stay visible but do not trigger proximity alerts. Unsupported
geometry is reported, malformed coordinates and duplicate IDs refuse the import, and
no XML links or external entities are fetched.

The ride map draws the saved route as a dashed sketch, park outlines and numbered pins.
The list preserves the imported order; tapping a pin or row opens the original access
notes and an optional Open in Maps action. These are object coordinates, not verified
entrances or parking. Access notes are labelled as imported, not revalidated. The map
does not provide turn-by-turn directions. Done/Later/To go and the alert history are
saved in `Documents/ride-state.json`, never in a profile, review or evidence file.
Reimport keeps progress for matching stop IDs. To go explicitly enables another alert.

The owner can split the stops between two outings using Today/Tomorrow/All. These
labels refer to two fixed stored dates; after midnight the second date becomes Today,
without moving any assigned stop. Existing progress files migrate without losing Done,
Later, radius or alert history. Initially, unassigned stops belong to the first day;
the owner chooses which to move using the stop's day picker or Move unfinished to
Tomorrow. That action keeps Done stops on their original day and makes deferred stops
available on the second day. Moving a stop permits another alert there. The day's pins
and list are filtered together, while the dashed line remains the full imported route
and is labelled accordingly. No day-specific route is invented.

Start trip begins foreground-started background GPS for the selected day. All is a
planning view and cannot start tracking; day assignments are locked while a trip is
running. Valid fixes (at most 20 m reported
error and 15 s old) alert once per pending stop, at the chosen 20/50/100/200 m radius
(100 m initially). Stops assigned to the other day are muted. Simultaneous nearby stops share one notification. Done, Later and
area/event labels are muted. Stop ends GPS; relaunch preserves progress but requires
Start trip again. The separate 20/50 m departure/return probe is still available.

For this field trial, a detailed island Protomaps extract (20261207, z0–15, about 1 MB)
was verified with `pmtiles verify` and copied to `Documents/ride-map.pmtiles` beside the
owner's KML. The file and itinerary are not in the repository. The style uses only local
sources, with no online font or sprite dependency; roads, buildings, land/water, route,
park geometry and pins can render offline. Without that extract it falls back to the
coarse bundled world map and explicitly says the detailed map is missing. A KML import
does not download a new map region. To prepare another map, extract its actual bounds
using the [Protomaps CLI](https://docs.protomaps.com/pmtiles/cli), verify it, and copy it
to that path with `devicectl device copy to --domain-type appDataContainer
--domain-identifier com.faeton.wanderfill`. Do not uninstall the app.

Validation: the actual supplied KML parsed as 24 places, 18 stops (three reference
groups), one route and 11 polygons, with no unsupported geometry. All 51 hosted app
unit tests passed, including nine new import/progress/alert tests. The new UI scenario
passed on iPhone 18 Pro: a real background notification with simulated GPS, Done saved
across relaunch, stopped GPS after relaunch, Explore/Ride switching and rotation.
Artifacts: `/tmp/wanderfill-ride-tests.xcresult`, `/tmp/wanderfill-ride-ui.xcresult`.
The same ride UI scenario passed on iPhone Duo Simulator
(`/tmp/wanderfill-ride-duo-ui.xcresult`). A visual check of the actual imported island
map caught and fixed initial fitting before layout; the map now fits its stop bounds
after receiving its real size. Wide windows place the map beside the list.
The device build and read-only dependency/write-path checks passed. The KML and map
were copied into the existing Duo container and the ride screen launched. No GPS
proximity sets a Done flag automatically, and none of this establishes a past visit.
The Release simulator build also passed; the ride and probe are excluded from its
binary. The corrected initial island view and the Duo test layout were inspected.

The two-day/tab update passed all 55 hosted unit tests, including legacy-state
migration, day-specific alerts, fixed assignments across midnight and moving unfinished
stops. The two UI scenarios passed on iPhone 18 Pro and Duo: background alerts, progress
after relaunch, moving a stop to tomorrow, preserving it after relaunch, and switching
Map / From photos / Trips. Duo's native side tab bar exposes its buttons directly to
accessibility rather than as a TabBar container; tests use their labels. The compact
trip summary keeps the first stop above the Start/Stop controls. Duo screenshots were
inspected. Results: `/tmp/wanderfill-trip-days-tests.xcresult` (unit results),
`/tmp/wanderfill-trip-tabs-ui2.xcresult` (iPhone UI results),
`/tmp/wanderfill-trip-tabs-duo-final.xcresult` (Duo UI results). The updated Debug build
was installed on Duo and launched into Trips; its imported files and progress remain
in the same container. Release still excludes the trip/probe feature, and the read-only
dependency/write-path checks pass.

**2026-12-11, after the first field day.** The owner walked and drove a day of the
trial with the build above on the Duo: stops were marked Done by hand through the day,
alerts arrived for some stops and not for others, and with no log on the phone the
reason for a missing alert could not be told afterwards. Measured against the drawn
route, most of the day's remaining pins sat farther from the road than the 100 m
radius, some by several hundred metres. The work below answers that day. It was built
in parallel lanes, each in a git worktree and on a simulator of its own
(`apple/Tools/sim-test.sh <label> <UDID>` gives each run its own build folder), merged
one at a time into `faeton/swift`, and reviewed by Codex and Grok, whose findings are
fixed unless listed as open.

- **Parts.** The trip screen is `RideModel` with its saved state (`RideState.swift`),
  alert rules (`RideAlertGate.swift`) and events (`RideEvents.swift`) each in a file,
  and views in parts (`RideMapPane`, `RideStopsList`, `RideControls`, `RideStopDetail`,
  `RideImportPreview`). A feature keeps its own data in a file of its own beside
  `ride-state.json`.
- **Alerts a silent phone is hard to walk past.** Trip alerts are time-sensitive (a
  Debug entitlement, in `Debug.entitlements`; critical alerts need an entitlement we do
  not have, and no app can sound through the ringer switch). The team's wildcard
  profile does not carry that entitlement: a device build needs an Apple account signed
  in to Xcode, which then makes a profile for the app's own id, or it is signed without
  the entitlement (`CODE_SIGN_ENTITLEMENTS=<an empty entitlements file>` on the
  `xcodebuild` line), and the alert options then say that a Focus may hold the alerts.
  A To go stop of the active
  day can give three alerts, each once: **approach** at the chosen radius (20 to 500 m),
  **arrival** within a third of it (at least 20 m) when the approach came from farther,
  and **leaving** once the stop has been beyond radius + max(40 m, radius / 4) for 20 s
  after a fix within the radius in this session. A single stop's alert offers Done and
  Later, which work from the lock screen without unlocking and go through the same
  `setProgress` as a tap in the app; several stops share one alert with no actions.
  The follow-ups' history and switches are in `ride-alerts.json`.
- **Rough fixes.** A fix worse than 20 m is still never shown as the position and never
  gives an arrival or a leaving alert. It gives the approach alert when the stop is
  within the radius whatever the fix's error (distance + error <= radius), and it
  restarts the wait for Leaving unless the stop is beyond the leaving distance whatever
  the error. A fix rougher than 250 m says nothing at all. Every fix of a batch is taken
  in order. No alert, on any fix, sets Done.
- **Trip log.** `ride-log.jsonl` (schema at the top of `RideLog.swift`, rotated at
  5 MB): each trip's start and stop, the plan, battery, background time, a sample of
  accepted fixes, runs of rejected fixes, every alert of each kind, answers given on an
  alert, the owner's taps with the distance at the time, and each stop's closest
  accepted fix. The Trip log section summarises today and gives, for each stop marked
  Done with no alert, one reason from the log or says the log does not say.
  `apple/Tools/ride-log.py` prints the same summary on the Mac and turns the fixes into
  waypoints for `xcrun simctl location … start -`. The log holds the phone's GPS
  positions; it leaves the phone only through the owner's Share log, which says so.
- **Replan.** A revised KML from Files or pasted opens a preview built from
  `RidePlanDiff`: new, changed (renamed, pin moved 5 m or more, notes, reordered,
  regrouped, day), gone and unchanged, with the day and the progress each stop will
  have after Save. State follows stable IDs; a regrouped stop takes its sources' Done
  or Later and alert history only when they agree and it has no new place. A placemark
  may say `день 1|2` / `day 1|2`, and `place id: <id>` to keep a place's identity. The
  save is three atomic writes (a state both plans read correctly, the KML, the final
  state), so an interrupted save loses no progress. "Share trip status" gives an agent
  a JSON of stop IDs, names, pins, days and Done/Later, with no position and no log.
- **Approach and nearby.** A stop's detail shows the distance and direction from the
  trip's own fix, an arrow only from a true compass heading with the phone upright, the
  fix's error and age, and inside the GPS error only "within ±N m". The stops list
  shows series objects that are not stops (around the fix while a trip runs, along the
  drawn route while stopped) and how many stops the route reaches at 50 m to 1 km.
  Nothing there alerts, marks or adds a stop.
- **Proof.** Pictures are attached to a place with the system picker (no library
  permission, no in-app camera), each shown with the facts its own file carries; with
  the owner's tick "I did what the notes ask", tied to the notes it was given against,
  the stop shows "Proof ready · on this phone only". Proof and Done never touch each
  other, and neither is a visit.
- **Photo layer and sources.** See the phase 3 progress below.
- **Watch.** `apple/Watch` is a project of its own, not part of the phone app: a
  watchOS radar of the day's pending stops by bearing and distance, north-up when there
  is no heading and saying so, dim on an old or rough fix and empty after two minutes
  without one, with one wrist tap per pending stop. It never changes progress. The
  phone's half (`PhoneSide/`, `Shared/`) is written and tested but not wired into the
  app. Stops crossed between paired simulators. Haptics, compass, battery and wrist-down
  behaviour are device checks. With the wrist down the first version relies on iOS
  mirroring the phone's alerts to the watch; the watch's own background location is an
  owner decision (battery).
- **Layout in the three shapes.** The Trips tab follows 11.7 and splits by
  `LayoutClass`. Compact (the 18 Pro, the folded Duo): the map above the list, a stop's
  detail in a sheet. Medium and wide (the unfolded Duo, an iPad): the map at full
  height, with the list, the controls and the open stop's detail in a trailing column
  of `detailColumnWidth`. Where the system takes a side of the screen
  (`ChromePlacement.bottomTrailing`, the folded Duo), a sheet's Close sits in that
  side's empty lower part through `CornerControl`, because iOS 27 drops a sheet's
  navigation bar once the sheet is scrolled at the large detent; for the same reason
  the import preview there keeps Save and Cancel in a bar under its list. In the wide
  column a stop's detail has a Close of its own on the trailing side: the tab bar
  floats over the column's leading corner, where the system's Back is. The bar under the list
  holds one primary action (Start, or Stop, which asks first), the alert distance, a
  test alert and the alert options; at accessibility text sizes it keeps only Start or
  Stop and the alert settings become a section of the list. The map fits the day's
  stops clear of the floating controls, and a fold keeps the camera, the list position,
  the day and the open stop. On a day with no stops left, the tab says how many
  unfinished stops sit on another day and offers to move them; it never moves them
  itself. With a made-up trip of 18 stops the list shows three rows on the 18 Pro and
  two on the folded Duo before scrolling (one and none before this work), and four in
  the unfolded Duo's column.
- **Posture harness.** Nothing on the command line unfolds the Duo simulator, so the
  unfolded shape is checked in a Debug-only harness (`-posture pro|duoFolded|duoUnfolded`
  on an iPad simulator; `Posture.swift`): the real root view in a window with the
  measured frame, safe-area insets, size classes and phone idiom. It is calibrated
  against the native 18 Pro and the native folded Duo. It does not reproduce the system
  moving the tab bar and the navigation bar's trailing button into the folded Duo's
  side column, so its folded shape shows about one row fewer than the real one.
  `RideLayoutUITests` runs every screen in each shape, at default and accessibility
  sizes, with the accessibility audit; the issues it accepts are named with their
  reason in `RideUI.accepted`. Dark appearance is not verified: setting it from a UI
  test has no effect on these simulators. The fold on real hardware is a device check.
- **Checked on 2026-12-11, on simulators only.** iPhone 18 Pro: the whole suite, all
  unit tests and 35 UI tests, none failing (the fold test runs only in the harness).
  The folded Duo, native: the same suite, with one failure, the probe's test named under
  Open below. The three shapes in the harness: all 15 layout tests. `swift test` in
  `swift/` and `check-graph.py`, also with `--binary` on the signed Debug device build
  and a Release build; Release holds no trip, probe or harness string. The owner's own
  trip and saved state, copied from the phone and kept out of the repo, were opened in
  the three shapes. Not checked: anything on a phone, a real fold, dark appearance, a
  drive.
- **Simulators.** A freshly made simulator downloads 1.5 to 3 GB of system assets on
  first boot. Reuse or clone a settled one; do not create one per lane.

Open after the reviews: a trip still running at midnight keeps the day it started
with; the KML reader rejects `lon, lat` written with a space after the comma; proof
thumbnails of places that left the plan are never removed; the watch and the phone
each keep their own once-per-stop memory, so a stop could tap twice; a batch of fixes
that passes through the radius and the arrival distance at once gives the approach
alert and not the arrival one; an alert already being sent when the trip is stopped,
or its stop marked, is still delivered, and a To go tapped in that moment can leave
the stop muted; a fold after a stop's detail was closed opens the list on that stop
and not where it was scrolled to since; a fold keeps the map's centre and zoom, not
its rotation or tilt; the probe's background-walk UI test stops at the Home press on
the Duo simulator (it was never run there before; the trip's own background alert
tests pass on it).

**Next build for the road**, in this order:

1. Import the owner's whole island list and the agent's ordered days. Show a
   preview, unresolved points, guide requirements and places saved for tomorrow.
   Keep stable IDs, local progress and attached photos across a revised import.
2. “Start trip” opens today's stops on MapLibre. Include unscheduled nearby
   places; mute deferred and completed stops. Drive to the parking or entrance,
   then walk to the object. Show coordinate precision, compass and visit conditions.
   Cache the day's data. Show park boundaries, paths and sourced access restrictions
   where available, including the date of closure reports.
3. Move the proximity test's local notifications into an explicit trip session.
   On the phone check a pass beside an unplanned stop while another navigator is
   open and while locked. Record whether the signal precedes the turn, duplicate
   alerts, GPS loss and battery use. Simulator checks alone cannot pass this gate.
4. Take or attach a photo, confirm the object's conditions and show “proof ready”
   locally. Relaunch offline and check the photo and tomorrow's remaining stops.
   Sketches and GPS proximity never create profile visits (§11.6).
5. Replan from the current stops through paste/file first. Preview an agent's
   changes before merging them. Trial a direct agent connection and Ferrostar
   with a routing provider after the end-to-end drive.

Exit when the owner completes the import → alert → approach → proof → resume
sequence on the connected phone. The Debug probe is the first test in this phase.

### Phase 3: sources, grading and reviews

Work:
- Track files; `PhotosLibrarySource` on the Mac; `PhotoKitSource` as measured; the Mac's
  `export-photos` and the iPhone's import of it.
- Grade, evidence grading, runs, holds, flight days, boundaries, series candidates and
  marks, the glasses checks.
- CLI: `trips review`, `ask` and `answer`, and `series review`, `ask`, `answer` and
  `named`, writing the same lists, pages and answers files. `evidence` comes in this phase,
  since AGENTS.md runs it before a trips review.
- The review cards in both apps.
- Answers from the apps are planned and applied by the Python CLI during this phase.

Exit:
- zero pending in the fixtures for grade, trips, review, trip_list, ask, evidence grading
  and sources;
- with frozen inputs, Swift lists byte-identical to Python's;
- on the owner's Mac, with the SQLite source and the same windows the owner picks, the list
  digests match Python's. The phone isn't compared: its source differs by design;
- the node DOM harnesses pass on HTML written by Swift;
- one real review answered on the phone from its own photos (`ownModel`, with the models
  declared by the owner). During this phase it is planned by the Python CLI, and the
  phone's answers file has to be read by Python without error.

Progress (2026-12-09, on dev, Linux): the first of the core, so that the Mac can write
`PhotoKitSource` and the SQLite reader against it.
- **The source types** (section 9.1): `PhotoSource`, `PhotoWindow`, `PhotoAsset`,
  `PhotoPoint`, `DatedPhoto`, `SourceDescription`, `Coverage`, `Origin`,
  `OriginResolution`, `ClockResolution`, `PhotoSourceError`, and `DayPoint` and `Track`
  for the day-by-day tracks. `PhotoAsset(id:utcSeconds:zone:lat:lon:importer:captured:...)`
  makes one as `PhotosAppSource.assets` does, both clocks and the origin included;
  `PhotoPoint.aggregate` is for a source with no query of its own to group by day and
  rounded coordinate (the Photos database rounds in SQL, which is not quite `round(x, 3)`,
  so its points come from its query). `Tests/WanderReviewTests` holds a source that
  answers from memory, written against the public API only.
- **`grade.py`** is `Grade` (`grade`, `looksAirborne`, `km`), with Python's reasons word
  for word.
- **Recorded and replayed:** `tests/conformance_review.py` records phase 3, so far one
  kind, `review_fn`: 299 calls of `grade`, 302 of `looks_airborne`, and the helpers `km`,
  `_decimals`, `zone_fits` and `origin_of` (1,630 fixtures then). All pass in Swift, floats
  exactly on Linux. `tests/test_grade.py` is new in the Python suite: `grade.py` had six
  tests, all incidents, and `zone_fits` and `origin_of` only what the trips tests
  happened to pass through them. The helpers' inputs are named for the tests that are
  about them and for no others, so that a trips test does not count as reached in Swift
  for having passed a photo's clock through `zone_fits`.
- One deliberate difference: `_decimals` of a coordinate that is not finite is 0 in
  Swift, where Python's `Decimal` arithmetic raises. No input reaches it: two equal
  infinite coordinates in a row.
- **`Visit` moved to WanderModel.** `plan/trips.py` compares a stay with the visits that
  are there, and WanderReview may not depend on WanderRead (section 4.2), so the type
  lives in the model now; WanderRead still names it `Visit`, and nothing that used it
  changes.
- **The track files** (`sources/files.py`, `normalize.py`; 2026-12-09, later the same day):
  `TrackFiles.load` and `loadEvery` over a file's bytes and its name, with Python's `csv`
  reader (`PythonCSV`), `_as_date` as CPython 3.13.5 parses each spelling (`TrackDates`),
  GPX through Foundation's `XMLParser` (`XMLTree`), GeoJSON over our own JSON reader, and
  `PlaceNames.fold` and `components`. Recorded: 582 files (`track_file`: `load` 335,
  `load_every` 247, 182 of them refusals) and, in `review_fn`, 2,393 dates, 84 folds and
  18 splits; `tests/test_tracks.py` is new. Every refusal has Python's exception type,
  and its words too, except for XML that does not parse. `review_fn` is 4,739 fixtures:
  a test that is about a function now has all its calls recorded, past the limit of 400
  for each function, which had been dropping the later calls of `tests/test_grade.py`.
- Where the track reader differs from Python, deliberately:
  - `XMLParser` on Linux ends the process on a processing instruction with no data, on a
    DOCTYPE with `ATTLIST` or `NOTATION`, and on a name that is not UTF-8, and drops
    references to declared entities. So the reader decodes the file itself and refuses a
    DOCTYPE with an internal subset, a processing instruction with no data, and any
    encoding but UTF-8, UTF-16, ISO-8859-1 and ASCII, where Python reads all of them. A
    comment that holds such text is refused too. An unknown encoding name is a
    `ParseError`; Python raises `LookupError` or `ValueError`.
  - coordinates nested deeper than 900 are a `RecursionError` in `loadEvery`; Python's own
    limit moves with the caller's stack;
  - a day of 64 or more GPX fixes with a `nan` among them may get another middle fix
    (the sort's known gap, phase 1);
  - `fold` uses Foundation's decomposition, whose Unicode tables may be newer than
    Python's 15.1.
  - The Mac's `XMLParser` is other code, and the macOS job is what holds it to the
    fixtures. It found one difference at once (2026-12-09): a name whose prefix nothing
    declares (`<g:gpx/>`) is read on a Mac without a word, where expat and libxml2 on
    Linux refuse the document. The reader follows the prefixes itself now, under
    whichever parser.
- **A file cannot end the process** (found by the macOS job on 2026-12-09, as a bus
  error; Linux saw nothing). A thread that is not the main one has half a megabyte of
  stack on a Mac or a phone, and eight megabytes on Linux. A GeoJSON file nested three
  thousand deep overran the half megabyte twice: in the walk of its coordinates, which
  called itself for each level and is a loop now, and in Swift letting go of the value,
  which calls itself for each level whatever we write. So `TrackFiles` reads a file on a
  thread of its own with sixteen megabytes (`DeepStack`, in WanderModel), and a test
  reads such files from a thread as small as a Mac's. Running the suite under
  `ulimit -s 512` shows the same on Linux. The other readers do the same since
  2026-12-10: a plan (`WirePlan.load`), a list or answers file (`Manifest.jsonOf`), the
  coordinate cache (`CoordMap.load`, `params`), the read cache's files (and its writer,
  which calls itself for each level), and every answer of the server
  (`ReadTransport.decoded`, where the token is taken out by a walk of the whole value).
  Each crashed on a half-megabyte thread at three and nine thousand levels before
  (`DeepFileTests`, `DeepCoordMapTests`, `DeepReplyTests`). The parser itself never did:
  it keeps its own stack, and refuses the 9,999th level as Python does. **Still open:**
  a deep value a reader keeps and hands back (a plan's `basis`, a list, a reply's
  `data`, a cached visit row) is let go of, and walked by `==`, the writer or a hash, on
  whatever thread holds it. Whoever keeps one does that on `DeepStack` too, or an app runs
  its command on it.
- Found in `files.py` on the way and ported as they are; whether any is fixed in Python
  first is the owner's call (R1): `load` of a bare list of features raises
  `AttributeError` where `load_every` reads it; a feature with `"name": null` is the
  place `"None"`; `load` takes a coordinate given as text or as `true`; nothing checks
  that a coordinate is finite or on the map; a decimal comma without quotes shifts the
  columns and counts nothing as skipped; one huge number or one deep nesting stops the
  whole file; `_as_date` reads only the first ten characters once they are a date, so
  `2024-05-01T99:99:99` is the first of May.
- **Python's `series_tick_counts`** (the Mac's commit of 2026-12-09) is replayed too:
  `Reads.seriesTickCountsByID()` reads it strictly in Python's words. The typed
  `seriesTickCounts()` an app is handed says the same refusals in other words; one of
  the two should give way.
- **Evidence grading** (2026-12-10): `evidence.py` whole but `--copy` and the command,
  in `WanderReview/Evidence.swift` and `EvidenceRender.swift`: the rules, the grade, the
  exhibits, the projection, and the dossier's Markdown, JSON and AppleScript to the byte.
  Recorded as the kind `evidence` (223): the grade, the diameter and the exhibit choice
  with their inputs, and the three renderings of every dossier a test renders. Which
  originals are on the disk is recorded, not looked for again. A test was added to
  `tests/test_evidence.py` that reaches each part of the Markdown no other test did.
  Python's `evidence.Shot` is `EvidenceShot` in Swift, for `Shot` is the review's.
- **The photo grading of the reviews** (2026-12-10): the first part of `plan/review.py`,
  in `WanderReview/Shots.swift`: spans and `load_spans`, `grade_shots`, `grade_by_origin`,
  the glasses held against the camera, `carry_frozen`, `left_out`. Recorded as
  `review_shots` (390), `load_spans`' refusals word for word. A UTC time with a zone is
  recorded as the same instant without one.
- **The series candidates** (2026-12-10): `plan/review.py` from `harvest` to `recall`, in
  `WanderReview/SeriesCandidates.swift`: the harvest around the photos (through a
  `SeriesTileSource`, which `TileReader` is; a tile in `failed` is counted), `_Near`, the
  proof rule, the candidates with `thin`, `conflict`, `one spot` and `fast` and `_rank`'s
  order, the ticked ids read as Python's `int()`, `count_skipped` and `recall`. Recorded
  as `series_candidates` (209); `harvest` with what its reader answered for each tile it
  asked, replayed against those answers, the tiles asked for compared too.
- **The trips** (2026-12-10): `plan/trips.py` whole, in `WanderReview/Trips.swift`:
  `place` and the eight points around, `observe`, the glasses by region, `find_runs` with
  the flight days and the days of jump, the index, judging against the visits (`there`,
  `overlap`, `undated`, `continuation`, the halves, the own reasons and the flags, home),
  `boundaries`, `group` with `_check`'s refusals, `stretches`, `in_focus`, `sweep`,
  `regions_to_read`. Recorded as `trips` (1,450): `place` with every answer its resolver
  gave (found again by the nearest point, for the eight around come from libm), the rest
  with their whole input. A test about trips keeps four inputs of each function and any
  other test adds up to a hundred, and an input over 20,000 characters is not kept: the
  generated tests of `test_trips.py` made 43,000 inputs and 290 MB without it. Two
  deliberate faults in the port failed 95 and 8 cases. The parity report went to 276.
- The dossier's `generated` is the time of the recording, so the recorder writes one fixed
  time in its place: CI records again and failed on `77d0878` over that alone.
- **The series list and its plan** (2026-12-10): `plan/review.py` from `FORMAT = 1` to the
  end, in `WanderReview/SeriesList.swift` and `SeriesPlan.swift`: `Manifest` (made, put in
  its one form, hashed, written, loaded, every refusal in Python's words), its page
  (`render_page`, byte for byte), the answers and the replies (`read_answers_said`,
  `said_problem` in `Said.swift`), `_photo_proof` and the plans of `plan_for_series` and
  `plan_for_named`. What those two ask the server (the account, the series as
  `read_series` gives it, the snapshot) comes through `SeriesPlanReads`; `read_series`
  itself, which reads the reply, is not ported yet. `plan/manifest.py`'s checks are in
  `WanderModel/Plan/Manifest.swift` for the trips list too; the two pages are
  `PageTemplate`, written from the package's files by `Tools/embed-pages.py` and compared
  with them by a test. Python's `int()` and `float()` of text, `round(x, n)`, `.2f` and
  `g` are in `Python/PyParse.swift`. Recorded as `series_list` (667): `make`, `load`,
  `page` (by its SHA-256), `answers`, `plan_series` and `plan_named` with what the client
  answered; a list over 100,000 characters is not kept. Two deliberate faults failed 1 and
  33 cases. The parity report went to 208.
- **The trip list** (2026-12-10): `plan/trip_list.py` whole, in `WanderReview/TripList.swift`:
  the list made from its fields with every check of `__post_init__` and `load` in Python's
  words, `build_list` (with `visits_rows` and `trips_rows`), the hash, the file's bytes,
  the page's data, `words_problem`, `said_problem`, `left_out`, `in_view` and the answers
  read with every refusal. Recorded as `trip_list` (761): a list is given as the bytes it
  was written in, its `created` fixed in the recording, for it is the time the test ran
  and is not hashed; the page as the data between the halves of the template, which the
  recorder checks are `trips_page.html` as it is. The first replay differed in one case:
  a region name with half a surrogate pair, which the test had turned into text before
  Swift saw it.
- **CI and the recording** (2026-12-10): CI records again and refuses fixtures that are
  not the committed ones. It failed on `series_candidates` with a difference this machine
  does not make, under any hash seed and with CI's own extras; on failure it now prints
  the diff and uploads what it recorded, to find out which inputs differ (a float of a
  test made with the C library's `cos` is the suspect).
- **Ask and answer** (2026-12-10): `plan/trip_ask.py` and `plan/series_ask.py`, in
  `WanderReview/Ask.swift`: the questions of each list, what an answer still lacks, the
  owner's replies recorded into the answers file under a lock beside it and read back
  before it replaces the file, `pairs` and `days_of`. Recorded as `ask` (79), a record as
  the answers it returns and the file it leaves.
- **What CI recorded differently** (2026-12-10): the artifact showed it. A test of
  `test_review.py` numbered objects by iterating `SKIP_SERIES`, a frozenset, whose order
  on CI is not this machine's; it iterates the set sorted now. Nothing in `src/` changed.
- **The `evidence` command** (2026-12-10): `cmd_evidence` and `_resolve_coords` in
  `WanderCLI/Evidence.swift` (the one file that may make the read cache, which a test of R7 checks), the flags as Python's, with the read cache (R7: one of the
  three commands that may have it), the coordinate cache where Python keeps it, the tiles,
  the small regions, `--check-dates`, `--documents`, `--copy` and the three files. The
  library is read through a `PhotoSource`; this build has none, so `evidence` refuses with
  "needs the Mac's reader" until the Mac's `PhotosLibrarySource` goes into
  `PhotoLibraries.open`. Tested end to end against a scripted server, a library of four
  photos and a map of one box; Python has one test of the command, which needs the
  Photos database. Two things found: a visit dated the wrong way round is a window that
  holds no day in Python, so the windows are `VisitWindow` and not `ClosedRange`; and
  **Python reads the claimed regions leniently here** (`visited_region_ids()`), so a reply
  without its `ids` list makes a dossier in which nothing is claimed. Ported as it is;
  whether `evidence` reads them strictly, as `export` does since 2026-12-09, is the
  owner's call (R1).
- **The page harnesses on Swift's pages** (2026-12-10): every run of
  `tests/trips_page_dom.js` and `tests/review_page_dom.js` by the Python suite goes through
  `tests/page_dom.py`, where the recorder keeps the list the page was rendered from (its
  `created` the fixed instant), the body and what node printed, as `page_dom` (183: 102 of
  the trips page, 81 of the series page, from 113 tests, at most 3 a test). A run is kept
  only if node prints the same on the page Python renders from the recorded list.
  `PageDOMConformanceTests` renders each page in Swift from that list and runs the same
  harness on it with node from PATH: stdout and exit status are Python's in all 183. No
  node fails the test, unless `WANDERFILL_SKIP_NODE=1` off CI; CI sets up node 24.11.0 in
  all three jobs.
- **Still to do on dev for phase 3:** nothing. What is left of the phase is the Mac's:
  `PhotosLibrarySource` and `PhotoKitSource` (and `evidence` through them), the review
  cards, and the runs on the owner's account.
  `Track.places()` waited for the series candidates, which are now there.

Progress (2026-12-11, on the Mac):
- **`PhotosLibrarySource`** (`swift/Sources/WanderPhotosLibrary`, a target only the CLI
  links) ports `photos_app.py`: the database is copied aside with its `-wal` and `-shm`,
  opened read-only, and read with Python's three queries. On Linux the module builds
  empty and `PhotosLibraries.reader` returns nil, so `evidence` still says it needs the
  Mac's reader; on a Mac `evidence` reads a library through it. Recorded as
  `photos_library` (113): each reading a test made, with its database written down as
  schema and typed rows, not file bytes, rebuilt and read on both sides; replayed
  exactly on macOS. `tests/test_photos_app.py` is new, over synthetic libraries. As a
  `PhotoSource` it refuses an origin the library cannot tell (section 9.1), where
  Python's reading answers empty. `ROUND` belongs to the linked SQLite, and 3.53 and
  later round decimal halves differently from 3.49, so `points()` at such coordinates
  depends on the SQLite version. Not yet run against a real library: that comparison
  is the owner's, at the Mac.
- **`PhotoKitSource`** is in the app (`PhotoKitSource.swift`; PhotoKit only in
  `PhotoKitLibrary.swift`). It implements 9.3's measured rule: `addedWhenTaken` for a
  photo of the user's library, not a screenshot, added `0 <= d < 60 s` after its
  creation date under an `IMG_9999` camera name, else `unknown`; videos are `unknown`.
  The clock comes from `OffsetTimeOriginal`, only when `DateTimeOriginal` through it
  matches the creation date, only for `addedWhenTaken` photos, and only from originals
  already on the device: nothing is downloaded, and no zone is estimated. Each request
  for an original is answered once and cannot hang.
- **Photo layer on the Explore map**, behind a switch that asks for photo access when
  pressed: filled dots for `addedWhenTaken`, small grey ones for `unknown`, one per
  100 m, not clustered (clustered sources drew nothing on iOS 27). A dot is a point and
  marks no region. When the photos the app may read change (the access level, or a
  limited selection), the dots are dropped and read again. Shared albums and screenshots
  are counted, not drawn. Open: shared libraries (no public API tells them apart), and
  the speed of a large library on the phone.
- **Review cards** (11.3), Debug only, over made-up lists: every label comes from running
  the core's own page logic, and every press is written by the core's `record`. Merged
  into `faeton/swift` on 2026-12-17 after a Codex and a Grok review. Fixed then: the words
  the file holds are in the box after a relaunch (as on the page), the same press again
  writes no second reply, a failed save keeps a held stay's pressed quality, the decks are
  observed so the list's rows follow a press, the refusal to take back the last day no
  longer points at the command line, and `trips-long.json` is committed (`trips-*.json`
  in `.gitignore` had kept it out). Then, the same day:
  - "Clear this answer" on a stay, a boundary and a series item, and the last day left
    out or included taken back, as on the pages. The writer could not remove a field, so
    it learned that in Python first (R1): `trip_ask.record` and `series_ask.record` take
    `None` for a field, a cut or an item as a change of mind (only with `replace`). Every
    reply stays (AGENTS.md: do not remove one), the one that cleared it too, so
    `read_answers` now takes a reply naming a run, cut or item of the list with no answer
    (one not on the list is still refused), and a plan's proof quotes the split and its
    taking back both. Ported to `TripAsk.record`, `SeriesAsk.record` and both readers with
    `.null`, the fixtures recorded again;
  - the boundary after a stretch that may not be over no longer says "it is one trip" nor
    shows "Same trip" pressed: `trips_page.html` has `standingText` and `standingCut`,
    which say what `trips.py` does there (its note alone: a new trip starts while the
    stretch has no words), and the card shows the same through them;
  - a list that cannot be opened is said above the cards whatever is loaded, and the list
    of the other kind stays; a list of the same kind replaces the one before, as the page
    holds one list;
  - the review UI tests pass on the folded Duo too (its back button is under the card,
    and it stays upright when landscape is asked for).

  Still Debug only, because a few strings are the port's own and need the owner's reading,
  the Duo unfolded is not checked, the photo audit counts any id a card was ever given and
  not the open card's, `check-review-answers.py` checks that Python reads the files, not
  what they say, and a file that is no list is said only until the next file opens.

### Phase 4: the write path, trips first

Work:
- `WanderPlan` and `WanderWrite`: plans, `show`, `check`, `apply`, the journal, the lock,
  verify, exit codes. Only the `create_trip` dispatch is enabled.
- The fault tests for `create_trip` (section 8.5), and journal and lock interop with
  Python, apply and delete journals included.
- Shadow runs (section 7.4).
- Mirroring `open` entries to CloudKit, as a warning (section 8.6).
- The plan and apply screens in the iPhone app first, then the Mac app.

Exit:
- zero pending in the request fixtures of `test_quirks.py` for trips, apply and check;
- every fault and interop test for `create_trip` passes, the iPhone suspension test on a
  real device included;
- one plan applied on the iPhone and then on the Mac (or the CLI) sends nothing the second
  time;
- three shadow runs agree as section 7.4 defines it;
- the owner reads a plan built on the iPhone from its own photos (`ownModel`), Python's
  `check` passes on the same plan, the owner approves it, and the iPhone applies it, with
  verify showing no mismatch and no `unproven`.

### Phase 4b: series, then the side lists

Each kind is enabled separately, with its own fault tests and its own first approval
(rule 5):
1. `tick_series`;
2. `add_visit` and `update_visit`;
3. `mark_dare`, `mark_kye`, `mark_tcc`.

A kind that isn't enabled is refused before any request is sent.

### Phase 5: everything else

Work:
- `history`, `share`, `sweep` and `segment`;
- `delete` and `sync-header` in the CLI only, with `SyncHeaderCoordinator` and its
  settlement rule;
- the evidence, history and share screens.
- Later, if wanted: nearest unvisited, the trip sketch, Vision hints, offline packs.

Exit:
- zero pending across the fixture inventory;
- the parity report empty, except exclusions listed in this file with a reason.

### Phase 6: retiring Python

Exit, all of these:
- phases 0–5 done;
- one month of the owner using only Swift, with at least two applied plans of different
  kinds, and both verify reports clean;
- AGENTS.md and the README rewritten for the Swift commands, the install and the Keychain;
- Python tagged, moved to `legacy/`, and kept runnable for replaying incidents for at least
  one more release.

The fixtures stay as the specification after that.

---

## 14. Port map, by responsibility

| Responsibility | Python | Swift | Risk |
|---|---|---|---|
| HTTP and outcome layers | `api/transport.py` | WanderRead, WanderWrite (internal) | high |
| endpoints and quirks | `api/client.py` | WanderRead (reads), WanderWrite, WanderUndo | high |
| reporting cache | `api/cache.py` | WanderRead, its own type | medium |
| wire model, keys, fingerprint, `validate` | `plan/model.py` | WanderModel | high |
| list form and digest | `plan/manifest.py` | WanderModel | high |
| lock, journal, settlement (shared by apply and undo) | `plan/apply.py`, `cli/undo.py` | WanderWrite `WriteCoordinator` | highest |
| apply, check, verify | `plan/apply.py`, `cli/plans.py` | WanderWrite | highest |
| delete, sync-header | `cli/undo.py`, `api/client.py` | WanderUndo | highest |
| runs, holds, boundaries | `plan/trips.py` | WanderReview | high |
| trips list and page data | `plan/trip_list.py`, `trips_page.html` | WanderReview, the HTML file shared | high |
| series candidates and marks; series planner | `plan/review.py`, `review_page.html` | WanderReview; planner in WanderPlan | high |
| ask and answer (agent path) | `plan/trip_ask.py`, `series_ask.py` | WanderReview | medium |
| page answer export | the two HTML pages | unchanged HTML; Swift reads its output | medium |
| trips plan | `plan/trip_plan.py` | WanderPlan | high |
| segment and sweep (both paths) | `plan/segment.py`, `plan/trips.py`, `cli/reports.py` | WanderReview | medium |
| tiles and geometry | `geo/tiles.py` | WanderGeo | medium |
| resolver | `geo/resolve.py` | WanderGeo | high |
| grade | `grade.py` | WanderReview | medium |
| evidence | `evidence.py`, `cli/reports.py` | WanderReview, plus the apps for exhibits | medium |
| history, country groups | `history.py`, `countries.py` | WanderReview | medium |
| share: score collection, profile fields, map inputs, variants, `stats.json` | `share.py` | WanderRead (collection), WanderApple (renderer) | low |
| Photos SQLite, origin rules | `sources/photos_app.py`, `cli/photos.py` | WanderApple | high |
| tracks | `sources/files.py`, `normalize.py` | WanderReview | low |
| private file writers | `cli/common.py` | WanderModel (writers), CLI | medium |
| CLI surface | `cli/*` | WanderCLI | medium |

---

## 15. Testing and CI

- **Unit tests** per module, written with Swift Testing.
- **Conformance** (section 7) on every push, on macOS and Linux.
- **Fault tests** (section 8.5) on every push, on macOS, with a local server and real kills.
- **Interop tests** of lock and journal against the Python CLI, on every push until phase 6.
- **UI tests** (XCUITest) for R9:
  - a card opens with no chip selected;
  - swiping or pressing Next leaves the answer as it was;
  - Return on a fresh Mac card selects nothing;
  - the words field has autocorrect off;
  - apply can't be reached with a missing answer;
  - a wrong account name doesn't apply;
  - a changed plan needs a new approval.
- **Graph assertions:** the transitive dependencies of each target match section 4.2, and
  negative tests try to reach a write from `WanderReadKit`.
- **Secret echo tests** (section 8.1).
- **Parity report:** the Python scenarios not covered in Swift. The count only goes down.
- **CI:** GitHub Actions.
  - The macOS runner builds Xcode, the apps and the CLI, and runs conformance, the fault
    tests and the UI tests.
  - The Ubuntu runner builds the core and runs conformance.
  - The Python suite runs until phase 6, re-recording fixtures each time. A Python change
    that alters a fixture fails CI until the new fixture is committed.
- **Development:** the apps need Xcode, on the Mac. The Linux dev container can build and
  test the core packages.

Device suspension can't be exercised in CI. Its real-device test runs before each release
that changes the write path, and the result is recorded in the release notes.

---

## 16. Distribution and legal

**Distribution**
- **Internal TestFlight:** our own App Store Connect users. This is the path without
  external App Review, and it is the one used.
- **External TestFlight and the App Store** go through App Review. Guideline 5.2
  (third-party services) makes rejection likely without NomadMania's agreement.
- **Ad hoc builds** need device UDIDs and stop working when the certificate expires.
- **The Mac app and the CLI** are signed with Developer ID and notarised, outside the Mac
  App Store and not sandboxed. A sandboxed Mac App Store build couldn't read the Photos
  database.
- **Homebrew:** a tap may install the signed CLI. A build Homebrew compiles itself is
  unsigned, so it has no Keychain sharing (section 12).

**Branding.** Our own name and icon. The unaffiliated notice is on the first screen and in
About.

**Privacy statement.** Coordinates leave the device as map tile requests, which reveal an
area at the zoom asked for, to whoever serves the tiles: NomadMania for the overlays, and
the base map's host (OpenFreeMap, later Protomaps' API; section 10.4). The bundled z0–z6
base map sends nothing. The CLI's geocoder stage, where it is used, sends points with
`share=0`. We collect nothing, and there is no analytics.

**Asking NomadMania** for permission, or for a supported authorisation flow, is the owner's
decision.

---

## 17. Android, later

Nothing here is built for Android, and nothing closes the door:

- The core builds on Linux from phase 0 (R3), which is where the Swift SDK for Android
  starts. Whether that toolchain is mature enough is a question to check then, not
  something to assume now.
- If it isn't, the core is ported to Kotlin and tested against the same fixtures. By then
  the fixtures are the specification.
- The Android photo source reads MediaStore, and its origin comes from the folder:
  `DCIM/Camera` is the camera, while messenger, download and screenshot folders are not. It
  is measured like PhotoKit before it is trusted, and R12 applies.
- The map uses MapLibre Native for Android with the same style. The cards follow section
  11.3 and R9.
- Several devices work as on Apple (section 8.6). Only the warning about `open` entries,
  which uses CloudKit, has no Android counterpart; without it Android writes the same way.
- The `ownModel` policy carries over: EXIF from MediaStore, plus the owner's declared
  models, plus the camera folder.

---

## 18. Open decisions

These are the owner's to make. Each blocks only the phase named.

1. ~~**Base map provider** (phase 0).~~ Decided 2026-12-07: MapLibre Native; OpenFreeMap
   for TestFlight, then Protomaps (bundled z0–z6, hosted API above). Section 10.4.
2. **Distribution beyond internal TestFlight,** and whether to approach NomadMania (phase 2).
3. **App name and icon** (phase 2).
4. **Boundary answers in the app** (phase 3). Today a blank boundary is the same trip (owner,
   2026-11-26). Should the app require an explicit tap on every boundary instead? The
   reviewers favour a tap. The CLI rule would stay as it is either way.
5. **The `ownModel` policy** (phase 3, after the phase 0 table). The owner dropped the
   declaration of camera models on 2026-12-07; see section 9.3's "Measured". Confirm it as written in
   section 9.3, or tighten it. Loosening it, for example to let `unknown` photos plus the
   owner's words carry a plan, would be a new decision.
6. **Mixed versions** (phase 4). While both CLIs exist, which one the owner uses for writes,
   and that one account keeps one work directory.
7. **Android** (after phase 6). Whether, and when.

---

## 19. Review record

**Codex** (Python fidelity and safety). Every finding was checked against the code and
taken. The main ones:

- The resolver baseline was wrong: `trips review`, `series review` and the reports already
  resolve from tiles only. Section 10.2 now keeps each command's current choice.
- The apply order was wrong. Section 8.4 now follows `plan/apply.py` and `check` separately.
- Write outcomes are layered: HTTP, reply body, endpoint, legacy toggle, undo settlement
  (section 8.1).
- The answers digest is taken over raw bytes, and the CLI and the pages format answers
  differently. List digests exclude `created`. Plans already carry `schema: 1`. Journal
  encoding: sections 6.1 and 6.3.
- Separate wire and executable models. Stored quality includes 0. Dates have one rule per
  context. Section 5.
- `trips/update-trip` lives only in `SyncHeaderCoordinator`. No umbrella re-export, no
  generic POST (sections 4.2 and 5.5).
- One writer can't be enforced by a per-device setting. The reviewed version answered that
  by making the Mac the only writer; the owner rejected that (see "The owner"
  below).
- Phone evidence of unknown origin no longer reaches a plan through the owner's words
  (R12). The first draft allowed that.
- Two flight-day kinds; every boundary the owner can act on; held groups stay out of a plan
  instead of blocking it; approval bound to the plan digest; the two caps kept apart
  (section 11.3–11.4).
- The token lookup keeps environment first. Synthetic-secret echo tests.
- Concurrent reads are compared as batches. Clocks, paths and randomness are injected.
  Adapter-level SQLite and MVT fixtures. Raw malformed files. Node harnesses run on HTML
  written by Swift. Executable CLI fixtures.
- Byte-identity is demanded only with frozen inputs; live shadow runs compare digests with
  a list of volatile fields.
- Kill tests use a child process and a local server, not a thrown error.
- Exit criteria that could pass without exercising anything were replaced: a fixture
  inventory, graph assertions, two applied kinds before retirement.
- Scope cut: fewer modules; byte-exactness narrowed (R4); the sketch, nearest-unvisited,
  Vision and offline packs moved after the first apply; no new version fields until a
  format changes.

**Grok** (Swift and iOS feasibility). Taken:

- Actor re-entrancy: a non-re-entrant permit in `WriteCoordinator` (section 5.7).
- The URLSession settings and the ban on background sessions; capturing the redirect host;
  redirect tests on Darwin; checking for API redirects in phase 0 (section 8.1).
- `flock`: same system call, descriptor held across `await`, non-blocking, local APFS only
  (section 8.3).
- Journal durability on iOS: POSIX `fsync`, protection set on the directory, backup
  exclusion re-applied, the expiry handler never cancelling a request in flight, no resume
  from a background task (sections 8.2 and 8.5).
- Keychain sharing needs an access group and a signed CLI; a locked Keychain is an error,
  not a fall-through (section 12).
- PhotoKit assumed `unknown`; degraded images; no `TimeZone.current` fallback; `PHAsset` is
  not `Sendable` (section 9).
- The phase 2 exit check: a target that doesn't link the write kit plus a string scan,
  instead of a symbol check. Phone lists aren't compared with Python's (section 13).
- MapLibre gzip: the local inflater or pre-inflated tiles first; a custom scheme only if
  proven (section 10.3).
- The card fixes: Previous and Next buttons, chips wrapping instead of scrolling, Mac focus,
  autocorrect off (section 11.3).
- GRDB: copy the WAL trio, open read-only; without Full Disk Access, no fall-back to
  PhotoKit (section 9.2).
- Limited access as holes in coverage (section 5.6).
- Distribution: only internal TestFlight skips review; a tile request discloses an area;
  phase 2 trimmed; `sync-header` not a sixth undo case; a separate bundle id for the spike.

Grok's advice to require an explicit tap on every boundary card changes an owner rule
(2026-11-26), so it is open decision 4, not a change made here.

**The owner** (2026-12-07, after both reviews). The reviewed version made the Mac the only
writer and kept phone-only evidence out of plans. The owner rejected that: the phone will
most often be the only device. So:
- the phone is a full writer;
- there is no designated writer and no lease. A CloudKit lease was drafted and dropped the
  same day at the owner's question "why only one device?". The live checks before every
  write already stop duplicates between devices, and the remaining gap (an unknown outcome
  on another device) gets a warning (section 8.6);
- phone photos reach a plan through `ownModel`, the camera models the owner declares, read
  from EXIF with the local clock (section 9.3, R12);
- the Mac export became optional.

These changes have not been reviewed by Codex or Grok yet.

Neither reviewer could check the current MapLibre resource-loader API, live PhotoKit
behaviour, Apple's current guideline text or NomadMania's terms. Those are the phase 0
measurements and open decisions above.

**Second round, on the navigation and sign-in (2026-12-07).** Codex and Grok, advisory, no
writes, on the diff that added 11.0, 11.2's views, 11.6 and the web-view sign-in. Taken:
- the web view hardened (section 12): a fresh store per attempt, the host shown and
  navigation kept on nomadmania.com, the token read on an exact origin and never in a frame,
  a bounded poll instead of "navigation finished", the script result never logged, `whoami`
  shown and confirmed before the Keychain save, paste as an equal button, App Review
  (5.2.2, 4.8) tied to §18.2, and what sign-out does and doesn't revoke;
- "around me" made a button, with the tile hosts' view of the area disclosed (11.2);
- signed-out names measured in phase 2 rather than assumed, since series titles need the
  token (11.2);
- the review map scoped to what the list shows, nothing between stays (rule 7);
- empty states, per-view cameras, a first-launch card, From photos offered after sign-in,
  and no meaning carried by colour alone (11.0, 11.2);
- Wikipedia by Wikidata id, on opening the sheet, no description on an ambiguous match;
- §0a step 8's surprises on the plan screen (11.4);
- agents: profile context off by default, the payload and recipient shown before each send,
  no write tool, and their advice kept off cards and plans (11.6);
- the phase 0 "no web view" line limited to spikes.

Not taken: Codex read 11.3's boundary rule ("a new trip before a stay that may be open") and
the transit release as exceptions to remove. Both are AGENTS.md §5 as written (blank before
an open stay is a new trip; answer 1 releases `brief` or `layover?` alone), so they stay.
Codex and Grok both suggested making paste the default over the web view; the owner chose the
web view, so it stays the default for internal builds, with paste equal beside it and the
public-release question left to §18.2.

**Third round, on the screen mockups (2026-12-07).** Codex and Grok, advisory, no writes,
on the canvas's HTML. Taken into the mockups:
- the answer chips carry the site's full words (`2 minimal visit` … `6 travelguru`, `no`,
  and `?` labelled "don't remember", a final answer), not shortened ones;
- hold text states the fact ("only one photo here") and the rule without leading ("Transit
  needs no words. Any other answer needs your own words."); held stays are drawn with the
  map key's dotted outline, and parcel is kept for visited regions only (no parcel on
  steppers, hold borders or source bars);
- every control at least 44 pt; the Duo's bottom-right cluster is secondary in weight, not
  louder than Previous and Next;
- the two ways to sign in are equal buttons; "Discard" / "Use this account" after web
  sign-in; Cancel everywhere a flow is left;
- the object sheet shows no distance before a mark (the distance belongs to the mark);
  Explore's nearest list holds regions only;
- plain words for the read-back and the check: "not confirmed", "Check again", "Close"
  while a change is unconfirmed, "Your profile still matches this plan. No duplicates.";
  "Approve and write 4 trips";
- a one-time first-run card on the map; "Review photos" as the way into From photos;
  "Profile card" for the share card, "Forget token" with "log out on the site to revoke";
  all six profile numbers on every width.

Not taken: Grok read the plan screen as missing the typed account name, the stay card as
missing the words field, and the folded Duo's chips as eight across; the mockups have all
three as the spec says.

# Recap: a year of travel as films and carousels

Status: design and ideas, 2026-12-09. Nothing in the package is built yet; a first
prototype ran against one real library the same day, and section 18 is what it taught. The plan was reviewed by
Codex, Grok and agy the same day (advisory only); where they changed it, or disagreed,
is in section 16. Every Photos.sqlite table and column named below that
`sources/photos_app.py` does not already read is **unverified**: it comes from memory and
from the community schema, not from a library. Section 3 is how to find out.

## 1. What it is

`wanderfill recap` turns a period of the owner's photo library into things to post:
vertical story films of about a minute, and image carousels. The period is a parameter,
so one year, an earlier year and several years together are the same pipeline.

The first use is the owner's own recap of this year, released in the last days of
December. The year's last trip ends a few days before that, so the whole pipeline has to
be rehearsed earlier, on the previous complete year and on this year so far, and only a
refresh, a last sitting of picks and the render happen at the end.

The owner's scope (2026-12-09): **the whole year**, which is a very large number of trips
and photos, 300 GB or more of material. Not two or three films: a programme of about ten,
and more where one template gives a film per trip.

The owner's defaults: 9:16 video; titles in English, another language selectable; other
people's faces kept or blurred, mostly kept.

### What it is not

- **Not a writer.** It reads the library and writes local files. It never changes the
  NomadMania profile and never posts anything. The owner posts.
- **Not evidence.** A photo in a recap proves nothing about a visit, and nothing in the
  recap derives one. Photos that `evidence` and the reviews refuse (received, AirDropped,
  without a location) are welcome here, because the best portrait of the owner was taken
  by somebody else.
- **Not a source of numbers.** A figure about the profile (UN, ATLAS, NM, regions marked)
  is the profile's own, read live, as in `share` (AGENTS.md 6b). A figure counted from
  photos says so: "regions photographed", never "regions visited".
- **Not a cloud job.** No photo, thumbnail, face or coordinate goes to a hosted model or
  service. Models, if any are added, run on the machine.

## 2. Scale decides the design

With 300 GB and most originals in iCloud, nothing may read the pixels of the whole
library. There are three tiers, and each stage is told which it may touch.

| tier | what is read | how much | used by |
|---|---|---|---|
| rows | the database only, no pixels | every asset of the period | `probe`, `index`, `direct` |
| small pixels | derivatives Photos already keeps on disk | candidates only | `thumbs`, `pick`, draft renders |
| full pixels | edited full-size versions, exported through Photos | picked shots only | `export`, final `render` |

The 300 GB is never downloaded. Sifting is done on the small local copies; a final film
of 25 shots needs 25 full-size files, and a programme of ten films a few hundred.

Other consequences:

- **Everything is incremental and resumable.** A stage reads what the stage before left
  on disk and can be run again after new photos arrive without losing anything.
- **Picks are the owner's work and are never recomputed.** They are keyed by the asset's
  UUID in an append-only file. A new index, a new score or a new scene grouping leaves
  them as they are.
- **Review is in sittings.** One trip, one month or one story at a time, as the reviews
  are, and the page says how much is left.
- **A year film cannot hold every trip at a fair quota.** With dozens of trips the year
  needs a hierarchy of films (section 7).

## 3. First on the Mac: what does this library know

Before any code: find out which signals this library has, and whether a handful of photos
can get from Photos to a file that plays on a phone. Both are cheap and both can sink the
plan.

**The schema.** Copy the database with its sidecars, as `PhotosAppSource._copy_database`
does, and look. A missing table or column is an answer, not an error.

```bash
LIB="$HOME/Pictures/Photos Library.photoslibrary"
T="$(mktemp -d)"
cp "$LIB/database/Photos.sqlite" "$LIB/database/Photos.sqlite-wal" \
   "$LIB/database/Photos.sqlite-shm" "$T/" 2>/dev/null
DB="$T/Photos.sqlite"

sqlite3 "$DB" ".tables"
for t in ZASSET ZADDITIONALASSETATTRIBUTES ZCOMPUTEDASSETATTRIBUTES \
         ZMEDIAANALYSISASSETATTRIBUTES ZDETECTEDFACE ZPERSON \
         ZSCENECLASSIFICATION ZPHOTOSHIGHLIGHT ZMEMORY; do
  echo "== $t"; sqlite3 "$DB" "PRAGMA table_info($t)" | cut -d'|' -f2 | tr '\n' ' '; echo
done

# how much there is, year by year (ZKIND 1 is taken to be video: check it)
sqlite3 -header "$DB" "
  SELECT strftime('%Y', ZDATECREATED + 978307200, 'unixepoch') AS year,
         COUNT(*) AS assets, SUM(ZKIND = 1) AS videos, SUM(ZFAVORITE) AS favorites,
         SUM(ZLATITUDE BETWEEN -90 AND 90) AS placed
  FROM ZASSET WHERE ZTRASHEDSTATE = 0 GROUP BY year ORDER BY year"

# what is on the disk
du -sh "$LIB/originals" "$LIB/resources/derivatives" "$LIB/resources/renders" 2>/dev/null
```

Then, for each score column that exists, how many assets of each year have a value that
is not null and not the default, and its range. A column that exists and is empty for the
last months is the normal state after a sync: Photos computes it later, on power, idle.

Questions the probe has to answer:

1. Where are the aesthetic and curation scores, and how full are they by year?
2. Faces: the join columns from a face to its asset and its person; is there a detection
   type that separates people from pets; is there an age class; where is the origin of
   the face coordinates (take one known group photo and one rotated photo).
3. Which of "edited", "shared", "viewed" exist (`ZHASADJUSTMENTS`, `ZSHARECOUNT`,
   `ZVIEWCOUNT` are the candidates) and how often they are set.
4. Bursts: the burst id and the pick type.
5. Highlights: can the key and summary assets of a highlight be read from columns on the
   asset, without a numbered join table?
6. For how many assets of the period is there a local derivative, at what pixel size,
   and how is its file named from the UUID?
7. Videos: how many, how long, how many have a local playable derivative.

**The path to a phone.** Take about ten real photos through by hand: one edited, one
that is in iCloud only, one without GPS from the dedicated camera, one received, one HDR,
one rotated portrait, one landscape. Export the edited version, convert to 8-bit sRGB,
put it on a 1080×1920 canvas, encode, and play it on the phone. This shows the colour,
the rotation and the export problems while there is time to fix them.

`wanderfill recap probe` is this section as a command; it is the first thing to build.

## 4. The pipeline and its commands

```
probe ─► index ─► thumbs ─► direct ─► pick ─► export ─► render
rows     rows     small      rows      small    full       full (or small with --draft)
```

| command | reads | writes | notes |
|---|---|---|---|
| `recap probe` | the database | a report | which signals exist and how full they are; nothing else runs blind |
| `recap index --since --until` | the database, the public map tiles | `index.sqlite` | every asset of the period, no pixels; minutes, not hours |
| `recap thumbs` | local derivatives | a thumbnail cache | only for scenes that have candidates; says how many have no local copy |
| `recap direct` | the index, the picks | the programme, a shortlist and a draft storyboard per film | pure computation; prints counts and stops |
| `recap pick` | the storyboards, the cache | `picks.ndjson`, storyboards | a page served on 127.0.0.1 |
| `recap export` | Photos | full-size edited JPEGs | picked shots and their alternates only; reconciles every id |
| `recap render --story NAME` | storyboard, exports | MP4, carousel PNGs | `--draft` renders from the small copies |
| `recap status` | all of the above | nothing | per film: candidates, picked, exported, rendered, what is missing |

All of it writes into `recap/` in the working directory (gitignored as `/recap/`,
anchored, so that the package `src/wanderfill/recap/` is not ignored with it), or where
`--out` says. The index is a diary of where somebody was and with whom: private files,
never in git, never pasted anywhere.

## 5. The index

One SQLite file (stdlib), because a year is tens of thousands of rows and JSON does not
query. Backend-neutral: the Photos reader and, later, the Immich reader fill the same
rows and leave what they do not have as null. **Null means not known, never zero.**

`asset`: uuid; kind (photo, live, video); taken (UTC and wall clock) and zone; lat, lon
and whether it has a location; region id and name (from the public tiles, with the
`tile_error` and nearest-polygon flags carried through, as everywhere else); trip id;
moment title; favorite; edited; share and view counts; hidden; burst id and pick type;
origin (`own-camera`, `glasses`, `airdrop`, `other`, `unknown`, from the existing code);
front camera; camera model; width, height, orientation; duration; every score the probe
found, as separate columns; highlight key or summary flag; where its local derivative is.

`face`: asset, person, box (normalised, origin stated), size, quality, eyes, smile, age
class, detection type. `person`: id, name, face count, whether it is the owner.

It needs its own query. `ASSET_QUERY` in `sources/photos_app.py` requires a usable GPS
position and drops syndicated assets, which is right for a visit and loses exactly the
dedicated-camera photos and the received portraits. Reuse its pieces (the copy with the
WAL, the wall clock, the window, the origin, the optional-column detection); do not
loosen `MINE`, which `evidence` and the reviews depend on.

Screenshots, trashed and hidden assets never enter. Documents, receipts, boarding passes
and screens are filtered where the library can say so, and the picker catches the rest.

**Trips.** The trips are the ones `plan/trips.py` finds from the owner's own camera, and
they are editorial here: the owner may rename, merge or split them for the recap without
any effect on the profile. An asset without a location is attached to a trip by time
only, inside a trip window, and keeps no place of its own.

**The dedicated camera.** Its clock is not the phone's: it is not reset on a flight and
it drifts. One offset per camera per trip, found from photos taken at the same moment as
the phone's, or given by the owner; the page shows the offset in use. A camera photo gets
the trip and the day, and never a region or a pin.

## 6. Scenes, duplicates and the score

In this order, each step explainable to the owner on the page:

1. **Gate.** The filters of section 5; of a burst, only the picked frames.
2. **Near-duplicates.** Same few minutes, then a perceptual hash of the small copies,
   computed only inside such groups. One survivor, the others kept as alternates.
3. **Scenes.** Not a fixed 15 minutes: a two-hour dinner would be eight scenes and a
   drive one. Split on a gap in time or a move in space, or use Photos' own moments where
   they fit. A scene may give a wide shot and a detail when each adds something.
4. **Score, as a fixed order, not as fitted weights:**
   what the owner did (favorite, edited, shared, opened often), then Apple's highlight
   key and summary picks, then curation, then faces that are large, sharp and open-eyed,
   then the aesthetic score as a tie-break. The aesthetic score alone favours sunsets
   over people in a place. No global sharpness measure: it punishes a portrait with a
   soft background, which is the dedicated camera's best work.
5. **Diversity.** Greedy pick of the next shot by score minus its likeness to what is
   already in (place, person, time, hash; an embedding later). A balance of people and
   places. Not the same person twice in a row unless the film is about people.

Every include, drop and cover on the page is logged. That log is the labelled set; the
order above is tuned from it after the release, not before.

Received photos enter the year and trip films only when the owner is in the frame, so
that a friend's holiday does not become the owner's year.

A null score after a fresh sync means "not computed yet". Those days are ranked by the
signals that are there, and the report says how many assets were ranked that way.

## 7. The director: a programme of films

Each film is a **story spec**: a pool (which assets), a budget (how many shots, how
long), an order, a pacing and the layouts it may use. Specs are data, so a new kind of
film is a new spec and not new code. `recap direct` first prints the **programme**: the
films it proposes for the period and how much material each has. The owner chooses which
are made; nothing is rendered because it was possible.

**The hierarchy for a big year.**

- **The year.** One film. Each trip is a chapter of one to three shots, by the trip's
  weight; a short map hop between chapters; a numbers card at the end.
- **Chapters.** A film per big trip (above a threshold of days and picked scenes), and a
  film per month or season that gathers the small trips. Which split, months or trips,
  is the owner's choice from the programme.
- **Themes across the year.** Best shots; selfies; people; places (one shot per region,
  ordered along the map); the dedicated camera; first and last photo of the year;
  extremes (northernmost, southernmost, highest, earliest sunrise, latest night); food,
  roads, sunsets where the library's scene labels or a local model can find them.
- **Numbers.** A card at the end of the year film, and a short film of stat plus proof
  photo if the owner wants one.

A trip's weight is not its length alone, or two weeks on one beach outweigh a ten-day
road trip: days away, regions touched and how much the owner marked. Home is left out.
Every trip the owner keeps gets at least one shot; none gets more than a quarter.

**Budget and pacing.** One minute is 20 to 30 shots. The reviewers disagree on the
rhythm (section 16), and it is decided by watching the rehearsal, not here. What is
fixed: 30 frames a second, every duration a whole number of frames, hard cuts inside a
trip, at most one kind of transition, no continuous slow zoom over faces. Open on the
strongest photo with the title over it, not on a title card. End on a photo, not a logo.
Text on a short shot is two to four words: a place and a month.

**Carousels.** A second crop (4:5, 1080×1350) of the same picks, six to fifteen slides.
For best shots and the dedicated camera the carousel is the main output: a film crops a
3:2 photograph and hurries it.

## 8. The picker

A page served by a small stdlib server bound to 127.0.0.1, in the site's brand. Not one
page of the year: that is thousands of cells.

- Opens on one film's proposed cut: a slot, the suggested shot, two or three alternates.
- Per slot: keep, replace, drop, cover, crop (move the frame), and for people keep,
  blur or leave out. Keyboard first.
- "More from this scene" and "browse the day" are behind a click.
- Per person, once: may appear in public, or not. Flags: a child in the frame, a large
  unnamed face, a document or a screen.
- Per trip: gets its own film, folds into its month, or is left out; its name.
- Saves on every action to `picks.ndjson` (append-only, by asset UUID). A later
  `direct` keeps what is pinned, offers the new candidates and flags a picked asset that
  is gone.
- Says how much is left in this sitting and in the programme.

The same questions can be asked in a conversation, as trips and series are; the page is
the main way here because the answer is a look at a photo.

## 9. Export

Only what is picked, and its alternates.

- **The edited version, not the original.** `evidence` exports originals because a
  committee wants the unmodified file. A recap wants the owner's crop, straightening,
  exposure and Portrait rendering. Export without `using originals`, or read the render
  that is already on disk.
- **Reconcile.** Every requested id ends as a usable file or as a named failure on the
  status page with its alternates. An export that silently skips an id is how a film
  gets a hole on the last day.
- **Normalise once, before anything composes it:** orientation applied, HEIC decoded,
  Display P3 converted to sRGB, HDR gain map dropped or tone-mapped, 8 bit. Cached by
  UUID and edit date.
- Done early for the rehearsal and again after the final picks; a cloud-only asset may
  take a while to arrive.

## 10. Render

**Plates in the browser, motion in ffmpeg.** Playwright renders each distinct layout
once, as a PNG at 1080×1920, from HTML and CSS in the site's brand and fonts: title over
the first photo, chapter card with a map, caption overlays, numbers card, carousel
slides. ffmpeg holds, cuts, composes and encodes. Capturing every frame in the browser
is 1,800 screenshots a minute, not frame-accurate and blind to HEIC; it is left for a
two-second animated map, if ever.

**Layouts**, chosen from the photo's shape and its face boxes:

1. full bleed, framed on the faces or on Photos' preferred crop;
2. editorial card: the whole 3:2 photo on a brand or blurred ground, caption below;
3. a slow pan across a panorama;
4. a diptych of two landscape frames from one scene.

A centre crop of a landscape photo into 9:16 throws away most of it and cuts heads.

**Safe areas.** Story and reel interfaces cover the top, the bottom and the lower right.
Text, map labels and faces stay in the middle band; a `--safe-area` flag draws the band
while developing. The exact margins are measured against the real publishing screens.

**Maps.** The map of `share.py`, from the public tiles, drawn locally. No coordinate goes
to a hosted map service. Home is a country-level shape or absent; no pins near it.

**Encoding.** H.264, `yuv420p`, BT.709 tags, constant 30 fps, faststart, all metadata
stripped. Carousel images without EXIF, XMP or GPS. Check an output with a metadata
reader before the first post.

**Titles.** A string table, English first. One long translation is tested early, and
the brand fonts are checked for the glyphs of the second language before it is promised;
a silent fallback font spoils a card.

**Music.** Not baked in by default: the owner adds a track in the publishing app, and
there are no rights to clear. Judging a silent cut is hard, so `--audio FILE --bpm N
--offset S` renders a preview cut on the beat of a track the owner chose. Without a
known track a tempo grid has little use; durations are then chosen for the pictures.

## 11. Video and Live Photos

Most of the 300 GB is likely video, and a year without a moving shot is a slideshow. It
is also where the days go: HDR and Dolby Vision, variable frame rate, rotation tags,
slow iCloud export, and a twelve-second clip with one usable second.

- **Indexed from the first day**, with duration and the same signals, and shown in the
  picker with a poster frame.
- **In a storyboard only by hand**: the owner picks a clip and marks in and out. The
  storyboard has `kind: photo | live | video`, `trim_start`, `trim_end`, `mute` from the
  start, so adding motion later changes no format.
- **Rendered second.** Stills first, until one film is finished end to end. Then muted
  Live Photos (already short, already with a chosen frame), then clips, each normalised
  to SDR, 30 fps constant, before composing.

## 12. People and privacy

- **Adults**: kept, unless the owner leaves a person out on the page (the owner's
  default).
- **Children, named or not**: the reviewers propose flagged and out until the owner says
  yes for that shot. **Not yet the owner's decision.**
- **Blur** is the owner's stated option and is the last thing built. Face detection
  misses profiles, small faces and crowds, so a blurred frame is checked by eye in the
  final render, never trusted. Until it exists the choice is keep or leave out.
- **The final render is the last review.** The owner watches the public file, with the
  covers and the carousel crops, before posting.
- **Home and frequent stays**: no place name below the country, no pin, no frame of the
  door. `homebase` and the `--home` ranges are the owner's statements of where that is.
- **Captions** carry a place and a month. No names of people, no exact dates, unless the
  owner writes them.
- **Files.** The index, the thumbnails, the picks, the exports and the people list stay
  in `recap/`, private, out of git. The picker listens on 127.0.0.1 only. No token is
  ever written into a page or a storyboard.

## 13. Immich

The second reader, after the first release. It fills the same index rows from Immich's
API: time, EXIF, GPS, favorite, rating, people and face boxes, stacks, thumbnails and
previews, original download, a video playback transcode. Its smart search finds themes by
text. What it does not have, as far as the reviewers know (unverified against a server):
aesthetic and curation scores, face quality and age, edit and share signals, a
front-camera flag, the importer. So on Immich the score leans on favorites and ratings
and on the owner's picks, or on a local model run over the previews.

An Immich API key is a second credential and is kept as the token is: environment or a
private `.env`, never on a command line, never in a file that is committed.

## 14. Several years

The index covers any window, so an earlier year is the same commands with other dates,
and rehearsing on last year produces last year's recap as a by-product. A combined film
takes the best of each year (the owner's picks first) and a map that fills year by year.
Old years have thinner signals: no importer before about 2024, sparse scores on assets
that were never analysed. The film says what it is made from.

## 15. Where the code goes

`recap` is a read-only leaf, like `share.py`, with a boundary that a test holds:

- `src/wanderfill/recap/` may import `sources/`, `geo/`, `plan/trips.py` (pure), the map
  drawing of `share.py` and `countries.py`.
- It never imports `plan/apply.py`, `cli/undo.py` or a writing method of `api/client.py`.
  Nothing outside `recap/` and `cli/recap.py` imports it.
- It needs **no token**. Regions and their names come from the public tiles. Only a
  numbers card reads the profile, through `common._client(args, cached=True)`, which
  means a new entry in `CACHED_IN` in `tests/test_cache.py`, argued for there.

Because the dependency runs one way, the package can later leave as its own
distribution (`wanderfill-recap`, depending on `wanderfill`) without a change to the
core.

```
src/wanderfill/recap/
  media.py       the backend-neutral rows and the reader protocol
  photos.py      the Photos.sqlite reader: its own query, the probe
  immich.py      later
  index.py       the SQLite store
  scenes.py      duplicates and scenes. Pure
  score.py       the fixed order of signals. Pure
  stories.py     story specs, the programme, the director. Pure
  storyboard.py  the storyboard file, one form for films and carousels
  picks.py       the append-only picks
  picker.py, picker.html   the page and its server
  export.py      edited versions out of Photos, normalised
  plates.py, templates/    HTML layouts to PNG
  video.py       the ffmpeg assembly
cli/recap.py     the `recap` commands and their parser, added in `build_parser`
```

Dependencies: the core stays stdlib-only. A new extra, `recap`, with Pillow and a HEIC
decoder, and Playwright for the plates; every import inside the function that needs it.
ffmpeg is an external program, looked for at run time, with a plain message when it is
missing. A perceptual hash is a few lines over Pillow; no model in the first release.

Tests: as the rest of the suite, no library, no network, no token. A small synthetic
Photos database built in the test; scenes, score and director are pure and are tested on
rows; the renderer is tested on the ffmpeg command it would run.

When the first command exists: a row in the module table of AGENTS.md section 10, a
section 6e with the rules of section 1 here, and the command in the docstring of
`cli/main.py`.

## 16. What the reviewers changed, and where they disagree

Changed in this document after the review:

- no frame-by-frame capture in the browser (all three);
- export the edited version, not the original (Codex, agy);
- a recap needs its own asset query (Codex, agy);
- a shortlist page, not a contact sheet of the year (all three);
- a fixed order of signals now, tuning from the picks later (all three);
- what the owner did with a photo outranks any computed score (agy);
- scores may be missing right after the last sync (agy, Grok);
- a clock offset for the dedicated camera, and no place for its photos (all three);
- received photos in the year film only with the owner in frame (Grok);
- carousels as the main output for photography (agy, Grok).

Not taken: all three advised cutting December to two to four outputs and to Photos only.
The owner wants the whole year. The answer here is the tiers of section 2 and the
programme of section 7, with Immich still second.

Open, to settle by watching the rehearsal:

| question | Grok | Codex | agy |
|---|---|---|---|
| rhythm | 1.5 s faces, 2.5 s places | 19 to 23 photos, anchors at 4 s | bursts of 0.5 to 1 s, pauses of 2 s |
| music | none | a tempo grid is useless without a track | an `--audio --bpm` option |
| build first | the picker | the export test on the Mac | the renderer, before the picker |
| numbers | one end card | one beat in the main cut | a short film of their own |

## 17. Build order

1. **Probe and the path to a phone** (section 3), on the Mac, by hand and then as
   `recap probe`.
2. **Index** of the previous year and of this year so far. Counts printed; look at them.
3. **Scenes, score, programme.** `direct` prints the films it would make and how much
   each has. Look at the trips and the weights before any pixel is read.
4. **A draft render of the year film** from the small copies, straight from the
   director's first choice, no picker yet. A real file on the phone shows the rhythm,
   the colour, the crops and the safe areas while there is time.
5. **The picker**, then export, then the first finished film of last year.
6. **The trip and month template**, the carousel, then selfies, people, places, camera.
7. **A late batch rehearsed**: add a week of photos, re-run, check that every pick held.
8. **After the last trip**: sync, leave the Mac on power overnight so that Photos
   analyses the new photos, re-index, a last sitting of picks, export, render, watch,
   post.
9. Later: Live Photos and clips, blur, a second language, Immich, the multi-year film.

## 18. What the first prototype taught (2026-12-09)

A one-off prototype (kept out of the repository: it holds one person's places and faces)
made a year film from a real library: about a hundred picks, 50 stories, a dozen ways to
cut them, and a lab of effects. What it settled, and what it changed in this design:

**Selection and the picker**
- Thumbnails are enough to choose from. Originals are fetched only for picks, through
  Photos (`export … with using originals` for the Live pair, without for the edited
  full-size still): about one a minute when they live only in iCloud, so a queue that
  runs unattended.
- Every action is appended to a log and replayed; a card has a stable id. Indexing
  cards by position swapped picks between neighbours once the page re-sorted.
- A label comes from the photo, never from Photos' trip: its "World Trip" lumps
  continents. Photos' own reverse geocode on the asset is good but has holes (no GPS,
  places Apple does not geocode, regions it files under another country); a small
  hand table, a bounding box or the same day's other photos fill them, marked as
  guesses, and the owner can correct any card.
- Framing is per pick and per aspect (9:16, 4:5, 1:1, 16:9): crop with position and
  zoom, or whole over a blurred copy.

**Pictures and motion**
- Photos' stills are Display P3; converted to sRGB, or the video looks washed out.
- A Live Photo should land on its key moment: the clip's still-image-time is a
  one-sample metadata track. Play up to it, crossfade into the full-size still at the
  clip's tighter (stabilised) crop, ease out to the whole still, hold. A still with no
  motion holds longer.
- Text, flags and timelines stay inside a safe band clear of each app's buttons.

**Cuts that worked**
- One photo per beat (0.5 s at 120 BPM) through every pick, and the same at two beats
  (a Reel, not a Story). A year in parts posted in order, each part on the same
  full-year line. Seasons; twelve months with several photos a month; stills and
  motion versions of the same year.
- A semi-transparent year line on top: months, a mark where each new place first
  appears, a playhead that moves on cuts.
- Text behind the person (Apple Vision's subject mask on the Mac), used only where the
  word stays three-quarters readable.
- The owner's face held at the same eye positions in every shot and morphed from face
  to face along Vision's 76 landmarks (Photos' "me" person chooses the face).
- A globe: hops between places that zoom with distance, and a globe on every frame with
  a dot that never stops (straight in latitude for a north-to-south film: a great
  circle can pass further north than either end).
- A 2.5D "subject pop" works only after the person's area in the background is filled
  from the scenery; otherwise a second hand or head shows.

**Cuts that did not**: one photo per continent, postcards of every country, one hour of
the day, first and last, a few photos held long. Multi-country trip stories belong to a
**trip recap**, a separate product made on request, not to the year recap.

**The unit is not always a country.** Most people do not visit thirty countries a year.
What changes between shots, and what labels, marks and hops count, has to be chosen per
person and scope: countries, regions, cities, people, seasons, themes, trips.

**One pipeline, many outputs.** Scope (year, trip, any range) → picks (made once) →
framing per aspect → cut templates → platform presets (Stories, Reels, Shorts, TikTok:
length, safe areas, cover, music) → render. For trips still being planned, the same
pipeline says what to shoot: Live on, a portrait with room above the head, one wide shot
per place, a selfie in the same framing at each stop.

**Renderers.** Python with ffmpeg (`xfade`) and GLSL transitions on the GPU (moderngl
and the MIT gl-transitions shaders, no browser) covers cuts, transitions and overlays
with no licence question. Remotion made the best motion graphics (route map, globe,
animated labels) but is free only for individuals and companies of up to three people,
and its licence changes again in 5.0: fine on an owner's own machine, a question for a
feature others run. Revideo and Motion Canvas are MIT alternatives.


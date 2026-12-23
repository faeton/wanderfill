# Evidence and photo provenance

Required instructions for the matching task, continued from [AGENTS.md](../../AGENTS.md). Read the relevant guide in full before acting; the root rules still apply.

Read sources-and-api.md before resolving or attributing coordinates. This guide is required before proposing profile claims or relying on photos.

Numbered section references (such as §5 or §7) use the [root section index](../../AGENTS.md#task-guides); guide filenames are relative to this directory, and code/data paths are relative to the repository root.

---

## 6a. Evidence — the half of the job that is not a write

The user is not only building a score, they are building something they may
have to **defend**. NomadMania verifies its highly ranked travellers by hand: a
committee names a random sample — 60 regions, or ~40 countries — and asks for
proof. At least 45 of the 60 have to be *Class 1*, and the clock is six months.
Refusing, or failing, can freeze the profile, delete regions wholesale, or turn
the account into a "Ghost User" outside every ranking. Mandatory in the top 50
for regions and the top 100 for countries; re-run after five years, or sooner if
a region count jumps.

Class 1, in their words: selfies with a prominent landmark, serial photos within
the region, dated diary entries, hotel bills in the traveller's name, ATM
withdrawals with a location and date. Class 2 — ordinary photos, a friend
vouching, a described route — covers the remaining fifteen at most.

This changes what a good run looks like. **Every region you help somebody claim
is a region they may be asked to prove.** So:

- Run `wanderfill evidence` *before* proposing writes, not after. If a region
  has no evidence in the library, say so at plan time rather than letting the
  user find out from a committee. `trips review` grades each run in the same way
  and puts `evidence thin` on the page; the grade holds nothing, and it is of that
  run's proof only: a flight day, and a day beside a jump that the owner included, add
  nothing to it. Those days are theirs to leave out or include, and never yours.
- The dossier is **read-only on both sides** and needs no approval to produce.
  It reads the profile, reads the library, writes local files. There is no
  `--apply` because there is nothing to apply.
- `--check-dates` compares photo dates against the visit dates on the profile.
  A disagreement is a *report*, never an edit: correcting a visit is a write,
  and writes go through a plan like everything else.
- Never grade a document you have not opened, and never open one you were not
  asked to. Filed paperwork is indexed by filename and left alone.
- **Do not tell somebody they are ready.** Report the projection as a range —
  an even draw and a draw leaning to their thinnest regions — and say plainly
  that acceptance is the committee's decision. The failure mode is not a wrong
  number, it is a traveller who stops gathering evidence because a tool said a
  word it had no standing to say.
- Read the timestamps, not only the coordinates. Eight photos across 34 km look
  like coverage of a region until they turn out to span two and a half minutes,
  which is a plane window. Thresholds are guesses about how a specific person
  travels: expose them as flags, print the ones used, and let the user move
  them rather than arguing that a region they remember is thin.
- Exemptions get **measured, not inferred**. "This region is too small to walk
  a kilometre across" must come from the polygon; deducing it from clustered
  photos hands the same exemption to two days in one hotel.
- **Some ticks were placed by the server.** When NomadMania split a region in
  2022, a tick on the old region moved to the *first-named* new one
  (`static/changes_2022.pdf`), and regions moved to M@P arrived there marked.
  We found no published account of how visits moved in the 2026 revision. So a marked region
  can carry a tick the owner never set, sometimes with the old visit's date or
  none. Before a verification, list the marked "first" regions of each split
  and their visits, and give them to `evidence`. It is a report: whether one
  was theirs is the owner's to say, and removing it is rule 2's.
- A region with no photographic evidence is **not** a region to remove. Say what
  is missing and let the user decide; deleting is theirs, and rule 2 stands.

The technical parts that are easy to get wrong:

- The local Photos library is mostly **not on the disk**. With iCloud
  optimisation a large share of assets are thumbnails, and the original is on
  Apple's servers. Export through Photos itself — the AppleScript id format is
  `<UUID>/L0/001`, and a bare UUID fails with `-1728`.
- `ZSAVEDASSETTYPE = 12` is a photo somebody **sent** the user, carrying *their*
  coordinates. Screenshots are `ZKIND = 0, ZKINDSUBTYPE = 10`. Both are excluded
  at the query, and both would otherwise manufacture evidence for travel that
  did not happen.
- **That filter does not catch everything that is not theirs.** An AirDropped
  photo (`ZIMPORTEDBYBUNDLEIDENTIFIER = com.apple.sharingd`), a Telegram or
  Messages save, and a Meta-glasses import all pass it. On one library the
  glasses importer stamped a stale coordinate from another country on photos
  taken a sea away, and AirDrop put a second person in one capital while the
  camera was still in another country. Before a write, split the days by
  `PhotoAsset.origin` (`own-camera`, `glasses`, `airdrop`, `other` or `unknown`;
  the bundle id itself is `importer`; `glasses` is `com.facebook.stella…`, the
  Meta AI app): when the own camera (`com.apple.camera`) is
  somewhere else the same day, the other photo is not evidence.
  `PhotosAppSource(origins=frozenset({"own-camera"}))` reads one origin only, in
  `points()` and `assets()` alike. Nothing uses it by default: `evidence` and
  `history` read every origin. Until about 2024 Photos recorded no bundle id
  but did record the capture source, `ZIMPORTEDBY`: a photo with no bundle id, a
  1 (back camera) or 2 (front) and no mark of sharing is `own-camera`, and on one
  library that was 43,774 photos of 2019–2024, one iPhone model a year. What is
  left is `unknown`, which is never `own-camera`: no capture source, AirDrop's 8
  and 13, an app's 3, or a shared-library, contributor's or shared-album photo.
  A library with neither column is all `unknown`, so this is still a check to
  run, not a filter to apply blind: there it would drop the owner's own photos.
  `records_origin` is `False` when the library has neither column; a
  filtered reading that came back empty from one says nothing. An `unknown`
  photo is not shown to be anybody's. The capture source says a camera of a
  device on this iCloud account, not whose: a partner's or a child's phone
  signed in to it reads the same. `trips review` and `series review` print the
  models they took on it, year by year. Read them out; a model that was not the
  owner's is theirs to see, and `--no-capture-source` turns all of them back
  into `unknown`. Do not decide it for them. An AirDrop is not the owner's either,
  even when the owner says they mostly AirDrop between their own phones: on that
  library about two thirds of the AirDropped photos came from camera models
  the owner never used. One exception, the owner's rule of 2026-12-08: an AirDrop
  that entered the library within a minute of being taken (`ZADDEDDATE`,
  `FRESH_SECONDS`) is `own-camera`, for AirDrop starts only within a few metres, so a
  guide or a friend took it beside them. The iPhone app has the same rule. The
  reviews print those by the sender's model; `--no-fresh-airdrop` turns them back
  into `airdrop`. Such a photo is graded apart from the owner's camera and is never
  the camera the glasses are held against: its fix is the sender's phone's. Not wider
  than the minute: that is the owner's, not yours.
- **A second phone on the same Apple ID is `own-camera` too.** Its photos come in
  through `com.apple.camera` like the owner's, so no origin and no sharing mark
  tells them apart. The owner decided on 2026-12-22 to warn, not filter: when the
  `own-camera` photos in the chosen dates name two camera models or more,
  `trips review`, `series review` and `evidence` print the models with a count
  each (`your camera in these dates: ...`), and the dossier lists them too. Every
  one of those photos still counts. Read the table out as printed; never say or
  suggest which model was the owner's, and do not drop any photos for it unless
  the owner asks (`--no-capture-source` covers only the photos with no bundle id).
  With one model, or none recorded, nothing is printed: two phones of the same
  model, or a phone that changed hands, cannot be told apart from the library.
  Fresh AirDrops are left out of this table; the reviews print theirs apart.
- **Every exhibit names its origin.** `evidence` grades photos of every origin
  (decision of 2026-12-22), so each exhibit line in `index.md`, and each exhibit
  in `evidence.json` (`origin`, `camera`), says where it came from, and the
  terminal counts the exhibits by origin. Before an exhibit goes to anyone, read
  its origin out: an `airdrop`, `other` or `unknown` exhibit is somebody else's
  photo until the owner says otherwise, a `fresh airdrop` was taken beside them by
  somebody else, and a `glasses` one may carry a stale fix.
- Attribute exhibits against the **live tiles**, and carry the
  nearest-polygon flag through to the output. Offering a photo taken across a
  border as proof of the region on this side of it is precisely the accusation
  the whole protocol exists to avoid.
- **"could not be read" is not "nothing there".** Photos whose map tiles did not
  arrive are in no grade. Run it again before telling anybody a region is thin
  or has nothing.

---


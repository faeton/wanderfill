# Changelog

What changed for somebody driving a profile with this package. The commit
history has the rest.

## 2026-12-17

- **The trips page no longer says "one trip" where a new one starts.** Between a stay and
  a stretch after it that may not be over, the page said that a new trip starts there
  while the stretch has no words of yours, then "Unless you press "A new trip starts
  here", it is one trip", with "Same trip" shown pressed. The plan cuts there until the
  words are given, whatever is pressed, so only the first is said now, and nothing is
  shown pressed.
- The answers writer behind `trips answer` and `series answer` can clear an answer (in
  the package; the commands do not offer it): a field, cut or item given as `None`, only
  as a change of mind. Every reply stays, the one that cleared it too, so an answers file
  may now hold a reply naming a stay, place or item of the list that has no answer; one
  naming what is not on the list is still refused. The iPhone review cards use it for
  "Clear this answer" and for taking back the last day left out.

## 2026-12-09

- **`export` stops when a list of what is marked did not arrive.** The visited regions
  and the DARE areas were read leniently: an answer with no `ids` list was an empty list,
  and the export said nothing was marked. That file is what a profile is compared with
  when something later looks wrong. Both are read strictly now, as a snapshot reads them:
  no list, or an id that is not a number, is an error, exit status 2, and no file is
  written.

## 2026-12-07

- **A failed `trips review` or `series review` no longer removes a file that is not
  its own.** When writing the list and its page failed, the files this run had made
  were removed, and a file was taken for this run's own by its device and inode
  alone. A filesystem can give a freed inode to the next file at once, so a file put
  in the list's place by something else could be removed as ours. A file is now
  known by its size and time of writing too.
- A plan's drift check now covers an op on region 0. `validate` accepted 0 for a
  region id and `apply` would write it, but the check of what changed since the plan
  was made skipped it, as 0 reads as false. No real region has that id; the gap is
  closed all the same.

## 2026-12-06

- **Meta glasses can count.** Photos and videos that the Meta AI app imports from
  Ray-Ban, Oakley and other Meta glasses are an origin of their own, `glasses`. Before
  this they were `other`, which the reviews never read. `trips review --origin glasses`
  and `series review --origin own-camera --origin glasses` read them now; without the
  flag nothing changes. The glasses have no GPS and carry the phone's position, which
  can be stale, so each one 10 km or more from a photo of your own camera within the
  hour, at travel speed between them, is a conflict and proves nothing. The reviews
  print how many there are, by model.
- **Glasses held harder against your camera.** A glasses shot your camera rejects is
  now `against_camera`, its own reason, and never a flight day or a day beside a jump.
  The rejection covers the whole frozen fix, not only the shot within the hour. In
  `trips review` a glasses shot in another region than a camera photo at the same
  moment, or at travel speed, is rejected however near, and a glasses shot elsewhere
  no longer releases a hold on a stay unless your camera is in that region that day.
  The list, the page, `trips ask` and the plan say how many of a run's photos are of
  the glasses, and when a run rests on them alone.
- A glasses photo is judged by the camera photo nearest to it in time, not by any one
  within the hour: at the gate with your camera beside you, a photo from the air later
  no longer rejects it.
- A trips list made with `--origin glasses` before this is refused: it judged its
  glasses by other rules, and may offer a glasses photo your camera rejects as a day
  beside a jump. Run `trips review` again.
- `series review --origin other` used to read Meta glasses too, for they were `other`.
  It no longer does: add `--origin glasses` to get them back.
- `export --out` makes the directory it writes into.
- For anyone changing the package: `cli/main.py` is split into `cli/common.py`,
  `photos.py`, `account.py`, `reports.py`, `plans.py`, `undo.py`, `series.py` and
  `trips.py`, with no change in what any command does or says. The entry point is still
  `wanderfill.cli.main:main`. Code that imported a helper from `cli.main` imports it from
  its module now, and a test patches `_client` and `DEFAULT_WORKDIR` on `cli.common`.

## 2026-11-25

- **Older photos from your own camera count again.** Until about 2024 Photos did not
  record which app saved a photo, but it did record that a camera of one of your
  devices took it. Such a photo is now `own-camera`, unless something marks it as
  shared. Before this, `trips review` (which reads your own camera only) could see
  almost nothing from 2019 to 2024. AirDrop, other apps and shared photos are
  unchanged and stay out of it.
  The library knows only that a device on your iCloud account took the photo, not
  whose device it was. So `trips review` and `series review` now print the camera
  models they counted this way, year by year. If a model was not yours,
  `--no-capture-source` turns the rule off.

NomadMania changed three things under the package. Each is written down here
and checked against the live API on 2026-11-25.

- **ATLAS replaced UN+.** On 11 November 2026 NomadMania replaced UN+ (265
  "UN countries and territories") with ATLAS, 137 "Additional Territories,
  Lands and States" that contain no UN member. UN is the 193 members.
  `wanderfill share` now draws ATLAS: `score_atlas` out of the profile's own
  `atlas_count`. It refuses a profile that lacks either. The API still returns
  `score_unp`, but the site no longer shows UN+, so the card leaves it out.
  `Stats.un_plus` and `Stats.un_plus_total` are now `Stats.atlas` and
  `Stats.atlas_total`, and `stats.json` changed with them. The `UN_PLUS_TOTAL`
  constant is gone.
- **The website stopped asking for Visit Quality**, starting with the trip
  entry of December 2025: "transit is not a visit". The API still stores and
  returns a quality on every visit. `QUALITY`, `MARKS_REGION_FROM` and
  `not_counted` behave as before. AGENTS.md §5 and the client docstring now say
  that the scale belongs to the API and the page no longer shows it.
- **The server placed some ticks itself.** When regions were split in 2022, a
  tick on the old region moved to the first-named new region. AGENTS.md §6a
  now tells you to list those regions before a verification and hand them to
  `evidence`, as a report. We found no published account of how visits moved in the
  2026 revision.
- The catalogue holds 1381 regions. Nothing in the code hardcodes that number:
  `share` and the rest read it live. The docs now give the date it was read.

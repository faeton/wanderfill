# Series, DARE, KYE, TCC and countries

Required instructions for the matching task, continued from [AGENTS.md](../../AGENTS.md). Read the relevant guide in full before acting; the root rules still apply.

Read sources-and-api.md, evidence.md and trips.md's Asking in the conversation section before reviewing. Read applying.md before writes, and trips.md's Undoing section before deletion.

Numbered section references (such as §5 or §7) use the [root section index](../../AGENTS.md#task-guides); guide filenames are relative to this directory, and code/data paths are relative to the repository root.

---

## 6. DARE, series and the side-lists

**DARE** is a binary flag per area, no dates and no counts:
`quickEnter/updateMQP {region: <dare_id>, visits: 1}`. `mark_dare` only ever
sends `1`; `0` un-marks and lives in `unmark_dare` / `wanderfill delete dare`,
one area per run, under rule 2.
Match areas by point-in-polygon against `tiles/dare/`. Beware:
`get-regions-mqp` returns `visited` as *the area's own id as a string*, not a
boolean — `"1142"` means visited, `"0"` means not. Use
`maps/get-visited-dare-ids-simple` instead.

**Series** (69 of them, including UNESCO WHS = id 22 and World Capitals = id 1) live
on the legacy surface:

```
read   POST /ajax/V2/
       action=getData & type=seriesSingle & id=<series> & lang=en & token=<token>
       -> { title, items2:[…], visited:[ids], score, max, isos }

write  POST /ajax/my_series/
       action=toggle & item=<object> & state=0|1 & series=<series> & token=<token>
       -> the literal string "OK"
```

The read returns no coordinates. Get them from `tiles/series2/` where every
object of every series is a Point carrying its own `id` and its `series_id` —
so one tile harvest geocodes all 69 series at once. The layer is not decimated
between z9 and z15 — but it **is** below that, so do not read "use a coarse
zoom" as licence to go coarser still: a global z4 sweep found 31 of the 211
World Capitals, where z6 found 113. **z9 is the only zoom shown to be complete**
— harvest there, and cut the cost by fetching only the tiles the track actually
passes through rather than the globe.

**Series need more caution than regions.** A day-level track puts one point per
city; being within a few kilometres of a monument is evidence of being in the
area, not of having seen the thing. Grade candidates by distance, show the user
the counts at several radii, validate recall against what they have already
ticked by hand, and let them choose the threshold. Do not pick it for them. That is about a shortlist
from a track. For series from photos, next, a radius only filters the list: it is never
a yes to the items inside it, whoever chose it, and each item has its own answer.

A visit ticks nothing in a series. When a plan's visits or trips go on, `apply` ends with the
`series review` command over the days they cover (owner, 2026-12-06): run it then, so that the
items near new regions are asked about and not forgotten. It is a hint and suggests no item.

**Series from photos are answered by the owner, on the page**, as trips are (§5,
owner 2026-12-15): open the page and take the `series-answers.json` it downloads. The
conversation ("Asking in the conversation", §5) for a few items as a questionnaire
(y / n / q fit the question tool), or if the owner asks for it. No
command here writes to the profile:

1. `wanderfill series review --since DATE` reads the photos, the tiles and the live
   series, and writes a page and its list into `review/`. Read out the counts it
   prints, the recall, what was left out and the tiles that were not read. Exit 3
   means the list is incomplete: say so, and run it again before planning. `plan`
   refuses such a list. A plan from it is allowed only if the owner, told that it is
   incomplete, wants it, for the answers are to what was shown: then `series plan
   --incomplete-ok`, which the plan records and `show`, `check` and `apply` print.
2. **Open the page for the owner** (`open <review>.html`) and wait for the
   `series-answers.json` it downloads; do not restate the items in chat. Only for a few items,
   or if they ask to answer in the conversation: `wanderfill series ask LIST [--series ID]
   [--answers FILE]` prints the items that take an answer with what the page shows of
   each; write each reply with `wanderfill series answer LIST ANSWERS --said "<their
   reply, verbatim>" --item SERIES:ITEM=y|n|q`. Never fill an answer in, edit the list,
   write the answers file any other way, or suggest an answer: rule 7. An item with no
   answer is not a "no" and not a "yes", and "I don't remember" is final: do not ask
   about it again. A later list may show such an item again. Ask about it as it is: do
   not leave it out, do not turn the old answer into "no", and do not carry any answer
   over to it.
3. `wanderfill series plan LIST ANSWERS --series ID` makes the plan for one series.
   Only "I was there" becomes a tick. One series per plan and one approval per series,
   rule 5: show it with `show -v`, then `check`, then a yes to that series. An
   item that is ticked by now is dropped and named, also if its name has changed. A
   refusal (another account, another list, an item that is gone, or one that is not
   ticked and has another name now) means a new `review`, not a repair of the files.

What the marks on an item mean. They are facts for the owner, not grades for you.
`thin`: one photo, or none within a kilometre. `conflict`: a photo of that day, here,
is at one end of a jump nobody makes, so a coordinate is wrong. `one spot`: on two days
or more every photo has exactly one coordinate, as a false or a stale position does.
`fast`: photos near were taken at travel speed, and do not count. Within a series the
items with `conflict` or `one spot` come last, and of the airports the thin ones come
after the others and before those. The ticked airports with no photo near are named: they
show what the list misses, and are no questions.

What the flags mean. `--origin` other than `own-camera` lets in photos that may be
somebody else's, so only when the owner asks. `glasses` is the owner's Meta glasses,
through the Meta AI app: theirs to turn on, for trips and series alike. Each glasses
photo carries the phone's fix, and is judged by the photo of the phone's own camera
nearest to it in time within the hour (the owner, 2026-12-07): 10 km or more from it, at
travel speed between them, it is `against_camera`; so, in `trips review`, is one in
another region than the nearest camera photo strictly inside one, at that speed or the
same moment, however near. The rejection is carried across the
whole frozen fix. It is never a flight day or a jump day, a glasses shot elsewhere does
not release a hold unless the camera is in that region that day, and a run says how many
of its photos are of the glasses: one on the glasses alone has nothing of its own.
Read out the models `review` prints for them, as for the capture source. `--spans` is the owner's file of
stretches that prove nothing (`use: none`) or an airport only (`use: airports`); you
may write down what they say, and do not decide it. `--until` leaves out a stay that
is not over. `--radius` is theirs to choose, and 20 km at most.

`wanderfill series named --series ID --name TEXT --said TEXT` is for a place the owner
named without being asked. `--said` holds their own words and nobody else's, and a yes
to a place you named is not that (rule 7). The name has to match the catalogue letter
for letter. When it does not, do not go looking in the catalogue for what they may have
meant: ask them for the exact name.

In a review, and in any question about where the owner has been, never print or read
out items that no photo is near, not even the nearest, and not from `client.series()`
either. Listing what is near a trip still to come is planning (§6e), and nothing
from it comes back here. The page names one kind of them, the ticked airports
with no photo near, so that its airports are not taken for all of them; the terminal
says only how many, and you read out no more than it does.

**KYE is not a series and has its own module.** "Know Your Earth" is not filled
in promptly from regions or trips — a profile with hundreds of regions can sit at
zero, and one did. But it is **not established that it is purely manual**: hours
after 93 quadrants were ticked, seven more had appeared, six of them boxes the
account has no coordinate inside. Read the count immediately before and after any
write, and do not tell the user nothing else can move it. Read `kye/get-kye`, write
`kye/set-kye {qid, visited:1}`. `0` un-ticks and is a deletion: it lives in
`unmark_kye` / `wanderfill delete kye`, one quadrant per run, under rule 2.

A quadrant is a 10°×10° box, so membership is *arithmetic on a coordinate*: no
polygons, no stale ids, no tolerance to choose. That makes it the cleanest list
on the site, and it removes every excuse for guessing. It does **not** answer
whether a coordinate is a visit, and that is where the whole difficulty moves.

**Grade by speed, not only by count.** A photo from seat 27A sits in a cell as
convincingly as a week on the ground. Compute the implied speed between
consecutive timestamped points and treat a cell whose legs mostly exceed ~200
km/h as an aircraft. That catches two mid-ocean boxes 1,100 km apart 2.5 hours apart, a
flight at 305 km/h, and airport layovers that a point-count test would
wave through. Hold those for the user; do
not reject them, and do not mark them.

**Give `grade` the raw coordinate, not a rounded one.** A phone can repeat one
stale fix for hours in flight, and twelve copies of it look like a day on the
ground. `grade.grade` counts consecutive photos with exactly one coordinate once
and reports how many in `Verdict.repeated`, but only where a coordinate has more
than four decimals: rounded and day-level points repeat anyway and each of them
still counts. Speed is judged only between coordinates that differ, rounded or
not, so standing still does not outvote the flight that follows. A cell held for
a repeated coordinate may equally be a phone lying still, so it is a hold like
the others. Order the photos by `PhotoAsset.taken_utc`; the local clock runs
backwards across the date line.

**TCC is not a series either.** The Travelers' Century Club list has 330
destinations and NomadMania derives almost all of them from your regions — no
endpoint lists those, only `score_tcc` on the profile. The exceptions are the
16 that no region covers (seven Antarctic claims, Akrotiri and Dhekelia,
Lampedusa, Midway, Wake, Lord Howe…), which ride along in
`quickEnter/get-regions` as `data.tcc` rows and are ticked by hand:
`quickEnter/updateTCC {region: <tcc_id>, visits: 1}`. The field says `region`
and holds a TCC id; `mark_tcc` refuses anything not in that list of 16. The page
un-ticks with `visits: -1`, which is a deletion and is not in the client: a wrong
tick has to be undone by the owner on `/regions/`, so ask first. A TCC plan's drift
basis includes the ticked ids, and an unreadable list goes under `unproven`.

Antarctic claims overlap: Argentina 25–74°W, the UK 20–80°W, Chile 53–90°W. A
landing at 64°W is inside all three. Which ones the person ticks is their call;
say where the photos are, not which flags to plant.

**Countries are derived, not stored.** Marking regions updates the country
counts, UN, ATLAS, SLOW and YES automatically. There is nothing to write.

**YES = "Years Elapsed Since"**, summed over 196 countries, lower better. Read
`docs/nomadmania-api.md` before quoting a number, because two things about it are
counterintuitive and both were got wrong the first time:

- It is **batch-computed and lags**. Read it once and a flat value across every
  visited country will look like a broken field; it is the batch not having run.
  Read, write, wait, read again — never conclude from one reading.
- A country marked visited with **no year scores 8**, not the age. So dating an
  old visit makes YES *worse*: break-even is eight years back. Check before
  proposing any backfill, and say plainly that dating is a hedge rather than a
  gain.

---


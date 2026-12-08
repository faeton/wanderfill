# AGENTS.md — running this against a real NomadMania profile

You are an AI agent operating on somebody's real, publicly-ranked travel profile.
Everything you write is visible to a community that cares about the numbers being
honest. Read this whole file before the first request.

Symlink `CLAUDE.md` → `AGENTS.md` so Claude Code picks it up automatically.

---

## 0. The rules that override everything else

1. **Never claim a place without evidence.** No interpolation between two points,
   no "they must have crossed X to get from A to B", no "they were in the country
   so mark the capital". This is a scored competition. An inferred region is a
   fabricated score, and it is the user who gets accused of cheating, not you.
2. **Never delete anything you did not create in this session.** Not visits, not
   trips, not ticks. If something looks redundant, report it and stop. There are
   two exceptions, and only these. The first is `wanderfill delete <kind> <id>`,
   and only when the account owner has named the specific id and said it is
   wrong. One id per run, `--confirm` from them, and the preview shown first.
   "This region looks wrong" is not an id, a list of ids is not one id, and a
   deletion is never a plan op.
   The second, approved by the owner on 2026-11-24, is
   `wanderfill sync-header <trip_id>`. It widens a trip's own dates to span its
   regions, and to do that the server deletes the trip and its visits and creates
   the same ones again, so every id in it changes. One trip per run, only when the
   account owner has asked for that trip id, with the preview shown to them first
   and `--confirm` from them; never as a plan op, never in a loop.
3. **Compute, then plan, then apply — never in one step.** Write a plan file, show
   it, get a human yes, then execute it. No "and while I was there I also…".
4. **The token is a year-long full-power credential.** Never print it, never write
   it into a file that gets committed, never paste it into an issue, a gist, or a
   message to another model. Read it from the environment or the `.env` (§1), and
   keep it there.
5. **Ask before the first write of each kind.** Adding visits, creating trips,
   ticking series, marking DARE, marking KYE, ticking TCC and saving the bio are
   seven different blast radii.
   Approval for one is not approval for the next. Series are not one kind either:
   World Capitals and Art Museums are different questions.
6. **Open every source that covers the year before you write a date.** Not the
   freshest one, not the tidiest one — *all* of them. A date written from a
   source that cannot see that year is unverified, whatever it agreed with.
   User memory is a hypothesis, not a source: a date supplied from recall can be
   contradicted by the archive.
7. **Never propose the missing place, date or route.** Do not show the gap and
   the days either side and ask "so, that country on the 30th?" Ask what they
   independently remember, and treat "I don't know" as a final answer. **A yes
   to a corridor you drew is still your interpolation** — it has a human
   signature on it, which is worse than none, because now it looks sourced.

Rules 6 and 7 exist because 1–5 were all followed and the writes were still
wrong. A plan file, a human yes and a no-delete policy do not stop you from
politely constructing a fabrication.

---

## 0a. The first session with someone new

When somebody opens this repository and says "set me up", "onboard me" or "what
can this do", or asks you to clone it and set them up, take them through these
steps in this order. The website gives a newcomer one sentence to paste, "Clone
https://github.com/faeton/wanderfill and set me up", so every detail below is
yours to know, not theirs to say. Setup writes files on
their machine and changes nothing on their NomadMania profile: nothing is sent to
it until they have said yes to a plan, so the session can end at any step with
nothing written. Carry on by yourself until you need something from them, and say
what the next step is when you stop.

0. **Where you are running.** The commands read the Photos library of the Mac
   they run on, and the token has to stay on that Mac. If you have no shell on
   the person's own Mac (a web chat, a cloud agent, a sandbox with no access to
   `~/Pictures`), say so before anything else. A token pasted to you there
   would be a leak. Tell them to open Claude Code or Codex in a clone on that
   Mac instead (README, "Working with an AI agent").
   If you cloned it at their request, the session began outside the clone and
   this file did not load by itself: work inside the clone from here on, and tell
   them to open their next session in that folder, where it loads on its own and
   they can simply ask for what they want.
1. **Tell them what this is, in three lines.** It is an unofficial client for
   NomadMania's undocumented API. It writes to their real, publicly ranked
   profile. NomadMania may suspend accounts at its discretion, and that risk is
   theirs. Nothing is written without a plan they have read and a yes from them.
   If they came to add places they did not visit, this is the wrong tool (README,
   "Don't use this to cheat"); say so and stop.
2. **Install.** Check whether `.venv/bin/wanderfill --version` runs. If not, find
   a Python 3.10 or later. On a Mac, `python3` is usually Apple's 3.9, which is
   too old, so try `python3.13`, `python3.12`, `python3.11` and `python3.10`
   (`--version` on each) before `python3`. If none is there, stop and send them to
   the website's "Get started" step 3 (the python.org installer, which they run
   themselves); a missing git is step 2 there (`xcode-select --install` opens a
   dialog only they can click). Then run
   `<that python> -m venv .venv && .venv/bin/pip install -e ".[all]"`. Use
   `.venv/bin/wanderfill` for every command after that: an activated shell does
   not last from one of your commands to the next. The package is not on PyPI:
   `pip install wanderfill` installs nothing, or somebody else's package.
3. **The token, without it passing through you.** It is a full-power credential
   valid for a year (§1). Do not ask for it in the conversation. Give them the
   README's "Getting a token" steps to run themselves:
   - in the browser console on nomadmania.com, logged in:
     `copy(localStorage.getItem('token'))`. That puts the token on the clipboard
     without showing it.
   - on macOS, Keychain, or a new `.env` in this directory:
     `(umask 077; set -C; printf "NM_TOKEN='%s'\n" "$(pbpaste)" > .env)`,
     then `pbcopy < /dev/null`. The file is private from the moment it is
     created, and `set -C` refuses to overwrite an existing `.env`. If one
     exists, tell them; whether to replace it is their call. In Claude Code they
     can type `!` before the command to run it here: the output goes to the
     file, and the command line holds no token. Elsewhere, they paste it into
     `.env` with an editor and `chmod 600 .env`.

   If they paste the token into the conversation anyway, say so plainly and tell
   them to rotate it (§1). Never `cat .env`, never echo `$NM_TOKEN`, and never
   put the token on a command line you write.
4. **`.venv/bin/wanderfill whoami`.** Read out the account it names and ask
   whether it is theirs. Every plan is bound to that id. If it is not theirs,
   stop. If the token is refused, they were probably logged out when they copied it.
5. **A snapshot.** `.venv/bin/wanderfill export --full --out workspace/profile-YYYY-MM-DD.json`,
   with today's date. It is read-only and slow, and it is what to compare
   against if anything later looks wrong. Call it a snapshot, not a backup:
   trips' own records, series, KYE and TCC are not in it, and nothing restores
   from it. `workspace/` is gitignored, and the file stays on their machine.
6. **Their sources, in their words.** Ask what location history they have and
   which years each source covers; §4 says why the years matter. Then tell them
   what each kind of source can do:
   - **the Photos library on this Mac** is where `trips review`, `series review`
     and `evidence` take their photos from, and the only place. Beside it they
     read the profile, and `trips review` a track if given one. It may need Full Disk
     Access for the terminal app (System Settings → Privacy & Security); a
     permissions error when the library is copied means exactly that. Photos
     taken on a phone are in it only once iCloud has synced them to this Mac.
     With "Optimize Mac Storage" the coordinates are local and most originals
     are not; that matters for `evidence`, not for the regions.
   - **a track** (CSV `date,lat,lon[,place]`, GPX or GeoJSON) is read by
     `history`, by `trips review --track` beside the photos, and by `sweep`.
     It never makes a plan on its own. Immich and Google Timeline are not read
     directly; a CSV export is the way in.
   - **no Photos library** (another computer, or photos kept elsewhere): `whoami`,
     `export`, `state`, `share` and `history --no-photos` work. Nothing that
     writes does, and nothing is written from memory alone (rule 6). Say so plainly.
7. **What they want.** Offer what their sources allow, unranked, and let them pick:
   - **the stays on their photos, made into trips:** `trips review`, §5;
   - **series ticks** (UNESCO, capitals and the rest) **near their photos:**
     `series review`, §6;
   - **a proof dossier** for verification: `evidence`, §6a, read-only;
   - **travel history** for a visa form, ESTA or a tax year: `history`, §6c,
     read-only;
   - **a card of their numbers:** `share`, §6b, read-only.

   For the reviews, `evidence` and `history`, the dates are theirs to choose. For
   a first review, suggest a short window they remember well, so that there are
   few questions and they can check them against what they remember; do not
   choose the window for them. KYE, DARE and TCC have no review command: if they
   ask, §6 covers them, and a plan for them is not something to improvise in a
   first session.
8. **Before the first question, say how writes go.** Trips and series follow the
   same steps: review, then questions in the conversation (`ask`, then `answer`
   with their reply verbatim), then `plan`, `show -v`, `check`, their yes to that
   plan, and `apply --confirm`, which reads the server back. Each kind of write
   needs its own first yes (rule 5). `delete` and `sync-header` are not part of
   this: each takes one id the owner names, shows a preview, and needs their
   `--confirm` (rule 2). Before you ask for any quality or date, tell them three
   things that surprise people: a transit (quality 1) is stored but does not mark
   the region (§5); dating an old country's visit can make YES worse (§6); a stay
   is written only after it has ended (§5).

Keep it plain. Somebody being onboarded has not read this file, and the rules
above are the agent's to follow, not the user's to learn. Explain a rule when it
changes what they are asked or what they will see.

---

## 1. Getting authenticated

There are two token conventions on this site and you need the same token for both.

Ask the user to run this in the browser console on `nomadmania.com`:

```js
copy(localStorage.getItem('token'))
```

It copies the token to the clipboard without showing it, so it never has to be
on screen or in the conversation; §0a step 3 and the README say where they put
it from there. It is a UUID-shaped bearer valid for a year. Put it in the environment as
`NM_TOKEN`, or in a `chmod 600` `.env` beside the repo — `wanderfill` reads the
environment first, then `.env`, and stops at the repository root. Nowhere else.
Do not offer to log in for them — that means handling a password, which you must
not do.

If a user pastes a token into the conversation, say so plainly and tell them to
rotate it by logging out and back in. It is in the transcript now; nothing you
do afterwards takes it back.

If the browser shows them logged out, they can log in to the site again, or
write the token back into `localStorage` and a `token` cookie and reload. That
is theirs to do in their own browser, not yours.

**Verify before doing anything else:** `wanderfill whoami`. It reads the token
from where the person put it, names the account and where the token came from,
and keeps the token off every command line. It asks
`user/status-quick`, not `status`. The latter returns only
`{result, status, admin}` with no account id at all, and the account id is what
a plan has to be bound to.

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

## 5. Writing regions, visits and trips

### The data model

A region has many visits. A visit is either standalone or owned by a trip, and
**both count toward the region's visit total.** Quality is 0–6 and **0 is "no
visit", not transit**: 0 no visit, 1 transit, 2 minimal visit, 3 good visit,
4 worked here, 5 lived here, 6 travelguru. Sending 0 believing it means transit
writes a downgrade that looks deliberate; `QUALITY` in `client.py` is the list.

**A transit does not mark the region.** A region whose best visit is quality 1
has the visit and is still absent from the visited list and the region total:
two adds, at quality 2 and quality 1, moved one profile's count by one. Say
that at plan time, before the user picks a quality, not after the count comes
back one short. `verify()` reports it as `not_counted`, for a standalone visit
and for a region inside a trip alike.

**The site no longer asks for a quality; the API still stores one.** Since the
trip entry of December 2025 the website shows no Visit Quality section for 2025
trips ("Visited or Not Visited", and transit is not a visit), while
`get-visits-to-region` still returns `quality` on every record and `add-visit`
still takes it. So the scale above is still the API's, and a profile edited on
the website may carry whatever the site sends in its place. Read it; do not
assume it was chosen.

### The five traps, in the order you will hit them

**`quickEnter/add-visit` auto-creates a single-region trip with an empty
description.** You cannot turn this off. Record the trip id it produces so the
debris is reconcilable later.

**`quickEnter/update-visit` replaces the whole record.** Any field you omit is
overwritten, not preserved. Always read-modify-write, and take `max()` of the
existing qualities so an update can never downgrade a "lived here" to a
"good visit".

**`update-visit` leaves the trip's header behind.** It moves a trip-owned visit
and not the trip's own `date_from` and `date_to`, so a stay written early and
extended later reads shorter on the trip than on its region. Nothing edits that
header in place: `trips/update-trip` *replaces* the trip, so the old one and its
visits are deleted and the id of the trip and of every visit in it changes. So
**write a stay only after it is finished.** For one that was not,
`wanderfill sync-header <trip_id>` is rule 2's second exception (see "Undoing,
when the owner asks"). It refuses to shorten a header or to send a row whose
dates are not its visit's, and it is not a plan op. A header that lags is a
thing to report, not a reason to run it.

**`trips/new-trip` requires a field it never reads.** Send *both*:

```python
payload = {
    "description": "",
    "date_from": start.isoformat(),
    "date_to":   end.isoformat(),
    # the server checks this key exists before it reads regions_json;
    # the website itself sends "[object Object],[object Object]" by accident
    "regions": ",".join("[object Object]" for _ in regions),
    "regions_json": json.dumps(regions),
}
```

**Trips plus existing standalone visits double-count.** If every region already
has a standalone visit and you then create trips covering every journey, the
totals inflate by the number of first visits. Either the trips own everything
(requires deleting the standalone records — usually forbidden), or each region's
*first* journey stays standalone and only *repeats* go into trips. Pick one,
state the trade-off, and say plainly what it costs: in the second option some
trips list fewer regions than the journey really covered. **This is about journeys
whose regions are on the profile already.** A journey whose runs overlap no existing
visit goes into one trip, first visits included; nothing is counted twice, for there
is nothing to count it with.

### Undoing, when the owner asks

There is one path off the profile, and one command that replaces (the end of
this section): `wanderfill delete <kind> <id>` with kinds
`visit` (needs `--region`), `trip` (takes its visits with it), `region`
(`set-not-visited`: every visit on it, needs `--all-visits`), `dare` and `kye`.
Each shows a preview (which says so, and exits 2, if an open or unreadable journal
entry would refuse it), sends nothing without `--confirm --reason "..."`, journals
an `open` entry carrying the full record to `deletes-<account>.ndjson` before
the request, and reads the server back. Prefer `visit` over `region`: the
narrowest cut that fixes the mistake. A trip-owned visit needs
`--allow-trip-owned`, because it leaves the trip too, and `add_visit` cannot
put it back *into* that trip afterwards.

What the read-back accepts is narrow on purpose. A trip is gone only if
`get-trip` fails with exactly `Unauthorised.` **and** the year's listing no
longer carries it; a response with the list field missing is an error, not an
empty list. An entry closes by itself on the refusals that close an apply's (§7),
a 403 on the write included. If proof fails, or the answer is lost, it stays open
— and **any** open entry, in a delete journal or an apply's, blocks every further
deletion and apply for that account until the owner has read the server and
closed it by hand, by appending a `done` line with that key (and an `error` if
the write did not land: a plain `done` means it did). The tool never rewrites a
journal, and neither do you: do not close one for them.
None of this is in the plan model, and it must not be: a plan is what the tool
computed, and a deletion is what the owner decided.

`wanderfill sync-header <trip_id>` is rule 2's second exception. It removes
nothing for good, but the server deletes the trip and its visits and creates new
ones, so every trip and visit id in it dies and any saved plan naming one has to
be rebuilt. Raising it with the owner means showing them the preview first, as
with `delete`: run it without `--confirm`, show what it prints, and stop. It
shares `delete`'s journal, lock, open-entry block, `--confirm` and `--reason`;
its `open` entry carries the whole trip and every visit in its regions. The
preview makes every refusal that reads can find, and the write refuses if the
trip is not the one that was shown. A refusal, `ERROR`, 403 or any other, closes
its entry only if the trip, its visits and the listing of its years then read as
they did before, because the save is a deletion and a creation and a refusal can
come from between them; any other trip that changed leaves it open too. What it
prints at the end, old id to new id, goes into the record. If it could not prove
the save, show the owner the replacement candidates and the journal path it
printed: it is not run again, and nothing is written to repair it.

### Trip segmentation is ill-posed — say so

For a continuously nomadic person there is no home to return to and therefore no
natural trip boundary. Do not pretend otherwise. What works:

- home = the modal region for that calendar year
- a trip is a run of away-days; a gap of more than N days ends it
- a hard cap on trip length, or single "trips" run to 465 days and 101 regions

Sweep the parameters, show the user the resulting trip counts at each setting,
and let them choose. Record the chosen parameters in the plan.

That is `segment` and `wanderfill sweep`, on a day-level track. For photos use
`wanderfill trips review`, next. It asks for no home by default and has no cap: it shows
the stays, suggests where a trip may end, and the owner answers. `--home ID[:FROM[:TO]]` is
the owner's to give: a stay whose days on the ground are all inside a range they gave (a
flight day beside it does not count) takes no answer and
ends a trip and starts the next. The region and the dates are their words, never read from
the photos or from `homebase` (the command prints that one as a hint and applies nothing).
A stay partly inside a range is asked about as any other, and named.

### Trips from photos are answered by the owner, in the conversation

As for series. No command here writes to the profile, and the plan has `create_trip` ops
and no others. The project is driven from the conversation: ask there. The page that
`review` also writes is for an owner who asks for it, or for a list too long to ask
(below). Both make an answers file of one form, but the page saves a whole file of its
own and does not read one: do not save the page over a file `trips answer` wrote.

1. `wanderfill trips review --since DATE` with `--track FILE` for every day-by-day
   track that covers those dates (rule 6), or `--no-track`, which is the owner saying
   that there is none. It reads the photos, the map, the visits and the trips, and
   writes a page and its list into `review/trips/`. Read out what it prints: the runs by
   status and reason, the gap table, what was left out, the sources with their first and
   last day, the trips that are there already, the tiles not read. Run `evidence` first
   (6a): a region with a thin run is one the owner may be asked to prove. Exit 3 means
   that something was not read (a tile, a photo's place, a row of a track) and the list is
   incomplete: say so, and run it again. `plan` says it once more. A
   plan from an incomplete list is allowed only if the owner, told that it is, wants it.
2. **Ask the owner, in the conversation.** `wanderfill trips ask LIST [--answers FILE]`
   prints what still takes an answer, by group, with the facts the page shows; `--json`
   is the same for you. Put those questions to the owner as "Asking in the conversation"
   (below) says, and write each reply with
   `wanderfill trips answer LIST ANSWERS --said "<their reply, verbatim>" --run ID=Q
   [--words ID="<their words>"] [--out ID=DAY] [--in ID=DAY] [--cut ID=cut|same]`.
   Never fill in an answer, a word, a cut or a date that they did not give, never edit
   the list, and never write the answers file by any other way than `trips answer`:
   rule 7. Blank is not "no" and not a quality: it holds the whole trip it is in. "I
   don't remember" is final: do not ask about it again.
3. `wanderfill trips plan LIST ANSWERS` reads the profile again and makes one plan. Show
   it with `show -v`, then `check`, then the owner's yes to this plan, then `apply`.
   One kind, trips, and one approval (rule 5). It prints how many regions will be marked
   and how many visits will only be stored: say both before the yes. A refusal (another
   account, another list, a visit or a trip over the same days that is not as the list
   shows it; a trip with no dates is over no day and refuses nothing) means a new `review`, not a repair of the files. It refuses more than 50
   region visits; `--max-rows` is the owner's to say.

A run is days of photos strictly inside one region, taken on the ground by the owner's
own camera (and their Meta glasses, with `--origin glasses`) with a clock that can be
the local one. It is not a visit: only the profile
and the owner know those. Every other photo proves nothing and may still stand between
two days.

**Flight days.** One day beside a run, at each end at most, is in it if it has a photo at
speed strictly inside the region, and nothing was seen elsewhere in between: the airport.
It can be a day too many, after a night flight with a position that is still the old one,
so the page names the day and the owner can leave it out. A day with photos beside an
impossible jump only is out, for such a photo is the old place as often as not; the owner
can include it, where the stay with it would pass every check. Whether either was a day
there is the owner's alone: do not answer it, do not press "Leave this day out" or "Include
this day", do not say which is likelier, and do not pass `--no-flight-days` unless they ask.
Read out both counts. Neither button releases anything that holds a run.

What holds a run, and what releases it:

| reason | what it means | released by |
|---|---|---|
| `open` | no photo on a later day shows them in another region, so the stay may not be over | their words, or a later review |
| `brief` | one photo, or all within 15 minutes, or all at one coordinate | their words, or their answer 1 (transit) |
| `layover?` | under 24 hours, with a fast photo before and after | their words, or their answer 1 (transit) |
| `undated` | a visit of the region with no date, or only a year, may be this one | their words, that say why it is another visit |
| `overlap` | it shares a day with a visit that is there | nothing |
| `continuation` | nothing shows that they left between it and a visit or another run | nothing |
| `not read` | a map tile on one of its days or beside them did not arrive | a new review |
| `stale map` | a region that is not in the catalogue, on those days | a new review |
| `across` | it goes over `--since` or `--until` | a new review with other dates |
| `clock` | its photos have two clocks over 12 hours apart | nothing: words cannot correct a date |

The words are the owner's own and unprompted. Do not write them, improve them or offer
any. Do not ask leading questions about a held run: not "so you had left by then?", not
"that was another visit, was it not?". "Is there anything you want to say about it?"
and the reason it is held are all there is to say. What nothing releases goes on by hand,
or waits.

**Finished stays only.** An `open` run goes into a plan on their own words that it is
over, and not because the trip would look better with it: a stay that is extended later
leaves its trip's header behind (above). A layover is theirs to judge: some count one,
most do not. Do not cut or join anything for them either: where a new trip starts is
theirs to answer. A boundary they leave blank is the same trip, suggestion or not: the
owner said so on 2026-11-26. Their answer 1 (transit) releases a run held only for
`brief` or `layover?` without words, also their rule of that day; any other reason with
it, `undated` or `open`, still needs words, and so does any other quality.

**A region is in a trip once.** Two stays in one region with other regions between them are
two visits. A journey through one hub (A, B, A) is not made until the
owner cuts somewhere between the two stays in A, also where nothing suggests a cut. The
owner picks where; do not pick it for them, and do not propose a place.

### Asking in the conversation

What the page does, a conversation can do, on the same terms. These hold for trips and
for series alike.

- **The facts `ask` printed, and no others.** Not the gap and the days either side, not
  where the camera was next, not what is likely: rule 7.
- **Every option equal.** Qualities 1–6 with the site's words (below 2 the visit is stored
  and the region is not marked), `no`, `?`; for series y / n / q. Nothing marked
  "(Recommended)", nothing preselected, no order but that one. A question tool with
  options may be used on those terms; its free-text field is where words go.
- **Group them.** One group (or one series) at a time, with a few stays in one question,
  so that one reply such as "Aldmoor 3, Berrow 2, the airport no" answers them all. If a reply does not say
  plainly which answer goes with which stay, ask again; do not match it yourself.
- **Their words, verbatim.** `--said` is the whole reply as they wrote it, and
  `--words` the part of it that says why a held stay is released: their text, not a
  summary of it, and not a sentence of yours that they agreed to.
- **Until nothing is missing.** `ask --answers FILE` keeps a stay on the list while its
  answer lacks something (`missing`: the answer, or words for a held quality), and keeps
  every cut not yet answered. Ask the place before a stay that may not be over
  (`between_groups`) too: blank there is a new trip until the owner's words on that stay
  join it. `ask` exits 3, in `--json` too (`complete: false`), when the list is incomplete.
- **A change of mind** is `--replace`, and changes only the fields given. Every reply is kept
  in order; do not remove one.
- **A long list.** More than about twenty questions: say how many, and let the owner
  choose between a narrower `--since`/`--until`/`--focus`, several sittings, or the page.
  Do not choose for them.

`--gap-days`, `--fast-kmh`, `--spans`, `--until`, `--home`, `--origin` and `--focus` are theirs to
choose, as for series. With a larger gap more days without a photo are inside a stay, and
the gap table says what that changes. `--focus ID[,ID...]` is the regions they named: the
page then shows only the trips with a stay there, whole, neighbours included, and the trip
before one that starts at an open stay, since words on that stay would join the two. What
is not shown takes no answer and holds none of the trips shown. Do not pick the regions
for them.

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

**Series from photos are answered by the owner, in the conversation**, as trips are
("Asking in the conversation", §5). No command here writes to the profile:

1. `wanderfill series review --since DATE` reads the photos, the tiles and the live
   series, and writes a page and its list into `review/`. Read out the counts it
   prints, the recall, what was left out and the tiles that were not read. Exit 3
   means the list is incomplete: say so, and run it again before planning. A plan from
   an incomplete list is allowed only if the owner, told that it is incomplete, wants
   it, for the answers are to what was shown.
2. **Ask the owner, in the conversation.** `wanderfill series ask LIST [--series ID]
   [--answers FILE]` prints the items that take an answer with what the page shows of
   each; write each reply with `wanderfill series answer LIST ANSWERS --said "<their
   reply, verbatim>" --item SERIES:ITEM=y|n|q`. Never fill an answer in, edit the list,
   write the answers file any other way, or suggest an answer: rule 7. An item with no
   answer is not a "no" and not a "yes", and "I don't remember" is final: do not ask
   about it again. A later list may show such an item again. Ask about it as it is: do
   not leave it out, do not turn the old answer into "no", and do not carry any answer
   over to it. The page `review` writes is there if the owner asks for it.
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

Never print or read out items that no photo is near, not even the nearest, and not
from `client.series()` either. The page names one kind of them, the ticked airports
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
- Attribute exhibits against the **live tiles**, and carry the
  nearest-polygon flag through to the output. Offering a photo taken across a
  border as proof of the region on this side of it is precisely the accusation
  the whole protocol exists to avoid.
- **"could not be read" is not "nothing there".** Photos whose map tiles did not
  arrive are in no grade. Run it again before telling anybody a region is thin
  or has nothing.

---

## 6b. Sharing — the one output aimed at a feed, not the server

`wanderfill share` draws the UN / ATLAS / NM numbers, rank, DARE, KYE and a map
of marked regions as PNG cards. It is **read-only on the server side** and
needs no plan: the numbers are the server's own counts, read from the same
endpoints the site uses, and the map is the visited id list painted onto the
public tiles. Nothing here derives a visit, and nothing here posts anything —
the user does that, afterwards, themselves.

Two things to hold to:

- **Never make a card from anything but the live profile.** Not from a plan
  that has not been applied, not from a draft count, not from "what it will
  be once the batch runs". A picture of an unapplied plan is a claim with no
  server behind it.
- **Quote the profile's own numbers; never recompute one.** Every figure on
  the card is `score_*` from `profile/get-profile-data {profile_id}`, the
  request the profile page makes. UN is the 193 member states. ATLAS
  ("Additional Territories, Lands and States", 137 on launch) replaced UN+ on
  11 November 2026 and holds no UN member; its score is `score_atlas` and its
  size the profile's own `atlas_count`, both read, never remembered. Neither
  is the 196 rows of `slow/get-slow-app`, which is the SLOW/YES list:
  counting visited rows of the 196 printed 104 for a profile whose page said
  121 UN+. The API still answers `score_unp` after the site dropped UN+; a
  field that is still there is not a list that is still shown, so it is not
  on the card.

## 6c. Travel history — answering a form somebody else wrote

`wanderfill history` answers questions from outside NomadMania: visa forms,
ESTA, tax residency, residence and citizenship applications, and plain "where
was I in March 2024". It is **read-only on the server** and needs no plan. Use
it when somebody pastes a form question and asks you to help answer it.

**The asymmetry flips here.** Everywhere else in this file the danger is
claiming too much. On a visa form the danger is leaving something out:
omission is "deception", and a UK refusal for deception can carry a ten-year
ban. Rules 6 and 7 still hold in full — nothing gets invented either. So the
whole job is presenting uncertainty, never resolving it.

**1. Quote the question, then map it — out loud.** Pick the query by the unit
the question asks for, and show the person the command *and* the expanded
groups before showing them the answer. They are checking the mapping as much
as the result: whether "EU/EEA" in their form includes Switzerland (it does not
— that is `efta`), whether "the last ten years" means from today or from the
application date.

| the form asks | query |
|---|---|
| countries visited, with dates | `history trips --since 10y --exclude …` |
| first trip to each country | `history trips … --first` |
| "have you been to X since …?" | `history check --countries X --since …` |
| days in a country in a tax year | `history days --year … --tax-year …` |
| time away from one country | `history absences --home …` |
| where was I in a period | `history where <period>` |

Groups: `eu`, `eea`, `efta`, `schengen`, `cta`, `uk-form`, `vwp-restricted`,
`five-eyes`, `gcc`, `asean`, `mercosur`, `cis`, `commonwealth`, `un`, `un+`.
They mix with ISO codes and names, and `-` subtracts: `eea,ch,uk,us,-ie`.
Membership changes — Croatia joined Schengen in 2023, Bulgaria and Romania in
2025 — and every output prints the `as_of`. If the form's window predates a
change, say so.

**2. Never drop a row to make the answer tidier.** Three kinds look droppable
and none of them are:

- **CHECK** — a profile visit with only a year, or no date. Present it. Ask
  what the person independently remembers; "I don't know" is a final answer,
  and the form then gets "approximately" or the year, not a date you chose.
- **probably overflight or transit** — seen only at aircraft speed. Some forms
  count an airside layover, most do not. That is the person's call.
- **territories** — the Canaries, Hong Kong, Bermuda. Kept by default even
  when the sovereign is excluded. Whether the form counts them is the
  person's call.
- **unmapped** — a region the live data ties to no country. Greenland, French
  Polynesia and Somaliland carry no second flag, so they print as
  `unmapped: Greenland – …` rather than under Denmark, France or Somalia, and
  `--territories sovereign` does not fold them in. Read every unmapped row
  against the question: ESTA asks about Somalia, and Somaliland will not
  answer to that name. Antarctica and the poles are unmapped because nobody
  owns them.

**3. Never fill an open edge.** "Entered between Mar 3 and Mar 9" stays a
range. Do not ask "so, the 5th?" — that is rule 7, and a yes to a date you
proposed is still your date. `bridged` days are labelled for the same reason:
they are a reasonable reading of a same-country gap, not an observation, and
the person should know which days are which.

**4. Read the coverage line before saying "no".** `check` prints "no evidence
in sources covering 2018 → 2026". If the question is about 2011 and the
library starts in 2018, the honest answer is "the sources cannot see that", and
you say so. A source that cannot see a year is not evidence of absence (§4).
**"Not read" is not "no evidence".** When a map tile did not arrive, or
`--no-resolve` skipped the point, the day is *not read*: not present, not away,
not "no data". Every query lists those days on their own, a placed day with an
unread point on it included, and while there is one in the window `check`
answers CHECK instead of "no evidence", `days` gives no "under 183", `absences`
marks the run "not settled", and a trip beside one has no exact edge. Run it
again, without `--no-resolve`, before copying anything to a form. Do not answer
around those days, and do not ask the person to fill them in (rule 7).

**5. Disagreement is a report.** When the profile and the photos give
different dates for a trip, show both. Correcting the profile is a write and
goes through §7 — it is not something to do on the way to a visa form.

**Every day inside a dated profile visit counts as observed**, whatever the
photos say about that day. One profile visit spanned twelve days across two
airport transits; `history` counted every one of them while the camera spent
ten in other countries. For a visa form that errs toward listing; for `days`
it inflates a tax count. Do not lean on the `agree` / `disagree` column to
catch it: that compares only the first and last day each source gives, so a
conflict in the middle of a stay still reads `agree`. Photos received from
somebody else count as presence too (§6a). A country that appears for a day or
two inside a stay elsewhere, or a long stay the person does not recognise,
deserves a look at where it came from before it goes on a form.

**6. Do not say "you're fine".** Tax residency, the 183-day test and absence
limits for residence or citizenship are decided by law and by the authority.
Report counts and margins — `days` prints "could reach 183: 175 counted + 12
days with no data" for exactly this reason — and stop there.

**7. Never type into the form and never submit it.** The output is a draft the
person reads and copies. They sign the declaration.

**A form reads the profile live.** The visit cache cannot see every website
edit (a same-year delete-and-re-add leaves its fingerprint unchanged), so the
form queries — `trips`, `check`, `days`, `absences`, `list` — ignore it unless
`--cached` is passed, and only `where` uses it by default. A report that used
it says so in its header; do not copy from one into a form. Never pass
`--cached` to save traffic on a form question.

**8. The output stays here.** `history/` is a dated record of where somebody
slept. Do not paste it into another model, a gist, an issue or a message, and
do not move it out of the gitignored directory.

---

## 6d. The bio — a private marker, and an optional public line

`wanderfill bio show` reads the marker wanderfill keeps at the end of the owner's bio;
`wanderfill bio set` changes it. The marker is one HTML comment of JSON, for state that has
to follow the owner between devices (which one did what, and when): the public profile
strips it, `user/get-settings` returns it. It is private from the public and readable by
anything holding the token: never put a credential in it. `--line` adds one public line
after it; emoji show on the public page, links do not (an `<a>` and a URL print as text).

- The keys, the values and any public line are the owner's call, as in rule 7: say what
  each key will hold before it goes in, and do not write a line for them.
- `bio set` previews by default. Show the owner the preview, then send with
  `--confirm --expect HASH`, the hash the preview printed. A different hash means the bio
  changed since: preview again.
- A save re-uploads the avatar (`/ajax/settings/` deletes it otherwise), several MB on
  every save, and sends no link, name, birth date, home region or privacy field. Never
  write a request to that endpoint by hand: the first one, on 2026-12-07, deleted the
  avatar and sent every link back to review, and `OK` was the answer.
- The server keeps one bio and merges nothing: read, change one key, save, read again.
- The owner's text around the marker is never changed. Two markers, or one that is not
  JSON, are refused, not repaired: the owner fixes it in the site's source view.

---

## 7. The plan-then-apply protocol

Produce a plan file. Show a summary table. Wait for a yes. Then apply.

The plan should record: the ops with their kind, ids, dates and quality; the
evidence behind each one; the confidence; a fingerprint of the live state at
plan time; hashes of the source files; the segmentation parameters; and the
account id it was generated for.

**Which field holds the id depends on the kind, and the namespaces overlap.**
Putting an id in the wrong one is silent: the write goes to the right object
while the snapshot and drift record describe something else entirely.

| kind | id field | namespace |
|---|---|---|
| `add_visit`, `update_visit` | `region` | NomadMania region id |
| `create_trip` | `regions` (a list of dicts) | region ids — **not** `region` |
| `mark_dare` | `region` | DARE area id |
| `mark_kye` | `item` | 10°×10° quadrant id |
| `mark_tcc` | `item` | TCC destination id (one of the 16 hand-entered) |
| `tick_series` | `series` + `item` | series id + object id |

Region 570 and quadrant 570 are both valid and unrelated. Copy an existing op of
the same kind rather than inventing the fields; `regions_touched()` in
`plan/model.py` is the one place that knows this mapping. A region in a trip's
`regions` may carry only `id`, `quality`, `hidden` (0 or 1), and
`year_from`/`month_from`/`day_from`, `year_to`/`month_to`/`day_to`: any other
field would be sent without being in the trip's key, so `validate` refuses it.
The dates are all absent, or both ends at one precision: two full dates or two
bare years.

At apply time:

- Refuse a plan that does not validate, before the first request and before
  `--confirm` matters: `plan.model.validate` checks the schema and, for every
  apply-bucket op, its ids, quality 1–6, dates, and duplicates. `check`, `apply`
  (dry run too) and `show` all print its problems.
- Refuse if the authenticated account id differs from the plan's.
- Refuse if another run holds the account's lock, or if any of the account's
  journals has an open entry or a line that cannot be read. Re-planning does not
  get past this. A directory that cannot be read, locked or put on the disk
  is refused too. The lock and the scan cover the chosen `--workdir` and the default
  `~/.local/share/wanderfill`, if it exists: a journal in a third directory is not
  seen, so keep one account to one `--workdir`. The tool never rewrites a journal,
  and neither do you: the owner appends the `done` line, or repairs the line that
  cannot be read, after reading the server.
- Refuse if live state has drifted since planning — re-plan instead.
- Refuse a trip this plan's journal has done only under the key older versions
  gave it, which left out the regions' dates (`Op.legacy_key`). Neither send it
  nor skip it: read the server back, then rebuild the plan from the live profile,
  without that trip if it is already there. A rebuilt plan whose basis records
  when it was taken has its own journal, and drift compares with what that plan
  saw, so neither would stop a second copy; the next rule stops only one with
  the same full dates. `check` lists the refusal too.
- Refuse a visit, added on its own or by a trip or moved by an `update_visit`,
  whose region and new full dates match another visit already on the profile,
  trip-owned or not, or another op in the plan. `check` lists each one. An update
  that leaves the dates as they are is not compared, so twins that are there
  already can still be edited. Dates an update in the same plan moves a visit
  away from still count as taken. Undated and year-only visits, and dates that
  merely overlap, are not compared: look for those yourself.
- Refuse an op this plan's journal has done whose result is gone from the profile:
  a tick that is not in its list, or a visit added on its own or by a trip whose
  region has none with those full dates. Somebody took it back. It is not skipped
  and not sent: if it is wanted again, build a new plan, with the time it was taken
  in its basis. Updates, undated and year-only visits are not judged. `check` lists
  each one.
- Snapshot everything first, and refuse to start if the snapshot fails. A reply
  without its list, with an id that is not a number, or with a visit that lacks a
  field, is a failure and not an empty profile or an undated visit.
- Read every series, KYE, DARE and TCC list the plan ticks before the first
  write, and never send an item that is already in it: a series tick is a toggle,
  and a repeat may undo it. Such an op is skipped, not journalled, and printed as
  `skip` and as `already ticked, not sent`. The series and KYE lists as they were are in the
  snapshot file under `ticked`.
- Refuse a tick whose item is not in its series now: the same read has the series'
  items, and one that cannot be read refuses too. Ids are compared and names are not,
  so **an item that was renamed is not detected**. An op this plan's journal has done
  is judged by its tick alone, as above. `check` lists each id.
- Cap the number of writes per run.
- Journal every request and its response, including the id of any phantom trip
  created behind your back.
- Rate-limit to human speed: ~0.1–0.2 s between writes, no concurrency on the
  write path.
- **Never retry a write.** A read may be retried; a write that got no answer has
  an unknown outcome, and sending it again is how duplicate visits and phantom
  trips are made. The transport enforces this — writes get one attempt and raise
  `UnknownWriteOutcome`, which leaves the journal entry open on purpose so the
  next run refuses to start until the owner has closed it. A
  redirect (no request with the token follows one: a redirected write is an
  unknown outcome, a redirected read an error), a 5xx, a 408, a body that is not JSON,
  an object without `result: OK` (or without the `trip_id` or `visit_id` a trip or
  an added visit is answered with) and a toggle that does not say `OK` are no
  answer either. Only a refusal
  closes an entry — ours before sending, or the server's own (401/403, another
  4xx, an `ERROR` body); any other exception, a bug in this package included,
  leaves it open.

Then **verify**: `apply` now calls `verify()` itself and writes a `verify-*.json`
beside the journal. Read it. A response saying `OK` is not evidence — both
historical incidents here returned `OK` at the time and were found by reading the
server back. Report the real numbers, including the ones that came out wrong.
`apply` prints every mismatch; `not_counted` lists
visits that are stored but leave their region unmarked. A trip is read back
region by region, by the trip id the server answered: one visit per region,
its planned dates and quality, and no second visit beside it for those dates.
The dates of the trip itself are read too. A region with no dates of its own in
the plan is held to the trip's, and one with a single end (`validate` refuses it
now) end by end: other full dates are a mismatch, and absent or
year-only ones are `unproven`, because what the server stores for such a region
has not been measured.
`unproven` is what the read-back could not establish either way — a list, a
region's visits or a trip that could not be read, or that came back without what
was asked for, or a trip whose id is not known to this run. It
is not a pass; read the server yourself before reporting the write as done.
One thing that cannot be read does not stop the rest from being checked, and
each list, region and trip is read once, after all the writes.

A run that ends early — an error, or Ctrl-C — reads back too: what it wrote, and
what was done or ticked already, with `"partial": true` in the file. `uncertain`
is the op whose journal entry is still open and what the server shows there now,
or null when nothing is open. **It is a hint, not proof, and it closes nothing.**
For a visit or a trip it can only match dates, so "a visit with these dates is
there" may be somebody else's, and "not there" is not a licence to send again:
a human decides. The original error is then raised as it was. Ctrl-C during any
read-back stops the reading: what was not checked is `unproven` as `NOT READ BACK`,
the file is written with `"partial": true`, and the error that ended the run is
raised, not the Ctrl-C, unless the run had finished. The trips `add-visit` makes
on its own are printed and are not an error.

Exit codes of `apply --confirm`: 0 when nothing came out different or unproven
(`not_counted` alone is still 0); 1 on a mismatch, on `unproven`, on a verify file
that could not be written, and on a plan that is not valid or a file that is not a
plan (`check` and `show` exit 1 on that file too); 2 on an error that
ended or refused the run, a failed op included; 130 on Ctrl-C. An error the package
did not foresee is a traceback, after the report.

Before applying anything you did not build in this session, run
`wanderfill check <plan>`: it is read-only and reports how many ops are left to
send, net of those done or ticked already, and account mismatch, drift,
duplicate ops, second copies, done ops that are gone, items that are not in their
series, lists that cannot be read, and every open or unreadable journal entry of
the account without sending a write.

---

## 8. Scripts should explain themselves

Every script gets a docstring that says what it writes, why it is safe, how the
numbers were derived, and what it costs. Somebody — possibly the user, possibly
you in an hour — has to audit a script that mutates a real profile, and a bare
`api("quickEnter/add-visit", d)` in a loop is not auditable.

Include a `--apply` flag. Default to a dry run that prints the plan and exits.

---

## 9. When you get it wrong

You will. The two failures from the first run were a hardcoded `quality: 3` that
downgraded a "lived here", and a `trip_id is None` filter that created 50
duplicate visits.

Both were caught by verifying against the server rather than trusting the
responses. So: audit after every phase, surface what broke before the user finds
it, propose the narrowest possible repair, and get explicit approval before
deleting anything — including your own mess.

---

## 10. Changing the package itself

Sections 0–9 are for driving a profile. This one is for editing the code that
drives it.

```bash
python3 -m venv .venv && .venv/bin/pip install -e ".[dev]"

.venv/bin/pytest -q                                   # whole suite, ~35s
.venv/bin/pytest tests/test_quirks.py -k update_visit  # one trap at a time
.venv/bin/ruff check .                                 # line-length 100, py310
.venv/bin/wanderfill whoami                            # the only check that needs a token
```

**The suite never touches the network and never reads a token.** `FakeTransport`
in `tests/test_quirks.py` answers every call from a dict. A test that needs a
live profile is a test nobody runs, so the traps are asserted against the request
that *would* have been sent — `test_create_trip_sends_both_region_fields` checks
the junk `regions` field is in the body, not that a trip appeared.

The ruff `ignore` list in `pyproject.toml` is four deliberate decisions with
their reasons written beside them. Read them before silencing a fifth.

### The shape

```
sources/ ──► geo/ ──► plan/{model,segment,series,trips} ──► PLAN FILE ──► plan/apply ──► api/
  parse      resolve        compute                    (on disk)     execute     POST
```

Left to right, and the invariant is structural rather than a convention:
**nothing left of the plan file writes, and `plan/apply.py` computes nothing.**
`api/` is the only module that speaks to NomadMania.

| module | holds |
|---|---|
| `api/transport.py` | the two surfaces, the rate limiter, the retry decision |
| `api/client.py` | one method per endpoint, each quirk encoded as *behaviour* |
| `plan/model.py` | `Op`, `Plan`, `Op.key`, `regions_touched`, `basis_of` |
| `plan/apply.py` | the preconditions, the account lock, the journal, `verify()` |
| `plan/segment.py` | trips; `home=` is the parameter the module turns on |
| `plan/series.py` | shortlists and the recall curve, never an auto-marker |
| `plan/manifest.py` | the one form in which a list is hashed, saved and loaded; an answer names that hash |
| `plan/trips.py` | runs, reasons, boundaries and the trips the answers make. Pure; never answered for the owner |
| `plan/trip_list.py`, `plan/trips_page.html` | what the owner was shown, the page, the answers; the page and `group` have one rule |
| `plan/trip_ask.py`, `plan/series_ask.py` | the same questions for a conversation, and the one way an agent writes an answers file, the owner's reply kept beside each answer |
| `plan/trip_plan.py` | the profile read again, and the plan of `create_trip` ops |
| `geo/resolve.py` | the three-stage repair for the geocoder's ~14% dead ids |
| `geo/tiles.py` | gzip sniffing, polygons, the series harvest, and which tiles `failed` |
| `grade.py` | is-this-coordinate-a-visit, by speed and time spread, a repeated coordinate counted once |
| `evidence.py` | read-only. `plan/trips.py` and `plan/trip_list.py` import it for the grade of a run; `plan/apply.py` and `api/` do not |
| `share.py` | a read-only leaf; nothing in the write path imports it |
| `bio.py` | the wanderfill marker in the bio: parse, render, its escaping. Pure |
| `api/cache.py` | the slow-link cache for `history`, `evidence` and `share` only |
| `cli/main.py` | `build_parser`, which has each module add its subcommands in the order of `--help`, `main` and the error printing. Re-exports nothing |
| `cli/common.py` | the token, `_client` (the one place a client is made, and the cache switch), `DEFAULT_WORKDIR`, the private-file writers, the output helpers, the argument types |
| `cli/photos.py` | reading the Photos library for the reviews, and what is printed about the glasses and the capture source |
| `cli/account.py` | `whoami`, `export`, `state`, `share` |
| `cli/reports.py` | `evidence`, `history`, `sweep`, and `_resolve_coords`, which places their coordinates |
| `cli/plans.py` | `show`, `check`, `apply` |
| `cli/undo.py` | `delete`, `sync-header`: the only two ways off the profile |
| `cli/profile.py` | `bio show`, `bio set`: the one write to the profile's settings |
| `cli/series.py`, `cli/trips.py` | the `series` and `trips` commands and their parsers; `trips.py` also reads the map tiles, the catalogue and the tracks |

### Six things that are load-bearing and do not look it

- **`CLAUDE.md` is a symlink to `AGENTS.md`.** Writing one rewrites the other.
- **`Transport.WRITE_HINTS` decides what may be retried**, by substring on the
  action name. A new write endpoint whose name misses every hint becomes
  silently retryable, and a retried write is how duplicates are made. Add the
  hint in the same commit as the method.
- **`regions_touched()` is the only place that knows which op kind puts its id in
  which field.** A KYE quadrant id and a region id overlap numerically, so
  reading one as the other snapshots an unrelated region and fails drift for the
  wrong reason. Section 7 has the table; that function is its implementation.
- **The core is stdlib-only.** `shapely`, `mapbox_vector_tile`, `rich` and
  `PIL` are extras, and every one of their imports sits inside the function that
  needs it. Hoisting one to module level breaks the bare install.
- **A cache reaches only `history`, `evidence` and `share`.** `common._client(args,
  cached=True)` is the one switch, and `test_only_reporting_commands_get_a_cache`
  reads the source of every module of `cli/` to check nobody else flips it: it names
  the (module, function) pairs, sees `_client` and `common._client` alike, and fails
  if it found no ordinary call. Every module calls `common._client(...)` and reads
  `common.DEFAULT_WORKDIR` through the module, never as a copied name, because that
  is where the tests patch them: a `from .common import _client` would keep its own
  name and the patch would miss it without a sign. Planning, applying, checking,
  deleting and exporting against a cache would verify against yesterday.
  `client._many` runs reads four at a time; a write must never go through it.
- **Two tests guard the ethos rather than a behaviour** —
  `test_the_undo_methods_are_exactly_these_five` and
  `test_deletions_are_not_plan_ops`. A sixth removing method on the client, or a
  delete op kind, fails the suite on purpose. If a change seems to need one, that
  is the conversation in rule 2, not a fixture to update.

### Where new work goes

A trap found against the live API gets three things and not two: the behaviour in
`api/client.py`, a test in `tests/test_quirks.py` named after the incident, and a
row in the README's trap table. A comment saying "be careful" is the one outcome
the client's design rule forbids.

`workspace/` is gitignored and holds one real account's tracks, plans, logs and
one-off scripts. It is not the package and its scripts are not examples; anything
there that becomes generally useful moves into `src/wanderfill` with the personal
data stripped. See `workspace/WORKSPACE.md`.

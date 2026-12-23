# Visits, trips and owner answers

Required instructions for the matching task, continued from [AGENTS.md](../../AGENTS.md). Read the relevant guide in full before acting; the root rules still apply.

Read sources-and-api.md and evidence.md before reviewing trips; read applying.md before any write, delete or sync-header. The page-first rule and the conversation rules here also apply to series.

Numbered section references (such as §5 or §7) use the [root section index](../../AGENTS.md#task-guides); guide filenames are relative to this directory, and code/data paths are relative to the repository root.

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

### Trips from photos are answered by the owner, on the page

As for series. No command here writes to the profile, and the plan has `create_trip` ops
and no others. **The page is the default** (owner, 2026-12-15): after `review`, open the
page it wrote (`open <list>.html`), tell the owner it is open, and wait for the answers
file it downloads. Never ask them to type their answers in chat, in one line, or as a
list of codes; that was the default from 2026-11-26 to 2026-12-15 and the owner asked
for it to stop. A few questions, such as one cut or a short series, may be asked in the
conversation as a questionnaire: the question tool, one question per stay, cut or item,
each with every option shown (below). A question whose options do not all fit the tool
(a stay's eight answers) goes on the page. The conversation is also for an owner who
asks to answer there. Both make an answers file of one form, but the page saves a whole file of its
own and does not read one: do not save the page over a file `trips answer` wrote.

1. `wanderfill trips review --since DATE` with `--track FILE` for every day-by-day
   track that covers those dates (rule 6), or `--no-track`, which is the owner saying
   that there is none. It reads the photos, the map, the visits and the trips, and
   writes a page and its list into `review/trips/`. Read out what it prints: the runs by
   status and reason, the gap table, what was left out, the sources with their first and
   last day, the trips that are there already, the tiles not read. Run `evidence` first
   (6a): a region with a thin run is one the owner may be asked to prove. Exit 3 means
   that something was not read (a tile, a photo's place, a row of a track) and the list is
   incomplete: say so, and run it again. `plan` refuses such a list. A plan from it is
   allowed only if the owner, told that it is incomplete, wants it: then, and only
   then, `trips plan --incomplete-ok`. The plan records it, and `show`, `check` and
   `apply` print `INCOMPLETE LIST`; say so again when you show the plan.
2. **Open the page for the owner.** `open` the `.html` that `review` wrote, say what it
   holds (the counts from step 1, nothing more), and wait for the `trips-answers.json`
   it downloads; `trips plan` reads that file. The file says when the page saved it and
   how many questions it answers, and `plan` prints that with what is still open: read
   it out, and with two downloads ask which one they saved last. Do not restate the questions in chat.
   Only if the owner asks to answer in the conversation: `wanderfill trips ask LIST
   [--answers FILE]` prints what still takes an answer, by group, with the facts the page
   shows; `--json` is the same for you. Put those questions to the owner as "Asking in
   the conversation" (below) says, and write each reply with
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

When the owner asks to answer in the conversation instead of on the page, or for the few
questions that may go as a questionnaire (above). What the
page does, a conversation can do, on the same terms. These hold for trips and for series
alike.

- **The facts `ask` printed, and no others.** Not the gap and the days either side, not
  where the camera was next, not what is likely: rule 7.
- **Every option equal.** Qualities 1–6 with the site's words (below 2 the visit is stored
  and the region is not marked), `no`, `?`; for series y / n / q. Nothing marked
  "(Recommended)", nothing preselected, no order but that one. A question tool with
  options may be used on those terms; its free-text field is where words go.
- **A questionnaire, not a typed reply.** Use the question tool, one question per stay,
  cut or item, a few per call. Never ask for a typed reply in a format ("reply in one
  line", "A 3, B 2, …"). If a reply does not say plainly which answer goes with which stay, ask
  again; do not match it yourself.
- **Their words, verbatim.** `--said` is the whole reply as they wrote it, and
  `--words` the part of it that says why a held stay is released: their text, not a
  summary of it, and not a sentence of yours that they agreed to.
- **In their language, and read as they meant it.** Never translate `--said` or
  `--words`, or put them into other words: they are kept in the language they were
  written in, as they were written. A word or a number is not a quality: "проездом",
  "just passing", "kurz" or a school grade (a Russian 5 is "best", a German 1 is "best")
  is not quality 1, 5 or anything else. When a reply gives no quality on the site's
  scale, ask for one, on that scale, with its words. A reply that must be changed before
  a command takes it (a control character, say) is asked about, not edited.
- **Until nothing is missing.** `ask --answers FILE` keeps a stay on the list while its
  answer lacks something (`missing`: the answer, or words for a held quality), and keeps
  every cut not yet answered. Ask the place before a stay that may not be over
  (`between_groups`) too: blank there is a new trip until the owner's words on that stay
  join it. `ask` exits 3, in `--json` too (`complete: false`), when the list is incomplete.
- **A change of mind** is `--replace`, and changes only the fields given. Every reply is kept
  in order; do not remove one.
- **A long list.** More than about twenty questions: say how many, and offer the page,
  a narrower `--since`/`--until`/`--focus`, or several sittings. Do not choose for them.

`--gap-days`, `--fast-kmh`, `--spans`, `--until`, `--home`, `--origin` and `--focus` are theirs to
choose, as for series. With a larger gap more days without a photo are inside a stay, and
the gap table says what that changes. `--focus ID[,ID...]` is the regions they named: the
page then shows only the trips with a stay there, whole, neighbours included, and the trip
before one that starts at an open stay, since words on that stay would join the two. What
is not shown takes no answer and holds none of the trips shown. Do not pick the regions
for them.

---


# AGENTS.md — wanderfill

Wanderfill operates on real, publicly ranked NomadMania profiles. Read this
file in full. Before acting, read the task guides listed below; they contain
the detailed procedures and exceptions that this entry point summarizes.

`CLAUDE.md` is a symlink to this file: keep it that way and edit `AGENTS.md`.
Code and documentation work alone needs no token or live profile access.
For profile work, authenticate with `.venv/bin/wanderfill whoami` first.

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
   This rule is about the record: a day that is over, a gap in the photos, a stay
   being answered. Where to go *next* is another matter, and there the agent does
   propose (§6e). The two never meet.

Rules 6 and 7 exist because 1–5 were all followed and the writes were still
wrong. A plan file, a human yes and a no-delete policy do not stop you from
politely constructing a fabrication.

---

## Task guides

Read the applicable guides **before the first command or owner question** for
that task. These are required instructions, not optional background. Read
additional guides when scope changes, and follow the prerequisites at their
tops. Do not load unrelated guides into every session. If a required guide
cannot be read, stop the dependent action and report it.

| Task | Required guide(s) |
|---|---|
| Setup, onboarding, authentication (§0a–1) | [onboarding](docs/agents/onboarding.md) |
| Any profile reads, location sources, geocoding (§2–4) | [sources and API](docs/agents/sources-and-api.md); authentication in onboarding §1 |
| Visits, trips, segmentation, delete, sync-header (§5) | [trips](docs/agents/trips.md), sources and API, evidence; applying before writes |
| Series, DARE, KYE, TCC, country scores (§6) | [series and lists](docs/agents/series-and-lists.md), sources and API, evidence; trips' conversation rules; applying before writes |
| Evidence, photo origin or grading (§6a) | [evidence](docs/agents/evidence.md), sources and API |
| Share cards, history, bio (§6b–6d) | [reports and bio](docs/agents/reports-and-bio.md), sources and API; evidence for photos, applying for bio writes |
| Where to go next: trips still to come (§6e) | [planning](docs/agents/planning.md), sources and API |
| Most Traveled People, `wanderfill mtp` (§6f) | [MTP](docs/agents/mtp.md), sources and API |
| Plan files, applying, verification, recovery, scripts (§7–9) | [applying](docs/agents/applying.md) and the relevant command guide |
| Code changes, tests, architecture (§10) | [development](docs/agents/development.md) and guides for the behavior being changed |

The original section numbers remain in the guides and the summaries below,
so existing references to “AGENTS.md §5”, for example, still locate the rules.
Maintain detailed procedures in their guide; keep this file's safety rules,
task routing and summaries current. Keep this entry point below 24 KiB so it
fits the default 32 KiB project instruction budget with room for other files.

## 0a. The first session with someone new

Follow [onboarding](docs/agents/onboarding.md) in order; continue independently
until something is needed from the owner. Establish that commands run on their
own Mac before handling a token. Explain the unofficial API, real ranked
profile, suspension risk and approval process. Install locally, let the owner
store the token without sending it through chat, verify their account, export
a snapshot, establish sources and year coverage, then offer supported tasks.
Call the export a snapshot: it is incomplete and has no restore command.

Reviews use the owner's date window. Before asking for quality or dates,
explain that transit does not mark a region, dating old visits can worsen YES,
and only finished stays are written. No Photos library means the supported
read-only commands remain available, but no write workflow is available.

## 1. Getting authenticated

Follow [onboarding §1](docs/agents/onboarding.md#1-getting-authenticated).
Use `.venv/bin/wanderfill` for commands; shell activation does not persist.
The token comes from `NM_TOKEN` or a private `.env` in the repo. Never print
either, put a token on a command line, handle a password, or log in for the
owner. If a token appears in chat, tell them to rotate it by logging out and
back in. `whoami` must identify the intended account before profile work.

## 2. The three surfaces

The [API guide](docs/agents/sources-and-api.md) documents modern API, legacy
series AJAX and public tiles. Do not guess endpoint names. Inspect the site's
actual requests and iframe documents. KYE and TCC are not series.

## 3. Read the current state first, always

Read live state and snapshot before planning. All visits count, standalone and
trip-owned: never filter to `trip_id is None`. Read settings before segmentation;
declared homebase is useful context, but photo-review `--home` is the owner's
explicit choice. Cached data must not drive planning, writes or verification.
The [API guide](docs/agents/sources-and-api.md) lists the reads.

## 4. Getting a location history in

Read every source covering the target years; no coverage is not evidence of
absence. Use per-photo coordinates for movement, not one averaged day. Never
interpolate travel. **Always send `share=0` when geocoding** or coordinates
will be published as live location.

Check returned IDs against the live catalogue and follow the
[resolution procedure](docs/agents/sources-and-api.md). Keep open water and
unresolved flight points unresolved. A failed tile is `tile_error`, not ocean
or an empty tile; rerun before planning around it. Consult the
[evidence guide](docs/agents/evidence.md) before treating photos as the owner's.

## 5. Writing regions, visits and trips

Read the [trip guide](docs/agents/trips.md) in full for this workflow. Quality
is 0 no visit, 1 transit, 2 minimal visit, 3 good visit, 4 worked here, 5 lived
here, 6 travelguru. Quality 1 stores a visit but does not mark the region.
Never use 0 for transit, choose a quality for the owner, or downgrade an
existing visit. Record trips auto-created by `add-visit`; `update-visit`
replaces the whole record and leaves its trip header unchanged.

Run `evidence` before proposing claims. Reviews require all covering tracks,
or `--no-track` only when the owner says there are none. Then use:
`review` → the page (open it; it downloads the answers) → `plan` → `show -v` → `check` → owner approval
→ `apply --confirm` → verification. Report incomplete reads and rerun;
planning from an incomplete list needs the informed owner's explicit choice.
Refusals due to changed state require a new review, never file repair.

**Questions and answers:** open the review page for the owner and take the
answers file it downloads; never ask them to type answers in chat or "in one
line". A few questions may go as a questionnaire (the question tool, every
option shown); otherwise the conversation only when they ask. There, show only
the facts `ask` printed. Give equal
options in order: qualities 1–6, `no`, `?`; series `y / n / q`. No recommended
or preselected answers. Group questions, preserve the entire reply verbatim
in `--said`, and use only the appropriate `answer` command to write answers.
Never invent, improve or lead the owner's words, dates, boundaries or reasons.
Ask for clarification if an answer cannot be mapped unambiguously. Blank is
not “no”; “I don't remember” is final for that review. More than about twenty
questions in a conversation: offer the page, a narrower scope or several sittings.

Only the owner decides flight days, cuts, home ranges and review parameters.
Do not use `--no-flight-days` unless asked. Some holds cannot be released by
words; follow the guide's hold table. A trip contains each region once, so a
return to the same hub requires an owner-chosen cut. Avoid duplicate visits,
including existing standalone records. Write finished stays only.

**Delete and sync-header:** rule 2 applies to one owner-named ID at a time.
Read the guide's Undoing section, show the preview, then stop for the owner's
confirmation. Neither is a plan op or a loop. `sync-header` replaces the trip
and every visit ID; record old and new IDs and rebuild affected plans. Never
retry an uncertain save or write repairs around it. Explicit approval is
required before deleting even something created in this session.

## 6. DARE, series and the side-lists

Read [series and lists](docs/agents/series-and-lists.md) before acting.
Proximity produces a shortlist, never a tick. Each item needs the owner's
answer, and each series its own plan and approval. Do not show unticked items
with no nearby photo, search for what an owner might have meant, or carry old
answers into a new review. `series named` requires the owner's unprompted
words and an exact catalogue name. After applying visits/trips, run the
suggested `series review` for their dates; this grants no approval to tick.

DARE, KYE and TCC have separate APIs and separate first-write approvals.
Grade raw timestamped coordinates before KYE claims; repeated fixes and
aircraft-speed points are holds. TCC permits only its supported manual IDs;
overlapping Antarctic claims are the owner's choice. Countries derive from
regions. YES is batch-computed, and dating an old undated visit can worsen it;
read `docs/nomadmania-api.md` before quoting a YES number.

## 6a. Evidence — before claims

Read [evidence](docs/agents/evidence.md) for photo provenance, grades and
verification. A coordinate alone proves neither ownership nor presence on
the ground. Photos from other people, stale glasses fixes and conflicting
camera origins require the guide's checks. Let the owner choose origin and
capture-source options; do not broaden the one-minute fresh-AirDrop rule.

Evidence reports are read-only and need no plan. Report missing or thin
evidence, date disagreements, nearest-polygon attribution and unread tiles.
Never remove a region for lack of photos. Do not open filed paperwork unless
asked or grade it without opening it. Show readiness projections as ranges;
acceptance belongs to the verification committee, not the tool.

## 6b. Sharing

Follow [reports and bio](docs/agents/reports-and-bio.md). Cards use the live
profile's own numbers and map, never draft plans or recomputed totals. Read
ATLAS size and score from the profile. Generating a card does not post it;
the user publishes it themselves.

## 6c. Travel history

Follow [reports and bio](docs/agents/reports-and-bio.md). Quote the form
question, show the command and expanded country groups, and report uncertainty.
Keep CHECK, transit, territory and unmapped rows. Do not fill date ranges or
hide bridged/unread days. Rerun unread points before copying to a form; never
use `--cached` to save traffic on a form query. Show profile/photo conflicts
without changing the profile. Report counts and margins, not legal assurances.
Never fill or submit a form. Keep outputs in gitignored `history/`; do not
send them to other models, issues, gists or messages.

## 6d. The bio

Follow [reports and bio §6d](docs/agents/reports-and-bio.md#6d-the-bio--a-private-marker-and-an-optional-public-line).
The owner chooses marker keys, values and any public line. Never put a
credential in the marker. Show `bio set`'s preview, get approval, and confirm
with its `--expect HASH`; preview again after drift. Preserve surrounding text,
refuse malformed markers, and read back. Never handcraft a settings request:
saving the bio must also preserve the avatar.

## 6e. Trips to come

Follow [planning](docs/agents/planning.md). This is the one place the agent
proposes: unmarked regions and series items near a place or route still ahead,
read live, read-only, with unread tiles said. Never for a day that is over or a
gap. A suggestion is never a source: after the trip ask only what the photos
show, never raise a planned place, and keep plans out of `review/`, `ask`,
`answer` and `named`.

## 6f. Most Traveled People

Follow [MTP](docs/agents/mtp.md). A second public, ranked profile, under the same
rules, with its own session credential and its own approval for each list. Only a
NomadMania region lying inside one MTP region, or an exact name, carries over;
the rest is the owner's to say. Nothing there can be undone by a command.

## 7. The plan-then-apply protocol

Read [applying](docs/agents/applying.md) before planning or writing. Show the
computed plan and get approval for that plan and kind of write. Bind it to
the account, live state and sources. `check` before applying, including plans
from earlier sessions. Do not bypass validation, drift, duplicate checks,
snapshots, account locks, write caps or journal refusals.

**Never retry a write.** Unknown outcomes stay open in the journal. The owner
must read the server and close/repair journal entries themselves; never do it
for them, rewrite a journal, or switch workdirs to evade it. Writes are serial
and rate-limited. Read `verify-*.json` after success or interruption: `OK`
alone proves nothing, `unproven` is not success, `uncertain` closes nothing,
and `not_counted` means stored but unmarked. Report every mismatch and limit.

## 8. Scripts should explain themselves

Scripts must document what they write, safety, derivation and cost. Mutation
scripts default to a dry run with a plan and require `--apply`. Follow
[applying §8](docs/agents/applying.md#8-scripts-should-explain-themselves).

## 9. When you get it wrong

Audit after each phase, surface mistakes, propose the narrowest repair and
get explicit approval before deleting anything, including your own writes.
Follow [applying §9](docs/agents/applying.md#9-when-you-get-it-wrong).

## 10. Changing the package itself

Read [development](docs/agents/development.md) and the guides for affected
behavior. The core is stdlib-only; optional imports stay inside their functions.
Only `api/` speaks to NomadMania. Nothing before the plan writes, and
`plan/apply.py` computes nothing. Extend `Transport.WRITE_HINTS` with new
write endpoints. Use `regions_touched()` for ID namespaces, and keep caches
restricted to reporting. Never put writes through `client._many`.

Run the relevant tests and `.venv/bin/ruff check .`; the full suite is
`.venv/bin/pytest -q` and never uses the network or a token. Do not weaken
safety tests to permit new deletions or plan operations. A live API trap gets
behavior in `api/client.py`, a regression in `tests/test_quirks.py` and a README
trap-table entry. `workspace/` is private, gitignored account data, not package
examples; read `workspace/WORKSPACE.md` before using it.

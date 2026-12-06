# Glasses fixes, then a structure review and the CLI split

Written 2026-12-06, after commit 415b651 (Meta glasses as their own origin). Four steps, in
order. Every commit goes on main and passes `pytest` and `ruff` on its own.

## Step 0: the glasses findings

Codex reviewed 415b651 in full. Grok's review stopped at its time limit, and its notes are
partial and unchecked. Each item below is checked against the code before it is fixed, and
each fix comes with a test.

1. **A rejected glasses shot can become a trip day.** `_held_against` (`plan/review.py`)
   marks it `conflict`, the same kind as an impossible jump. `plan/trips.py` then offers a
   day beside a jump as one the owner may include. A shot rejected by the phone's camera
   gets a kind or flag of its own and is never offered as a flight day or a jump day.
2. **A frozen stale fix outlives the one-hour window.** Consecutive glasses shots with one
   coordinate are graded together, but only the shot within the hour of a phone photo is
   rejected. The rejection is carried across the whole frozen group.
3. **Under 10 km is never checked.** A glasses shot 5 km away, across a border, at the same
   minute as a phone photo can prove the other region. The check also compares regions: a
   phone photo in another region within the hour, at a speed nobody travels between them,
   rejects the glasses shot whatever the distance.
4. **Glasses as proof of being elsewhere.** A stale glasses shot can count as "seen in
   another region" and release an `open` or `continuation` hold on a real stay. A glasses
   shot counts as elsewhere only on a day the phone's camera is in the same region.
5. **Where a stay's proof came from is not shown.** `trip_list.py` keeps the counts of each
   run without their origins. The trips page, `trips ask` and the plan's evidence text do
   not say a run rests on glasses only. Keep the origins of each run and show them.
   The JS tests cover a mixed run and a glasses-only run.
6. **The wording.** A cross-check conflict prints as "beside an impossible jump". It gets
   its own words: it disagrees with the phone's camera.
7. **CHANGELOG.** `series review --origin other` used to include glasses and no longer
   does. Say so, and how to get them back (`--origin glasses`).

Grok also proposed rejecting any glasses shot 10 km or more from a phone photo within the
hour, whatever the speed. That is not taken: a 50 km drive in 59 minutes leaves both
positions right. A stale fix with no phone photo near it cannot be caught by this check at
all. Item 2 covers part of that, and item 5 makes the rest visible.

## Step 1: a structure review, read-only

Codex and Grok in parallel, "advisory only, no writes". Grok gets one or two files per run,
so that it finishes. Each finding comes with file and line, the change it proposes, and
whether that changes behaviour; nothing that was not read in the code.

Asked about:

- the boundaries of the `cli/main.py` split below, and import cycles;
- duplication between trips and series, with both places named: the start of
  `_trips_review` and `_series_review` (photos, tiles, spans, tracks), writing an answers
  file in `trip_ask` and `series_ask`, the list and its params in `trip_list` and `review`,
  the JS of `trips_page.html` and `review_page.html`, the printing helpers;
- the invariants of AGENTS.md §10: nothing left of the plan file writes, `plan/apply.py`
  computes nothing, `api/` is the only module that speaks to NomadMania, the core is
  stdlib-only;
- dead code, and helpers only one command uses.

A finding is acted on in step 3 only if a reviewer raised it and it checks out in the code.

## Step 2: split `cli/main.py` (3,156 lines), no change in behaviour

| module | holds |
|---|---|
| `cli/common.py` | `read_dotenv`, `find_token`, `_client`, `DEFAULT_WORKDIR`, `_resolve_coords`, the private-file writers, the output helpers, the argument types |
| `cli/photos.py` | `_photo_library`, `_print_glasses`, `_print_capture_source`, `_Tiles`, reading tracks, `_catalogue` |
| `cli/account.py` | `whoami`, `export`, `state`, `share` |
| `cli/reports.py` | `evidence`, `history`, `sweep`, `_visit_window`, `TAX_YEAR_CHOICES` |
| `cli/plans.py` | `show`, `check`, `apply`, `_print_apply_report`, `_series_hint` |
| `cli/undo.py` | `delete`, `sync-header`, `_undo`, `_settled` |
| `cli/series.py` | the `series` commands and their parser |
| `cli/trips.py` | the `trips` commands and their parser |
| `cli/main.py` | `build_parser` (each module adds its own subcommands), `main`, `_print_error` |

The entry point stays `wanderfill.cli.main:main`.

**Where tests patch.** 23 tests patch `cli._client` and 7 patch `DEFAULT_WORKDIR` on the
`main` module. A module that did `from .common import _client` would keep its own name, and
the patch would miss it. So:

- every module calls `common._client(...)` and reads `common.DEFAULT_WORKDIR` through the
  module, never as a copied name;
- the tests patch `wanderfill.cli.common` (a mechanical rename at about 30 places);
- `main.py` re-exports nothing. A re-export is what would let a patch miss without a sign.
  The tests that import `read_dotenv`, `find_token`, `_visit_window`, `_photo_library` or
  `TAX_YEAR_CHOICES` from `cli.main` import them from where they are now.

**The cache test** (`test_only_reporting_commands_get_a_cache`) is rewritten in the first
commit, before anything moves. It reads every `cli/*.py`. It recognises `_client(...)` and
`common._client(...)` alike: as written, it matches only a bare name, so after the move it
would pass with nothing to check. It asserts exactly the three (module, function) pairs:
`reports.cmd_history`, `reports.cmd_evidence`, `account.cmd_share`. It also requires that it
found ordinary `_client` calls, so that a walk which saw nothing cannot pass.

**What shows that nothing changed:**

- `--help` of every command and subcommand, saved before the first commit and compared
  after each one;
- the body of each moved function, compared with the old one: only imports and the
  `common.` prefix may differ;
- `pytest`, `ruff`, and the bare install importing, after every commit. The extras stay
  imported inside the functions that need them.

**Commits:** `common` with the rewritten cache test and the patch renames, then `photos`,
`account`, `reports`, `plans`, `undo`, `series`, `trips`, then the slimmed `main`. One
module each, each one green. The last adds the `cli/` modules to the table in AGENTS.md §10,
updates the cache-test line under "load-bearing" to name all of `cli/`, and adds a
CHANGELOG line.

## Step 3: trips and series duplication

One commit per duplication that step 1 confirmed, tests first, no change in behaviour. A
bug found on the way gets its own commit and its own test. Likely, if step 1 bears them
out: the start of the two review commands, and writing an answers file. Sharing JS between
the two pages only if the JS tests cover both.

Not in scope: renaming or merging the list formats of `trip_list` and `review`. Their
hashes are in saved lists and answers files, and a change would make those stale.

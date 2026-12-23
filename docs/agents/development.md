# Package development

Required instructions for the matching task, continued from [AGENTS.md](../../AGENTS.md). Read the relevant guide in full before acting; the root rules still apply.

Read this guide before changing code, plus the guides for behavior being changed. Code and documentation work alone requires no token or live profile requests.

Numbered section references (such as §5 or §7) use the [root section index](../../AGENTS.md#task-guides); guide filenames are relative to this directory, and code/data paths are relative to the repository root.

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
`api/` is the only module that speaks to NomadMania, and `mtp/` to mtp.travel.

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
| `mtp/` | mtp.travel: its client, map tiles, the polygon crosswalk and the name match. Imports `api/transport.py`; nothing for NomadMania imports it |
| `cli/mtp.py` | the `mtp` commands, their plan form, journal and read-back |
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

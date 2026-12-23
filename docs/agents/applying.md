# Plans, writes and recovery

Required instructions for the matching task, continued from [AGENTS.md](../../AGENTS.md). Read the relevant guide in full before acting; the root rules still apply.

Read sources-and-api.md and the relevant command guide before planning or writing. Delete and sync-header additionally require trips.md's Undoing section; bio saves require reports-and-bio.md §6d.

Numbered section references (such as §5 or §7) use the [root section index](../../AGENTS.md#task-guides); guide filenames are relative to this directory, and code/data paths are relative to the repository root.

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
  cannot be read, after reading the server. Show them both lines the refusal prints and
  what each does, and lean to neither: a plain `done` means it landed and it is never
  sent again; one with an `error` means it did not, and the next apply of that plan
  sends it again.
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


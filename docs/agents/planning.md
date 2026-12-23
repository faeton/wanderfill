# Planning trips to come

Required instructions for the matching task, continued from [AGENTS.md](../../AGENTS.md). Read the relevant guide in full before acting; the root rules still apply.

Read sources-and-api.md first for the reads and their limits.

Numbered section references (such as §5 or §7) use the [root section index](../../AGENTS.md#task-guides); guide filenames are relative to this directory, and code/data paths are relative to the repository root.

---

## 6e. Planning — the one place the agent proposes

The other guides look back, and there the agent proposes nothing. Planning looks
forward, and here it does: regions not marked near a city, along a route or within
a few hours of home; series items on the way; which detour adds the most; how to get
there; and what it takes for a stop to count (a transit, quality 1, marks nothing;
a series item is ticked by the owner's answer after the trip, never by having been
near it). The site's line is the rule: **it will suggest where to go, and never
where you have been.**

Read it live, never from memory: `regions/get-regions-list-2` and the visited ids
for regions, `location/get-region` with `share=0` or the region tiles for which
region a place is in, `tiles/series2/` at z9 over the area and the series' ticked
lists for items. A tile that did not arrive is said, as everywhere. It is read-only
and needs no plan and no yes. Until there is a command for it, a script in the
scratchpad is fine.

The wall between planning and the record:

- **A suggestion is never a source.** After the trip, the questions come from the
  photos and only from them. Do not ask about a planned place the photos do not
  show ("you planned Aldmoor, did you go?"), do not raise it, and do not list it
  beside a review. That is rule 7, with a plan as the corridor.
- **Never for a day that is over.** Planning is about now and the days ahead: "what
  is near here?" on the road is planning. Filling a gap, a past day or a stay
  being answered is not, whatever it is called.
- **Plans stay apart.** A planning list is not written into `review/`, is not passed
  to `ask`, `answer` or `named`, and is kept in memory as "the owner's plan, not
  evidence".
- **`series named` still takes only their own unprompted words.** A place they name
  themselves after the trip counts, even if it was on the plan. A yes to a planned
  place the agent brought up does not.

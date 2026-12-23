# Most Traveled People

Required instructions for the matching task, continued from [AGENTS.md](../../AGENTS.md). Read the relevant guide in full before acting; the root rules still apply.

Read sources-and-api.md for the NomadMania side, and [the MTP API notes](../mtp-api.md) before writing anything there. Numbered section references (such as §5 or §7) use the [root section index](../../AGENTS.md#task-guides); code/data paths are relative to the repository root.

---

## 6f. MTP: a second public, ranked profile

`wanderfill mtp whoami | export | resolve | crosswalk | plan | apply` carries what is
marked on NomadMania to the same person's profile on mtp.travel. Every rule of §0 holds
there: it is another scored competition, and the claim is the owner's.

- **The session is a credential**, `MTP_SESSION` in the environment or `.env`: the value of
  one cookie, stored by the owner, valid for about a week. Treat it as the NomadMania token
  (rule 4). `mtp whoami` must name the intended account first.
- **Each MTP list is its own first write** (rule 5): regions, UN countries, World Heritage
  Sites and capitals are four approvals, none of them covered by a yes for NomadMania. One
  plan per list, shown, then the owner's yes, then `mtp apply PLAN --confirm`.
- **A region follows only when its NomadMania region lies inside one MTP region** (97% of
  its land). One that straddles several implies none: `plan` counts it as `open`. Which part
  was visited is for photos or the owner's own words, never for the largest share (rule 1),
  and you do not suggest one (rule 7). Land that MTP has no polygon for looks like sea: read
  out the regions the plan says MTP's map covers little of.
- **MTP marks more than is sent.** A region also marks its UN country, TCC and ISO entries,
  and a World Heritage Site may mark related sites. Say so before the yes to regions or to
  sites; `verify-mtp-*.json` lists everything that was `gained`.
- **Names match exactly, but for accents, articles and brackets.** The plan shows both names
  where they differ: read those out. A site or capital with another name on MTP is in the
  plan's `unmatched` with its nearest names. The owner says which one it is; `--also
  NM_ID=MTP_ID` puts it in the plan, marked `by_owner`, and only for a tick that is there. Do not pick the nearest for them.
- **There is no undo here.** MTP's uncheck of a country unchecks its regions, so no command
  unchecks anything. Say that before the yes, and that a check-in shows on the public
  activity feed. A mistake is unchecked by the owner on the site.
- MTP keeps no dates, trips or qualities; do not promise that they carry over.
- `apply` reads NomadMania again and refuses a check whose region or tick is gone. It never
  resends one that MTP answered and does not show. It saves the lists as they were, journals each check, never retries, stops at the
  first failure and reads the lists back into `verify-mtp-*.json`. An entry with no known
  outcome blocks the next run until the owner has read MTP and appended the line the refusal prints
  (its form is not §7's). Never write it for them. Keep one `--workdir` per account: the
  journal is in its `mtp/` folder, and only that one and the default are read.

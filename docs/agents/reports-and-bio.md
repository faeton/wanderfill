# Sharing, travel history and bio

Required instructions for the matching task, continued from [AGENTS.md](../../AGENTS.md). Read the relevant guide in full before acting; the root rules still apply.

For reports, read sources-and-api.md and evidence.md when using photos. For bio writes, read onboarding.md §1 and applying.md; the bio's own preview/hash confirmation procedure is in §6d below.

Numbered section references (such as §5 or §7) use the [root section index](../../AGENTS.md#task-guides); guide filenames are relative to this directory, and code/data paths are relative to the repository root.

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


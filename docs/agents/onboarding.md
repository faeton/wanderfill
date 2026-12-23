# Onboarding and authentication

Required instructions for the matching task, continued from [AGENTS.md](../../AGENTS.md). Read the relevant guide in full before acting; the root rules still apply.

Read this guide in full before onboarding or handling authentication.

Numbered section references (such as §5 or §7) use the [root section index](../../AGENTS.md#task-guides); guide filenames are relative to this directory, and code/data paths are relative to the repository root.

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
   - **a card of their numbers:** `share`, §6b, read-only;
   - **where to go next:** regions not marked and series items near a place or a
     route they are going to, §6e, read-only. No command yet: the agent reads the
     catalogue, the tiles and the profile itself.

   For the reviews, `evidence` and `history`, the dates are theirs to choose. For
   a first review, suggest a short window they remember well, so that there are
   few questions and they can check them against what they remember; do not
   choose the window for them. KYE, DARE and TCC have no review command: if they
   ask, §6 covers them, and a plan for them is not something to improvise in a
   first session.
8. **Before the first question, say how writes go.** Trips and series follow the
   same steps: review, then the questions on the page the review wrote (opened for
   them; it downloads an answers file), or in the conversation if they ask (`ask`,
   then `answer` with their reply verbatim), then `plan`, `show -v`, `check`, their yes to that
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


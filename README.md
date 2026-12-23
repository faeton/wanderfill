# wanderfill

**Import your location history into NomadMania.**

Your photo library already knows where you have been. `wanderfill` reads the
Photos library on your Mac, asks you about the stays it finds, and turns your
answers into a structured travel record (regions with real date ranges, trips,
series ticks) that it writes to your NomadMania profile through a plan you read
and approve first. Read-only, it also builds a proof dossier for verification,
answers travel-history questions for visa and tax forms, and draws your numbers
as a card.

**Website: [faeton.github.io/wanderfill](https://faeton.github.io/wanderfill/)**, with a step-by-step
setup for a fresh Mac.

New here? Read [What you need](#what-you-need), then [Install](#install) and
[First steps](#first-steps). The rest of this file is reference.

**AI agents: read [`AGENTS.md`](AGENTS.md) before doing anything else.** Someone who
asked you to clone this and set them up wants its section 0a.

> **Unofficial and unaffiliated.** NomadMania is a trademark of NomadMania OÜ.
> This project is not affiliated with, endorsed by, or supported by NomadMania.
> Please do not contact them about bugs in this tool.

---

## What you need

- **A Mac with the Photos app, holding your photos.** Trips, series and the
  proof dossier take their photos from the Photos library on that Mac
  (`~/Pictures/Photos Library.photoslibrary`) and from nowhere else, beside your
  profile (and a track, if you give `trips review` one). A phone on its
  own is not enough: the photos have to be in the library of the Mac you run
  this on, which with iCloud Photos happens by itself once it has synced. The
  terminal app may need Full Disk Access (System Settings → Privacy & Security).
- **Python 3.10 or later, and git.** The `python3` that macOS provides is 3.9, too old:
  install 3.13 from [python.org](https://www.python.org/downloads/macos/). `xcode-select --install`
  gives you git.
- **A NomadMania account**, logged in in a browser, to copy the token from.
- **An AI agent, if you want one; it is optional.** It has to run on that same
  Mac with a shell: Claude Code (in a terminal, the desktop app or an IDE) or
  the Codex CLI. A chat in a browser, or an agent in the cloud, cannot see
  your library. Without an agent, the review commands write an HTML page that you
  answer yourself.

With the token alone, on any system, you can run `whoami`, `export`, `state`,
`share`, and `history --no-photos` (which reads your profile, plus a track file
if you give it one).

A GPX, CSV or GeoJSON track never becomes a write on its own. `history` reads
it, `trips review --track` puts it beside your photos, and `sweep` shows how it
could be cut into trips. Immich and Google Timeline are not read directly:
convert them to CSV first.

## Risks — read this part

- This uses NomadMania's **undocumented internal API**. It can break at any time,
  without notice, and probably will.
- It writes to your **real, publicly-ranked profile**, and only after you have
  read a plan and said yes to it.
- **NomadMania may suspend accounts at their sole discretion.** That, rather than
  any legal exposure, is the real risk you are taking. Their terms make the
  account holder responsible for all activity under the account, and running this
  is your activity.
- The token is a **full-power credential valid for a year**. Do not paste it into
  an issue, a gist, or a chat with a language model.

## Don't use this to cheat

This exists so you do not have to re-enter travel you actually did. It is built
so that claiming places you did not visit takes *more* effort than not doing so.
If that is what you came for, this is the wrong tool.

---

## Install

It is not on PyPI: `pip install wanderfill` gets you nothing, or somebody else's
package. Install from a clone, which is also where an AI agent finds its
instructions:

```bash
python3.13 --version               # 3.10 or later; macOS's own python3 is 3.9
git clone https://github.com/faeton/wanderfill && cd wanderfill
python3.13 -m venv .venv && .venv/bin/pip install -e ".[all]"
source .venv/bin/activate          # or type .venv/bin/wanderfill each time
wanderfill --version
```

`[all]` adds the map libraries (shapely, mapbox-vector-tile), rich for the
terminal, and Pillow for the share cards. Every command below assumes the venv
is active and you are in this directory.

## Getting a token

The token is what the website itself uses, and it is valid for a year. It goes
in your environment or in a `.env` in this directory, and nowhere else. If it
ever ends up in a chat, an issue or a gist, log out of NomadMania and back in;
that issues a new token.

1. On nomadmania.com, logged in, open the browser's developer console (Chrome,
   Edge, Safari and Firefox all have the `copy()` used here) and run:

   ```js
   copy(localStorage.getItem('token'))
   ```

   That puts the token on the clipboard without showing it on the screen.

2. Store it. On macOS, Keychain keeps it out of a plaintext file that backups
   would sweep up:

   ```bash
   security add-generic-password -s wanderfill -a nomadmania -w   # asks: paste, Enter
   export NM_TOKEN=$(security find-generic-password -s wanderfill -a nomadmania -w)
   ```

   The `export` lasts for one shell. To use a file instead, run this in this directory:

   ```bash
   (umask 077; set -C; printf "NM_TOKEN='%s'\n" "$(pbpaste)" > .env)
   pbcopy < /dev/null                 # and clear the clipboard
   ```

   The file is readable by you alone from the moment it exists, and `set -C`
   refuses to overwrite a `.env` that is there already: delete that first if
   you mean to replace it. Not on a Mac? Paste the token into `.env` with an
   editor, as `NM_TOKEN='...'`, then `chmod 600 .env`. `.env` is gitignored.

   The tool reads the environment first, then `.env` in this directory, and stops
   at the repository root rather than climbing your home directory in search of
   secrets.

3. Check it:

   ```bash
   wanderfill whoami        # says which account, and where the token came from
   ```

   Make sure that is your account. Every plan is bound to that account's id. If
   the token is refused, the browser was not logged in when you copied it.

The password is never needed, and this tool will never ask for it.

## First steps

Nothing in this section changes your profile.

```bash
wanderfill whoami
wanderfill export --full --out workspace/profile-$(date +%F).json
```

The export records your marked regions, DARE areas, countries and every visit
(dates, quality, trip), kept locally so that you can compare against it later.
It is a snapshot, not a backup: trips' own records, series, KYE and TCC are not
in it, and nothing reads it back in. `workspace/` is gitignored.

Then, depending on what you have:

| you have | try | what you get |
|---|---|---|
| the token | `wanderfill share` | your UN / ATLAS / NM numbers as images, in `share/` |
| the token | `wanderfill history list --since 2025 --no-photos` | your trips by country, from the profile |
| Photos on this Mac | `wanderfill evidence --check-dates` | which of your regions your photos can back up, in `evidence/` |
| Photos, and time to answer questions | `wanderfill trips review --since <a date you pick> --no-track` | the stays your photos show, to answer ([Trips](#trips-stays-to-answer)) |

The first run that reads photos fetches a lot of map tiles, and the next runs
reuse them. Every write goes the same way: a review, your answers, a plan, `show`,
`check`, your yes, then `apply`, which reads the server back afterwards.

## Working with an AI agent

This is optional. An agent runs the commands, asks you the questions the reviews
raise, and records your replies word for word. [`AGENTS.md`](AGENTS.md)
(symlinked as `CLAUDE.md`) holds its safety rules and a task index. Detailed
procedures live in [`docs/agents/`](docs/agents/); the agent must read the
relevant guides before acting. They cover authentication, live state, API traps,
owner approval and recovery. The [onboarding guide](docs/agents/onboarding.md)
walks through the first session with a new person.

**Where it runs.** On the Mac that holds your Photos library, in this clone,
with a shell: Claude Code (in a terminal, the desktop app or an IDE) or the Codex
CLI. Claude Code reads `CLAUDE.md` and Codex reads `AGENTS.md` without being
told. Tell any other local agent first: *"Read AGENTS.md before doing anything."*
A chat on a website or an agent in the cloud is the wrong place: it cannot see
your library, and your token would have to be sent to it. Then say:

> Onboard me to wanderfill.

**What the first session looks like.** Setup writes files on your machine and
changes nothing on your profile, so you can stop at any step:

1. It says what the tool is and what you are risking.
2. It installs the package into `.venv`.
3. It tells you how to store your token **yourself**, from the clipboard, so
   that the token never appears in the conversation. Do not paste it into
   the chat. If you did, log out of NomadMania and back in.
4. `wanderfill whoami`: you confirm that the account is yours.
5. A snapshot of your profile, kept locally, to compare against later.
6. It asks what location history you have, and which years each source covers.
7. You choose what to do: trips from your photos, series ticks, a proof dossier,
   a travel history for a form, or a share card.

**What it asks you, and what it will not.** For trips and series it asks you
about the stays and the places your photos show, a group at a time, and keeps
your reply word for word beside each answer. It will not suggest a place, a date
or a route to fill a gap in your photos, and it accepts "I don't remember" as an
answer. Every write is a plan it shows you first. You say yes to that plan, and
after applying it the agent reads the server back and tells you what came out,
including anything that went wrong.

**Some other first prompts:**

- *"Which of my regions could I actually prove? Read-only."* (`evidence`)
- *"Which countries was I in over the last ten years, for a visa form?"* (`history`)
- *"Turn my photos since 2025-01-01 into trips."* (`trips review`)
- *"Which UNESCO sites near my photos aren't ticked yet?"* (`series review`)
- *"Make me a card of my numbers."* (`share`)

**What stays on your machine.** Plans, journals, reviews, dossiers, history and
cards are written into gitignored directories (`workspace/`, `review/`,
`evidence/`, `history/`, `share/`). The tool sends nothing anywhere except to
NomadMania's own API. Your agent's provider does see whatever the agent reads,
coordinates and dates included, so do not point an agent at a source you would
not show its provider.

**Without an agent.** `trips review` and `series review` write an HTML page into
`review/`. Open it in a browser, answer it, and save the answers file it offers.
Then `trips plan` or `series plan` turns that file into a plan, and you read it
with `show -v` before `apply`.

---

## What it does

1. Reads the Photos library on your Mac, and beside it, if you have one, a GPX,
   CSV or GeoJSON track.
2. Turns every coordinate into a NomadMania region, repairing the ids their
   reverse geocoder gets wrong.
3. Finds the stays your photos show and the series items near them, and asks you
   about each: whether it was a visit, how good a one, and where a trip ends. It
   suggests; you answer.
4. Writes a **plan file** from your answers: every intended change, with the
   evidence behind it.
5. You read the plan. Then, and only then, `apply` executes it, and reads the
   server back.
6. Separately, and read-only: indexes the same library into a **proof dossier**,
   so that when NomadMania asks you to verify sixty regions you can answer.

The parts that are hard to get right — a geocoder that returns dead ids, an API
that double-counts, an endpoint that silently downgrades your data — are handled
in the library so you do not have to discover them the way they were discovered
here. [`docs/nomadmania-api.md`](docs/nomadmania-api.md) documents all of it.

### A worked example

The package was built while doing this once, properly, against one real archive
— a day-level photo track of 4,868 days, 2009 to 2026, from a self-hosted
[Immich](https://immich.app) library. That run is the example the docs refer to,
and it went:

| | before | after |
|---|---:|---:|
| Regions marked | 335 | 392 |
| Regions with real dates | 5 | 274 |
| Visits | 377 | 867 |
| Trips | 0 | 183 |
| DARE areas | 20 | 30 |

Four days out of 4,868 stayed unresolved. They are over open ocean, and the tool
left them alone rather than snapping them to the nearest land.

Your numbers will look nothing like these, and that is the point: the shape of
the work is the same whether you have seventeen years of photos or one holiday.

That run came before today's commands: it worked from a day-level track with
the library and one-off scripts. The commands start from the Photos library
now, and ask you about each stay instead of cutting a track into trips by
themselves.

---

## Proving it — the other half of the problem

Getting the regions onto the profile is the easy half. NomadMania does not run
on trust: its highly ranked travellers are **verified**, and verification is a
human committee asking you to prove a random sample of what you claim.

| | when it happens | the sample | the bar |
|---|---|---|---|
| UN countries | mandatory in the top 100, or claiming all 193 | ~40 countries, weighted to the hard ones | all of them, within 3 months |
| NM regions | mandatory in the top 50, usually asked around 600 regions | 60 regions | **45 must be Class 1**, within 6 months |
| Supreme | optional, 600+ regions, a year after the first | 25 countries + 40 regions, aimed at the difficult ones | 95%, renewed every 11 months |

Failing is not just a missing badge: they reserve the right to freeze the
profile, delete as many regions as they see fit, or mark the account a **Ghost
User**, excluded from every ranking. Re-verification is forced after five years,
or immediately if a region count jumps.

Their **Class 1** list reads like a description of a geotagged photo library —
selfies with a prominent landmark, *serial photos within the region*, dated
diary entries, hotel bills in your name, ATM withdrawals with a location and a
date. **Class 2** — ordinary photos, a friend vouching, a map of the route — is
filler for the remaining fifteen.

So a traveller with fifteen years of photos, footage and paperwork already holds
the evidence. What they do not hold is an **index**. When sixty region names
arrive with a six-month clock, the work is finding five defensible photos for
each one across a hundred thousand assets, by hand, region by region. That is
what `wanderfill evidence` is for:

```bash
wanderfill evidence --check-dates --out evidence
wanderfill evidence --out evidence --copy --documents ./paperwork
```

It reads your claimed regions from NomadMania, reads the photo library locally,
attributes every photo to a region against the **live polygons**, and writes:

- **`index.md`** — every claimed region graded `strong` / `serial` / `thin` /
  `none`, the regions with nothing to show listed first, and per region a
  shortlist of exhibits chosen for *spread* — different days, different places
  inside the region — because that is what "serial photos" means. Search it by
  region name on the day the sample arrives. Photos of **every origin** are
  graded, so every exhibit names its origin (`origin own-camera`, `glasses`,
  `airdrop`, `fresh airdrop` for one that came within a minute of being taken,
  `other` or `unknown`) and its camera model where the library has one: an
  AirDropped or saved photo is somebody else's camera until you say otherwise. The terminal counts the exhibits by origin.
- **`evidence.json`** — the same, with asset uuids, coordinates, file paths, and
  each exhibit's `origin` and `camera`.
- when the photos of your own camera in the dates read name **more than one
  camera model**, a list of the models with their counts, at the top of
  `index.md`, in `evidence.json` (`cameras`) and on the terminal. A phone of
  somebody else's signed in to the same Apple ID imports as your camera; the list
  says which models there are, not whose. `trips review` and `series review`
  print the same list for their dates. Nothing changes which photos count, and
  one model (or none recorded) prints nothing: two phones of one model look like
  one.
- **`export-from-photos.applescript`** — because most of a modern library is a
  thumbnail with the original in iCloud. This pulls the shortlisted originals
  down and lays them out one folder per region, ready to attach.
- with `--check-dates`, a table of **regions whose photos fall outside the visit
  dates on your profile** — a claim dated wrong reads as guessing, and that is
  exactly what a committee looking for records that "don't correspond to the
  reality on the ground" is looking for.
- with `--documents`, your own paperwork indexed alongside — drop the hotel bill
  into `paperwork/0292-iceland-south/` and it appears in that region's section.
  Filed documents are **listed, never graded**: a file called `hotel.pdf` could
  be anything, and a tool that scored it would be inventing proof.

It also runs the audit backwards, listing regions that have photos in them and
**no visit on your profile** — which is the importer's to-do list, not something
this command acts on.

### What it will not do

- **It writes nothing to NomadMania.** No plan, no `--apply`; there is nothing
  to apply. It is the one command whose output is aimed at you.
- **It does not decide anything is proven.** A photo proves a *camera* was
  somewhere. It can read Apple's front-camera flag, so it knows a selfie from an
  ordinary photo; it cannot see whether a landmark is in the frame.
- **A region graded `none` is not a region you did not visit.** Batteries die
  and film has no EXIF. It is a region whose proof is somewhere other than this
  library — and knowing which ones those are, before anyone asks, is the point.
- **Photos somebody sent you in Messages are excluded at the source**, along with
  screenshots. A friend's geotagged photo is evidence about their travel. One they
  AirDropped, or that another app saved, is not excluded; `asset.origin` tells it
  apart where the library recorded the importer.

### What "serial photos" is taken to mean

A region earns `serial` on one of three routes, and every threshold is a flag
you can change — they are guesses about how *you* travel, and the dossier prints
the ones it used:

| route | test | flags |
|---|---|---|
| a stay | ≥3 photos inside the polygon, ≥1 km between the furthest two, over ≥2 days | `--min-shots` `--min-spread-km` `--min-days` |
| a day trip | the same, in one day, across ≥3 separate spots **spanning ≥2 hours** | `--min-spots` `--min-hours` |
| too small to cross | ≥2 spots on ≥2 days, for a region that measures under 8 km | `--min-small-spots` `--small-region-km` |

The hours matter more than they look. Eight photos across 34 km sounds like
serial coverage of a region until you read the timestamps and find they span two
and a half minutes — that is a plane window, and a verifier reading the same
timestamps will say so. On the run this was built against, the hours rule
reclassified fourteen regions, every one of them a drive-through or a flight.

The small-region route is granted by **measuring the polygon**, never by
noticing that the photos are clustered. Two days in one hotel in Nairobi looks
identical in the data to two days in Vatican City, and only one of them is a
visit.

### Two numbers, and deliberately no verdict

The command projects a 60-region draw twice: once assuming every claimed region
is equally likely, and once drawn from the least-photographed half of your
profile — because NomadMania say their sample "always includes some of the most
difficult countries on the planet", and difficult places are where photo
libraries are thinnest. The gap between those two numbers is the size of your
exposure.

There is no ready/not-ready flag, on purpose. A serial photo set is evidence you
can hand over; whether it *passes* turns on landmarks and faces and is the
committee's call. A tool that printed "ready" would be making a promise on their
behalf, and somebody would stop collecting evidence on the strength of it.
Regions whose photos contradict the dates on your own profile count toward
neither number.

## Sharing it — a card of the numbers

```bash
wanderfill share                       # 1080×1920 story, dark
wanderfill share --size all            # plus a square and a 1200×630 link card
wanderfill share --theme paper --anonymous --handle @you
```

It draws UN, ATLAS and NM regions, your rank, DARE and KYE, and a map of
every region the profile has marked — the numbers the site shows, read from
the endpoints the site reads them from, never derived here. Files land in
`share/` with a `stats.json` saying exactly what the picture claims. Nothing
is posted anywhere; the command has no way to.

UN is the 193 member states. ATLAS — "Additional Territories, Lands and
States" — is the list that replaced UN+ on 11 November 2026: 137 places on
launch such as Hong Kong, Gibraltar, Greenland and Abkhazia, and no UN
member. Its size is the profile's own `atlas_count`, not a constant, because
NomadMania reviews it every year. Every number on the card is `score_*` from
`profile/get-profile-data`, the request the profile page itself makes. An
earlier version counted UN+ from the 196-row SLOW/YES country list and put
104 on the card of a profile showing 121; nothing here recomputes a score now.

Needs Pillow (`.venv/bin/pip install -e ".[share]"`, which `[all]` includes), and the `geo` extra for the
map; without it the card is numbers only. Fonts come from the machine — the
faces macOS ships with, then the common Linux ones, then Pillow's built-in
one — or pass `--font`.

## A marker in your bio that only you can read

```bash
wanderfill bio show --public          # reads only: the marker, and what the public page shows
wanderfill bio set --set cli@m5x=2026-12-07T12:00Z   # a key in the marker; a preview
wanderfill bio set ... --confirm --expect <hash the preview printed>
```

`bio set` keeps one HTML comment at the end of your bio, the **marker**, and never touches
the text around it:

```html
<!-- wanderfill {"cli@m5x":"2026-12-07T12:00Z"} -->
```

It holds a small map of strings, for state that should follow you between devices: which
one did what, and when, for the apps and the command line to read from one another. The
site's editor keeps the comment when you save the form, `user/get-settings` returns it to
your token, and the public profile strips it. Private from the public, then, not secret:
anything holding your token can read it, so a credential does not belong in it.

`--line` adds one public line after the comment, plain text. Emoji are stored and shown
(as the site's emoji images); a link is not: the public page prints an `<a>` as its text
and a URL as text, and runs the bio's paragraphs together (all measured 2026-12-07).

A save sends the bio and your avatar, and nothing else. The settings endpoint deletes
the avatar when a save does not re-upload it, so the command fetches
`/img/avatars/original/<id>.png` and sends it as the site's form does: several MB on
every save, so write the marker at the end of a session, not on every step. It never
sends a link: a changed link goes back to NomadMania's review and off your profile. It
previews first, sends once with `--confirm --expect HASH`, and reads the settings back
field by field. The server keeps one bio, not a merge: two devices that save at once
lose one of the two, so read, change your own key, save, and read again.

## Carrying it to Most Traveled People

`wanderfill mtp` marks on your [mtp.travel](https://mtp.travel) profile what follows from
your NomadMania one. MTP is a separate site with its own regions, and like NomadMania it is
public, ranked and unaffiliated with this project; the risks above apply to it too.

```bash
wanderfill mtp whoami                                   # which MTP account
wanderfill mtp crosswalk --out crosswalk.json           # both maps, by polygon: slow, once
wanderfill mtp plan --list locations --crosswalk crosswalk.json --plan plan-mtp.json
wanderfill mtp plan --list whss --plan plan-mtp-whss.json     # or capitalCities, uncountries
wanderfill mtp apply plan-mtp.json                      # a dry run; --confirm sends it
```

It needs `MTP_SESSION` beside `NM_TOKEN` in your `.env`: the value of the cookie
`__Secure-better-auth.session_token` on mtp.travel, from the browser's storage inspector. It
is a credential, and lasts about a week.

A region carries over only when at least 97% of the NomadMania region's land lies inside one
MTP region; the rest allows for borders the two maps draw differently. MTP then marks that
region's UN country, TCC and ISO entries by itself. A region that straddles several is counted as open and is
left to you, and so is a site or a capital whose name differs between the two (`--also
NM_ID=MTP_ID` adds the one you matched). MTP keeps no dates and no trips. A check shows on your
public activity feed, and **no command here takes one off**: on MTP, unchecking a country
unchecks its regions, so that is yours to do on the site. What the site's requests look like
is in [`docs/mtp-api.md`](docs/mtp-api.md).

## Answering travel-history questions

The same history answers questions other people ask you. A UK visa form wants
"countries visited in the last ten years, excluding the EEA, Switzerland, the
US…, with the date of the first trip". ESTA wants a yes or no on Iran since
2011. A tax adviser wants days per country in a tax year.

```bash
# where was I?
wanderfill history where 2024-03-01..2024-04-15 --track track.csv

# a visa form: first trip to each country in ten years, excluding a list
wanderfill history trips --since 10y --exclude uk-form,uk --first --track track.csv

# ESTA: the VWP-restricted list since 1 March 2011
wanderfill history check --countries vwp-restricted --since 2011-03-01

# every trip since a year (--since, --until and either end of a period take YYYY or YYYY-MM)
wanderfill history list --since 2016

# days present per country in the UK tax year 2025/26
wanderfill history days --year 2025 --tax-year uk

# absences from a home country, five years back
wanderfill history absences --home ES --since 5y
```

It reads every visit on your profile *and* the photo library or track, and
lists each trip with what each source says, so you can see where they
disagree. Country groups mix with codes and subtract (`eea,ch,-ie`), and
every run prints exactly which countries a group expanded to and as of when.

It is built for a form that is a **legal declaration**, where leaving a
country out is the dangerous mistake:

- A profile visit with only a year, or no date at all, is listed as **CHECK**
  — never dropped, never given an invented date.
- A country seen only at aircraft speed goes on a separate
  "overflight — you decide" list.
- "No" is never bare: it is "no evidence in sources covering 2018 → 2026".
- A day whose map tile did not arrive is **not read**, never "no data" and never
  a day away. It is listed on its own, and until a re-run reads it no count,
  absence or trip edge it touches is given as final.
- A short gap with the same country on both sides is filled and labelled
  `bridged`; a gap between two countries is left open ("left between Mar 3
  and Mar 9") rather than guessed.
- Territories (the Canaries, Hong Kong, Bermuda…) are listed on their own
  by default and are not removed by excluding their sovereign. `days` and
  `absences` fold them into the sovereign by default; `--territories separate`
  lists them on their own there too.
- A region the live data ties to no country is listed as `unmapped: …`, never
  dropped. That is Antarctica, but also Greenland, French Polynesia and
  Somaliland, which NomadMania gives no second flag — so read those rows
  yourself: a form asking about Denmark or Somalia will not find them.

Two things it cannot tell apart, and you can:

- Every day inside a dated profile visit counts as a day present, even when
  your photos that day are somewhere else. The `agree` / `disagree` column
  compares only the first and last day of each source, so it will not always
  flag this.
- A photo somebody AirDropped or messaged you counts as you being there.

Output lands in `history/` as Markdown, CSV and JSON. It is a dated record of
where you sleep: it stays on your machine, and it is gitignored. It does not
fill in or submit any form, and it does not decide what a form counts as a
visit — you sign the declaration, not the tool.

## On a slow connection

Nomads are routinely on hotel wifi and roaming data, so the read-only commands
— `history`, `evidence`, `share` — are built to spend little and to say what
they spent:

- **Every request asks for gzip.** The region catalogue is 173 KB plain and
  42 KB compressed; the country list 48 KB and 8 KB.
- **A local cache** in `~/.local/share/wanderfill/cache` holds the region
  catalogue for 30 days (NomadMania changes it a few times a year) and your
  visit records per region. A region's records are reused only while its live
  summary — visit count, first and last year, best quality — is unchanged, and
  for at most 7 days. That summary misses some edits: a date moved, or a visit
  deleted and another added in the same year. So the visit cache is **on for
  `history where`** (recall) and **off for the form queries** — `trips`,
  `check`, `days`, `absences`, `list` read every record live unless you pass
  `--cached`. When it is used, the report says so in its header.
- **Bulk reads go four at a time, over kept-alive connections.** A slow link
  costs ~0.9 s of latency per request whatever its size, and a fresh HTTPS
  connection adds a TLS handshake and a few KB of certificates on top: ten
  small reads took 7.2 s fresh and 2.8 s kept alive. Writes stay one at a
  time, at human pace, on a fresh connection each, and are never retried — a
  write sent down a connection the server had already closed would have an
  unknown outcome. With `HTTPS_PROXY` set, everything goes through urllib so
  the proxy is not bypassed.
- **Progress every couple of seconds** on stderr, `-v` for every request, and a
  closing `network: N requests, X KB` line.

`plan`, `series`, `apply`, `check`, `delete`, `sync-header` and `export` never use the cache: a drift
check, a deletion read-back or a profile snapshot read from a cache would
pass for the wrong reason. A test fails if a cache reaches any of them.

If the tiles name a region the cached catalogue does not have, the catalogue
is treated as stale and read again, rather than filing those points as
"unresolved".

A map tile that does not arrive is asked for twice and then given up on for that
run. Points that needed it are placed nowhere, and the run says how many, in its
files too. Run it again to retry them.

---

## Ethos

These are constraints in the code, not aspirations in a document.

- **Your account only, your data only.** No reads of other users, no leaderboard
  scraping. Those endpoints are not in the client.
- **It never deletes what it computed.** The one way to take something off the profile is
  `wanderfill delete <kind> <id>` — a visit, a trip, a region's visits, a DARE
  mark or a KYE tick — and it takes one id you name yourself, shows what goes,
  does nothing without `--confirm` and a `--reason`, journals the full record
  before sending anything, and reads the server back afterwards. If that
  read-back cannot prove the thing is gone, the journal entry stays open and
  blocks every further deletion and apply on that account until you have looked
  yourself. It is not a plan op and cannot be: a plan
  is something the tool worked out, and a deletion must never be. A test
  asserts those five are the only removing methods in the client. One command
  replaces instead: `wanderfill sync-header <trip_id>` widens a trip's dates to
  span its regions, and the server does that by deleting the trip and its visits
  and creating them again under new ids. One trip per run, the same preview,
  `--confirm`, `--reason` and journal, and not a plan op either.
- **It never invents travel.** Only regions containing an observed point are
  claimed. No interpolation between points, no "you must have crossed X to get
  from A to B". This is a scored competition; an inferred region is a fabricated
  score, and it is you who gets accused of cheating, not the tool.
- **Rate-limited to human speed**, with an identifying User-Agent so NomadMania
  can rate-limit or block this specifically rather than a whole traffic shape.
- **No telemetry, ever.** Everything runs locally. Location history is among the
  most sensitive data a person has.
- **No bundled NomadMania data.** The region catalogue and polygons are theirs.
  They are fetched at runtime and cached in your own directory.
- **No hosted version.** Nothing that holds somebody else's token.

---

## Use

```bash
# read-only: a snapshot of your regions, DARE and visits, to compare against later
wanderfill export --full --out workspace/profile.json

# read-only: which of your claimed regions could you actually prove?
wanderfill evidence --check-dates --out evidence

# read-only: your UN / ATLAS / NM numbers as a story, a square and a link card
wanderfill share --size all --out share

# read-only: travel history for a visa form, ESTA, a tax year or plain recall
wanderfill history trips --since 10y --exclude uk-form,uk --first

# a private sync marker at the end of your bio (and an optional public line)
wanderfill bio show
wanderfill bio set --set cli@m5x=2026-12-07T12:00Z

# see what each trip-segmentation setting produces for a track. Writes nothing.
# The second file maps coordinates to regions: the cache that `evidence` and
# `history --track track.csv` fill, ~/.local/share/wanderfill/coords.json
wanderfill sweep track.csv ~/.local/share/wanderfill/coords.json

# unticked series items with one of your photos near; you answer them in a conversation
# (ask, answer) or on the page, and the answers become a plan, one series each
wanderfill series review --since 2024-01-01
wanderfill series ask review/review-<hash>.json
wanderfill series answer review/review-<hash>.json series-answers.json \
    --said "the first yes, the second no" --item 22:101=y --item 22:102=n
wanderfill series plan review/review-<hash>.json series-answers.json --series 22

# the stays your photos show; you answer them the same way, and the answers become trips
wanderfill trips review --since 2024-01-01 --track track.csv   # or --no-track
wanderfill trips ask review/trips/trips-<hash>.json
wanderfill trips answer review/trips/trips-<hash>.json trips-answers.json \
    --said "Aldmoor 3, Berrow 2" --run 1:2031-05-01:2031-05-03=3 --run 2:2031-05-03:2031-05-06=2
wanderfill trips plan review/trips/trips-<hash>.json trips-answers.json

# read a plan
wanderfill show plan.json --verbose

# execute it — dry run by default
wanderfill apply plan.json
wanderfill apply plan.json --confirm

# undo ONE thing you have identified yourself (ids from `export --full` / `state`)
wanderfill delete visit VISIT_ID --region REGION_ID   # shows it, sends nothing
wanderfill delete visit VISIT_ID --region REGION_ID --confirm --reason "never went"
wanderfill delete trip TRIP_ID --confirm --reason "..."       # the trip AND its visits
wanderfill delete region REGION_ID --all-visits --confirm --reason "..."  # every visit on it
wanderfill delete dare 1142 --confirm --reason "..."          # un-mark one DARE area
wanderfill delete kye 570 --confirm --reason "..."            # un-tick one KYE quadrant

# widen ONE trip's dates to span its regions. The server deletes the trip and its
# visits and creates new ones: every id in it changes.
wanderfill sync-header TRIP_ID                               # shows it, sends nothing
wanderfill sync-header TRIP_ID --confirm --reason "extended after it was written"
```

There is deliberately **no command that computes and writes in one step.**

## As a library

```python
from wanderfill import NomadMania

nm = NomadMania(token=os.environ["NM_TOKEN"])

catalogue = nm.regions()                     # the live 1381-region list
visited   = nm.visited_region_ids()
visits    = nm.visits_for_region(292)        # ALL of them — see below

# reverse geocode; share=0 is enforced, never optional
hit = nm.region_at(41.8902, 12.4922)
```

The most recent trip is usually the one no server has seen yet — the phone has
not synced and the self-hosted library stops weeks ago. The local Photos library
does have it:

```python
import datetime as dt
from wanderfill.sources import load_photos

track = load_photos(since=dt.date(2026, 8, 1))   # per-photo points, not per-day
```

Per-photo resolution matters on the road: a day driving from Czechia through
Austria into South Tyrol averages to one coordinate in one region, and the other
two are simply lost.

The same library read the other way — one record per photo, identity intact —
is what the dossier is built from:

```python
from wanderfill.evidence import build, render_markdown
from wanderfill.sources.photos_app import load_photo_assets

assets = load_photo_assets()          # uuid, timestamp, coordinate, selfie flag
```

Not every photo in a library came from its owner's camera. Each asset says where
it came from, and either reading can be limited to it:

```python
from wanderfill.sources import PhotosAppSource

src = PhotosAppSource(origins=frozenset({"own-camera"}))   # or glasses, airdrop, other, unknown
own = list(src.assets())
src.importer_column                   # False when the library records no importer at all
```

Nothing is filtered unless you ask. A library from before Photos recorded the
importer reads as `unknown` throughout, so that filter would drop your own photos
from those years: compare the days by `asset.origin` rather than filtering blind.

## Do you have a home?

The single question that changes the output most, and the one every other trip
importer answers for you without asking.

```python
segment(days, home="infer")      # home = the region you spent most of that year in
segment(days, home=[292])        # home = these regions, stated
segment(days, home=None)         # no home. Every day is travel.
```

`home=None` is not an edge case. If you are genuinely nomadic, any other setting
silently removes the region you spent the most time in from your own trips.

`client.home_regions()` reads what you told NomadMania in your profile — but
that is a hint, not a fact. Settings go stale: a home set five years ago sits
there long after somebody stopped having one. The library will not use it unless
you pass it.

`segment` is for a day-level track. If you have photos, the next section asks no such
question: it shows you the stays and you say what was a trip.

## Trips: stays to answer

`wanderfill trips` turns your photos into questions, and your answers into one plan of
trips. It sends nothing to the profile.

```bash
wanderfill trips review --since 2024-01-01 --track track.csv   # writes the list, and a page
wanderfill trips ask review/trips/trips-<hash>.json            # the questions, as text
wanderfill trips answer review/trips/trips-<hash>.json trips-answers.json \
    --said "your reply, word for word" --run ID=3 [--words ID="your words"] [--cut ID=cut]
wanderfill trips plan review/trips/trips-<hash>.json trips-answers.json
wanderfill show -v plan-trips.json && wanderfill check plan-trips.json
```

You answer on the page in a browser, which an agent opens for you (see `AGENTS.md`), or,
if you ask for it, in a conversation with the agent asking. Both make an answers file of one form; the page saves a whole file and reads
none, so keep the two apart. **`ask`** prints what still
takes an answer, grouped by the trip it would be in, with what the page shows of each stay;
`--answers FILE` leaves out what is answered, and `--json` is the same for a program. It
suggests nothing. **`answer`** writes your answers into the file: `--said` is your reply
as you wrote it, and is kept beside every answer taken from it and in the plan's proof;
`--words` are the words that release a held stay. The file is checked as `plan` checks it
before it is written. An answer already there is changed only with `--replace`, which
changes only what is given, and every reply is kept in order. Nothing else ever writes the
file for you.

A file the page saves also says when it was saved, by the clock of the device the page was
open on, and how many of the list's questions it answers (`saved_at`, `answered`, `of`).
`trips plan` and `series plan` print them with what the file decides between stretches and
what it still leaves open (stretches with no answer, suggested cuts left blank, held stays
with a quality and no words), so that two downloads can be told apart and a file with an
open question never reads as complete. The time orders nothing for sure: ask the owner which
file they saved last. The counts are checked against what is in the file. `answer` takes them out when it changes the file, for they are no
longer true of it. A file without them, from a conversation or an older page, is read as
before.

**`review`** reads the whole Photos library, places each photo of your own camera on the
map (and of your Meta glasses, with `--origin glasses`), and finds **runs**: days with a photo on the ground and strictly inside one region,
by a clock that can be the local one. Photos taken at speed, beside an impossible jump, on
a border, or with no zone prove no day. A run goes on over a day with no photo at all, but
not over a day with a photo somewhere else, or with photos that have no coordinate and no
others. It reads every visit of those regions, and every trip of those years, and writes a
page and its list into `review/trips/`.

**Meta glasses.** Ray-Ban, Oakley and other Meta glasses come into Photos through the
Meta AI app, photos and videos alike, and are not read unless you ask:
`trips review --origin glasses` (and `series review --origin own-camera --origin
glasses`). They have no GPS of their own: the app stamps each one with the phone's
position, which can be stale. So each is held against your own camera, by the camera
photo nearest to it in time within the hour: one 10 km or more from it, at more than
`--fast-kmh` between them, is *against your camera* and proves no day. Nearer than that,
`trips review` asks the map: the nearest camera photo strictly inside another region, at
more than `--fast-kmh` (or at the same moment), rejects it too. Only the nearest decides:
at the gate with your camera beside you, the photo you take from the air later does not
reject the glasses. A rejection holds for the whole
frozen fix, every glasses shot in a row with that coordinate, however long after. A
rejected shot is never a flight day or a day beside a jump, and a glasses shot elsewhere
releases no hold on a stay unless your camera is in that region the same day. The list
says, run by run, how many of its photos are of the glasses, and a run on the glasses
alone says so. The review prints how many there are, by model; a pair that was not
yours is yours to spot.

A made-up journey, as the page shows it:

| | days | |
|---|---|---|
| Aldmoor | 1 to 3 May | |
| Berrow | 3 to 6 May, no photo on the 5th | moved on the same day, so both have the 3rd |
| Cray Islands | 7 to 9 May | **held**: a visit with no date is on the profile, and may be this one |
| Dunvale | 10 to 11 May | |
| Elstow | 12 to 14 May | |
| Grayport | 16 to 17 May | **held**: no later photo elsewhere, so it may not be over |

You give a quality to each of the five, write what you remember about Cray Islands, in
your own words, and leave Grayport blank. That is one trip of five regions, 1 to 14 May,
each region with its own days. With no words for Cray Islands it would be no trip at all:
what is not answered is never guessed, and half a journey is not planned.

**Flight days.** At the airport on the first or last day a phone often has only photos
taken at speed, and those prove no day. So one day beside a run, at each end at most, is in
it if it has such a photo strictly inside the region, with nothing seen elsewhere between
that photo and the run, and only silent days between. A region with photos in flight only
is never a run. The limit: after a night flight a phone can still say the old place the
next morning, so this can be a day too many. The page names the day and its photos and has
a button, "Leave this day out", which you can take back.

A day whose photos there are only beside an impossible jump is **out**: a phone keeps its
position through a flight, and such a photo says the old place as often as not. The page
shows it and has a button, "Include this day", which you can take back, wherever the stay
with that day would pass every check that it passes without it. Where it would not, the day
is shown and has no button. Including a day releases nothing. `--no-flight-days` turns both
off.

A run that may be one that is on the profile already, or the second half of a stay, is
held. Some reasons are released by your own words (`open`, `brief`, `layover?`,
`undated`). Nothing releases the others: a day shared with a visit that is there, nothing
to show that you left in between, a map tile that did not arrive, a region that is not in
the catalogue, a run over `--since` or `--until`, two clocks that cannot both be right.
One with a visit of exactly its days, or of those and a day beside a jump, is greyed and
left out. The page opens with what to do in four steps, and shows only the runs that can
go into a trip. The others are folded away in their place in the order, and a search box
finds a region by its name. Between two runs the page
asks whether a new trip starts wherever something suggests it: a flight, days with nothing,
a run that is on the profile.

A trip can have a region once. Two stays in one region with other regions between them
are two visits, so a journey that comes back through a place, A, B and A again, has to be
two trips: press "A new trip starts here" somewhere between the two
stays in A. Any place between them will do, not only a suggested one, and you pick it.
Until you do, the trip is not made, and the page says which two stays it is about.

| flag | what it does |
|---|---|
| `--since`, `--until` | the first and the last day, by the photo's own clock |
| `--track FILE...` or `--no-track` | one of them is needed. Every place of every day in it is read. A row proves no day; on a day with no photo, in another region, it ends a run |
| `--gap-days N` | with 1, every day with no photo ends a run; with 2, one such day does not; with N, up to N-1 in a row do not. 2 unless you say. A table shows the other settings |
| `--fast-kmh N` | over this a photo is in the air; 150 unless you say |
| `--no-flight-days` | a run begins and ends on a day with a photo on the ground, and no day beside a jump is shown or can be included |
| `--spans FILE` | stretches that prove nothing, as for `series` |
| `--focus ID[,ID...]` | regions you name: the page shows only the trips with a stay in one of them, whole, with their other stays, and the trip before one that starts at a stay that may not be over. What is not shown takes no answer and holds none of them |
| `--home ID[:FROM[:TO]]` | a region that was your home, from FROM to TO (inclusive; either may be left out), and may be given again. A stay whose days on the ground are all inside (a flight day beside it does not count) takes no answer and ends one trip and starts the next; one partly inside is asked about as any other, and named. Nothing asks for a home unless you give one: your profile's homebase is only printed as a hint |
| `--library`, `--out` | another Photos library, another directory |

The first run is the slow one: it reads the map tiles for your whole library, which later
runs find on the disk. After that, placing takes about 13 seconds for 100,000 photos at
different coordinates (made-up photos, tiles already in memory).

**`plan`** takes the list and the answers, and reads the profile again. If a visit of a
region on the list, or a trip over the same days, is not what the list shows, there is no
plan: run `review` again. A trip with no dates at all is over no day: it is not on the
page and refuses nothing, and the visits in it are read with those of their regions. It
writes `plan-trips.json`, or `--plan FILE`, and never
replaces a file. It says how many regions will be marked and how many visits will be
stored and mark nothing (a transit does not mark a region), and refuses more than 50
region visits unless `--max-rows` says more. A list `review` could not make from all it
covers (exit 3) is refused before anything is read, unless `--incomplete-ok`: only when
the owner, told so, chooses it. The plan then keeps what was not read in
`params.incomplete`, and `show`, `check` and `apply` print `INCOMPLETE LIST`. `series plan`
does the same for a list with map tiles it could not read. Then `show -v`, `check` and
`apply`, as for any plan. Nothing but `create_trip` is ever in it.

| exit | `trips review` | `trips plan` |
|---:|---|---|
| 0 | both files written, also when the list is empty | the plan is written, or no trip comes of the answers and none is |
| 1 | no token | no token; a list or answers that cannot be used, too many region visits |
| 2 | an error, and no file; a track that cannot be read is one | an error, another account, a profile that has changed, a plan file that exists |
| 3 | both files written, and something could not be read (a map tile, a row of a track), so the list is incomplete and says so, on the page; `plan` refuses it unless the owner chose `--incomplete-ok`: run it again | |

The files in `review/trips/` say where you were and when. They are readable by you alone
and ignored by git.

---

## The design, in one paragraph

**Computation never writes, and writing never computes.** A plan file sits
between them, carrying the ops, their evidence, a fingerprint of live state at
plan time, hashes of the sources, the segmentation parameters, and the account
id it was built for. From that one primitive you get dry-run, review,
idempotency, resume and reproducibility. `apply` takes a plan file and nothing
else; it refuses to run if the account differs, if state has drifted since
planning, if the snapshot fails or comes back without its lists, if a visit it
would add or move is already there with the same dates, if something it wrote
before is gone, if an item it would tick is not in its series any more (a rename
is not detected), or if the op count exceeds a ceiling.

---

## The traps this package handles for you

Full detail in [docs/nomadmania-api.md](docs/nomadmania-api.md). Each of these
cost a wrong write or a wrong number the first time.

| Trap | What this package does |
|---|---|
| `add-visit` silently creates a phantom single-region trip | Documented on the method; the journal records the trip id |
| A visit counts whether standalone **or** trip-owned, so naive trips double-count | `visits_for_region` returns both kinds; `split_first_and_repeat` keeps totals honest |
| `trips/new-trip` requires a junk `regions` field before it will read `regions_json` | `create_trip` sends both, reproducing the site's own bug deliberately |
| `update-visit` replaces the whole record and silently downgrades `quality` | `quality` is keyword-only, required, and raised to `max()` of the live value |
| `update-visit` moves a trip-owned visit but not the trip's own dates, so the trip reads shorter than its region | `sync_trip_header` re-saves the trip as the site's Save does, rebuilt from the server's rows with their qualities kept, and reads back one visit per region. The server does not edit in place: it deletes the trip and its visits and creates new ones, so the method follows and returns the **new** trip id. It only ever widens: before anything is sent it refuses a header that would get shorter at either end, a row and visit that disagree on quality or dates, and dates it cannot read. Its one caller is `wanderfill sync-header <trip_id>`: the preview makes the same refusals and prints every id that will die, `expect_rows` binds the write to it, the whole trip is journalled first, and a save that is not proved, another trip that is new or changed beside the replacement, or a refusal after which the trip, its visits and the listing of its years do not all read as before, stays open and is never sent again; `test_sync_header_refuses_to_shorten_either_end`, `test_sync_header_refuses_when_a_row_and_its_visit_disagree_on_dates`, `test_sync_header_is_not_a_plan_op`, `test_sync_header_across_new_year`, `test_sync_header_refuses_when_the_trip_changed_since_the_preview`, `test_sync_header_previews_every_refusal`, `test_sync_header_dry_run_prints_that_every_id_will_change`, `test_sync_header_journals_the_whole_trip_before_the_write`, `test_sync_header_that_cannot_prove_the_save_stays_open_and_says_what_is_known`, `test_sync_header_refused_by_the_server_closes_only_if_the_trip_is_still_as_it_was`, `test_sync_header_with_a_good_replacement_still_fails_on_any_other_trip_that_changed`, `test_listing_changes_ignore_order_and_nothing_else`, `test_sync_header_that_sent_nothing_says_so`, `test_sync_header_takes_exactly_one_trip_id`, `test_sync_trip_header_has_no_caller_but_the_sync_header_command` |
| `/ajax/settings/` keeps a field the save leaves out, except the avatar: left out or empty, it is deleted. Links are stored as `{link, active}` but sent as bare strings, and a changed one goes back to review | `save_bio` sends `update2`, the bio and the avatar re-uploaded from `/img/avatars/original/<id>.png` as the site's form does, never a link; refused before sending without the picture; one attempt; the settings read back, anything but the bio and the ranks that moved is `VerificationFailed`; `test_settings_save_resends_the_avatar_or_the_server_deletes_it`, `test_settings_save_never_sends_a_link_or_any_other_field`, `test_settings_save_reads_back_and_names_every_other_field_that_moved` |
| A visit can carry a **year with no month or day**, and reading that as undated erases it on write-back | `YearOnly`; `update_visit` refuses to make a date vaguer without `allow_vaguer` |
| `slow/get-slow-app`'s `yes` is batch-computed and lags, so one reading looks broken | Renamed `yes_stored`; `yes_scores()` recomputes the published rule |
| A country marked visited with no year scores **8**, so backfilling an old date makes YES *worse* | Documented with the eight-year break-even before any backfill is proposed |
| Nothing fills KYE in from your visits, and a photo from a plane window sits in a cell like a week on the ground | `mark_kye` only ever sends `1`; `grade.py` scores candidates by implied speed, not point count |
| `quickEnter/updateTCC` names its id field `region` but takes a TCC id, and region and TCC ids overlap | `mark_tcc` carries the id in `item` and refuses any id not in `tcc()`'s list of 16 |
| A write retried after a lost response duplicates it | Reads retry, writes do not; an unanswered write raises `UnknownWriteOutcome` and leaves the journal open |
| urllib follows a redirected read and sends `NMTOKEN` along, to another host and over plain HTTP; over a kept-alive connection the redirect's body was read as the answer | No request that carries the token follows a redirect, read or write, on any path: a 3xx on a read is a `TransportError` naming the status and the host, and is not retried. Tiles and avatars carry no token and still follow; `test_a_redirect_on_a_read_is_not_followed`, `test_a_redirect_on_a_kept_alive_read_is_not_followed`, `test_a_redirect_with_a_truncated_body_is_still_a_redirect`, `test_a_redirected_read_through_a_proxy_is_not_followed` |
| A 500, a redirect, an HTML page or a toggle that does not say `OK` looks like a failed write, and so does an error on the read-back after one that succeeded; closing the journal there lets the next run send it again | Writes never follow a redirect; a 3xx, a 5xx, a 408 or a non-JSON answer to one is `UnknownWriteOutcome`, a failed read-back is `VerificationFailed`, and only a refusal closes the entry, an apply's or a deletion's by the same rule; `test_a_500_on_a_write_is_an_unknown_outcome`, `test_a_redirect_on_a_write_is_an_unknown_outcome`, `test_a_delete_whose_readback_errors_stays_open`, `test_a_delete_closes_on_the_refusals_an_apply_closes_on`, `test_a_dead_read_back_after_a_delete_stays_open` |
| Any JSON object that was not `ERROR` counted as a write that landed, and a trip with no id in its answer as one that could be read back | The six plan kinds sent to the modern API must be answered `result: OK`, a trip with a `trip_id` and an added visit with a `visit_id`; anything else is `UnknownWriteOutcome`, the entry stays open and the run stops. What a deletion is answered was not recorded, so its read-back settles it; `test_a_write_answered_without_ok_stops_the_run_and_stays_open`, `test_a_delete_answered_without_ok_is_settled_by_its_read_back` |
| A journal is named after the plan's basis, so re-planning, or a deletion journalled in another directory, hid a write nobody had confirmed | `open_entries` reads every apply and delete journal of the account in `--workdir` and the default directory, and any open entry blocks both commands; a journal in a third directory is not seen; `test_replanning_does_not_hide_an_open_write` |
| A journal line torn by a crash was skipped, and any phase that was not `open` closed an entry | Each line is fsynced, and a new journal's directory and that one's parent before its first line: one that cannot be opened or synced stops the run with nothing sent, and only a platform that cannot sync a directory is let past; no directory is ever removed; a line that is not a readable `open` or `done` raises `JournalCorrupt` with its file and line, and the owner repairs it by hand; `test_a_new_journals_directory_entry_is_on_the_disk_before_the_request`, `test_a_directory_sync_that_fails_stops_the_run_before_it_sends`, `test_a_run_after_a_failed_parent_sync_syncs_the_parent_before_it_writes`, `test_a_torn_journal_line_refuses_instead_of_vanishing`, `test_only_done_closes_an_open_entry` |
| Two runs at once both read the journal before either had written to it | `account_lock` on the same directories, refused at once if held, and so is a directory that cannot be read or locked; without `fcntl` (Windows) it only warns; `test_a_second_apply_is_refused_while_the_first_holds_the_lock`, `test_a_directory_that_cannot_be_used_is_a_refusal_not_a_traceback` |
| A malformed op late in a plan was found only when reached, after the earlier writes had landed, and an unsupported schema loaded without complaint | `validate(plan)` runs first in `apply_plan` (a dry run too), `check` and `apply`, and `show` prints it: schema, ids, quality 1–6, dates, trip headers, and duplicate keys, adds and `visit_id`s; a file that cannot load raises `PlanInvalid` and exits 1, as an invalid plan does; `test_a_plan_file_that_cannot_load_exits_one`, `test_plan_validation_rejects`, `test_an_invalid_late_op_sends_nothing`, `test_dry_run_apply_reports_invalid_plans` |
| A trip's key covered only each region's id and quality, so a trip with a region's dates or `hidden` corrected was skipped as already done, and two such trips in one plan were refused as one write | `Op.key` covers every field a trip region may carry, and `validate` refuses any other; a trip a journal has done only under the older `Op.legacy_key` is refused by `apply` and listed by `check`, neither sent nor skipped; `test_trip_keys_differ_when_only_a_regions_dates_differ`, `test_a_trip_region_field_outside_the_key_is_refused`, `test_a_trip_done_under_the_old_key_is_refused_not_resent` |
| A reply without its list read as an empty profile; planning and applying both saw that, so drift passed and everything went out again | `snapshot` reads every list strictly: one that is missing, is not JSON or holds an id that is not a number or a visit with a field missing raises `VerificationFailed` before anything is sent, and `check` lists it; `test_snapshot_refuses_a_reply_without_its_list`, `test_a_strict_read_answered_with_html_is_a_wanderfill_error`, `test_a_read_answered_with_html_is_a_wanderfill_error` |
| `export` read the lists of what is marked leniently, so a reply without its `ids` was saved as a profile with nothing marked: the file a profile is compared with later | `export` reads the visited regions and the DARE areas strictly, as `snapshot` does: no list, or an id that is not a number, ends it with an error and writes no file |
| A series tick is a toggle, and sending one that is already there may undo it | `ticked_before` reads every list the plan ticks before the first write; an item in its list is not sent or journalled and is printed as `skip` and named in `ApplyReport.already`; the lists go into the snapshot file; `test_apply_skips_an_item_that_is_already_ticked`, `test_a_tick_list_that_cannot_be_read_sends_nothing` |
| A series can lose an item after the plan was made, and the toggle is sent by id alone | The same read holds the series' items to the plan's: `apply` refuses before the first write, and `check` lists, every id that is not there. A rename is not detected; `test_a_tick_whose_item_is_not_in_the_series_now_sends_nothing`, `test_a_missing_item_of_a_later_series_prevents_every_write` |
| A plan rebuilt after its trip landed has the trip in its own basis and a new journal, so nothing stopped a second copy | `doubles` compares the region and full dates of every visit added, or moved by an `update_visit`, with the snapshot's visits, trip-owned or not, and with the plan's other ops; `apply` refuses and `check` lists each one. Undated and year-only visits are not compared; `test_a_rebuilt_plan_does_not_send_a_trip_that_is_already_there`, `test_two_ops_for_one_region_and_dates_are_refused`, `test_an_update_that_moves_a_visit_onto_another_is_refused` |
| `{"id": 101}` read as an undated quality-3 visit, so a row with a field missing could be written back as one | Strict reads, and the one `update_visit` is checked against, need every field of a visit row to be there and readable; the reports' reader still fills them in. A year of 0 with no month or day is a real row, and no date; a zero beside a real part is refused; `test_a_zero_beside_a_real_part_is_still_unreadable`, `test_a_year_of_zero_is_a_visit_with_no_date`, `test_updating_a_year_zero_visit_posts_no_zero_and_invents_no_date`, `test_a_visit_row_with_a_field_missing_is_not_an_undated_good_visit` |
| A trip deleted after it landed left its plan as it was, profile and all, so applying it again skipped the trip as done and "finished" without it | `gone` compares every op the plan's journal has done with the profile: a tick not in its list, or an added visit with full dates not in its region, is refused before any write and listed by `check`; `test_a_trip_deleted_after_it_landed_is_not_skipped_as_done`, `test_a_tick_taken_back_after_it_landed_is_not_skipped_as_done`, `test_a_half_applied_tick_plan_can_still_be_finished` |
| `check` on a finished plan said "9 already applied", then "9 would execute"; a paragraph came with every trip under an old key | `check` prints what is left to send, net of done and ticked, or "at most" where a list or journal cannot be read, and says what to do about blockers once; `test_check_counts_only_what_would_be_sent`, `test_the_old_key_guidance_is_said_once` |
| `OK` is not evidence that the profile changed as intended | `apply` re-reads every visit, every trip region, the header of every trip it created and every list it ticked, prints mismatches and anything it could not prove, writes a `verify-*.json`, and exits 1 on either |
| An error at op N skipped the read-back of the N-1 writes before it; one bad reply threw away the whole report, a list that was missing read as "did not stick", and "could not be proven" exited 0 | Whatever ends the run, what landed is read back, each list, region and trip once, and the original error is raised with the report as `exc.report`, also when Ctrl-C cuts the read-back short; a read that fails, or was not made, is `unproven` for the ops that need it. `verify-*.json` has `partial`, and under `uncertain` what the server shows for the op still open, which closes nothing; `test_a_failure_at_op_three_still_verifies_the_first_two`, `test_verifying_an_uncertain_op_does_not_close_it`, `test_one_unreadable_region_does_not_discard_the_report`, `test_an_interrupt_in_the_read_back_does_not_hide_the_error_it_followed`, `test_unproven_exits_one` |
| A trip's region sent without dates, or with one end only, was found by the trip's id and verified clean whatever the server had stored | `verify` holds each end that is not given to the trip's: another full date is a mismatch, an absent or year-only one `unproven`; `validate` refuses a region with one end, or a day at one and a year at the other; `test_a_trip_region_without_dates_is_held_to_the_trips`, `test_a_half_dated_trip_region_is_compared_end_by_end` |
| A transit-quality visit is stored but does **not** mark the region, so "two regions added" moves the count by one | `MARKS_REGION_FROM`; `verify` reports the visit as `not_counted` |
| `get-regions-mqp` returns `visited` as an id string, not a boolean | Not used; `visited_dare_ids` is the source of truth |
| `location/get-region` runs on stale polygons — ~14% of ids are dead | `RegionResolver` validates every id and repairs failures against live tiles |
| Vector tiles are gzipped with no usable `Content-Encoding` | `TileReader` sniffs the magic bytes |
| A tile that timed out read as an empty tile, so a point in it was given to a polygon in the next tile over, and that answer was cached for good | `TileReader.failed` holds every tile that did not arrive, and a point with one in its neighbourhood and no polygon around it is `tile_error`: no region, never cached, counted by `history` and `evidence` in the terminal and in their files, and asked again by the next run. A body that does not decode is not kept, and one already on disk is fetched again. Wrong `tile_nearest` answers cached by earlier versions cannot be told from right ones: `--refresh` asks again only about points with **no** region, so delete the coordinate cache (`~/.local/share/wanderfill/coords.json` by default) to re-ask them all; `test_a_failed_home_tile_is_not_answered_by_its_neighbour`, `test_tile_errors_are_not_saved_to_the_coordinate_cache`, `test_history_and_evidence_say_how_many_points_could_not_be_read` |
| A day that could not be read counted as a day with no data, so `days` printed "under 183 even if every day with no data was here" and `absences` closed a run across it | `history` keeps "not read" apart from "no data", also on a day that has a placed point: it widens the `days` ceiling and removes the verdict, leaves an absence and the 365-day maximum "not settled", reopens an exact trip edge, and is listed in every rendering; `test_days_never_reassures_while_a_day_is_unread`, `test_an_unread_day_inside_an_absence_leaves_it_unsettled`, `test_a_trip_edge_beside_an_unread_day_is_not_exact`, `test_a_fully_read_run_prints_what_it_always_printed` |
| `location/get-region` doubles as a live-location beacon | `share=0` is hardcoded, not a parameter |
| UN+ is **not** a count over the 196-row `slow/get-slow-app` list | `share` quotes the profile's own score from `profile/get-profile-data`; `test_un_plus_is_the_profiles_number_not_a_count_of_the_196` |
| UN+ left the site for ATLAS (137) on 2026-11-11, and the API still answers `score_unp`, so a card drew a list nobody is shown, out of a remembered 265 | `share` draws `score_atlas` out of the profile's `atlas_count` and refuses a profile without either; `test_atlas_replaced_un_plus_and_the_old_field_is_not_quoted` |
| A quality-1 transit is stored but absent from the visited list, so reading visits only for visited regions drops transits from a visa answer | `history` reads every region with `no_of_visits`, not only the visited list |
| urllib asks for no compression, and the catalogue is 173 KB plain | Every request sends `Accept-Encoding: gzip`; `_inflate` also sniffs the magic bytes |
| A phone can stamp one stale coordinate on every photo for hours in flight: 12 of them graded `ok` as ground speed, and two on two dates as two distinct days | `grade` counts consecutive photos with exactly one unrounded coordinate once and reports `Verdict.repeated`; held, not rejected, because a phone lying still looks the same; `test_grade_holds_a_frozen_fix` |
| Photos taken standing still are legs of 0 km/h, and eleven of them outvoted the 6,600 km in the next twenty minutes | `looks_airborne` takes a leg only where the coordinate changes, rounded or not, timed from the last photo in one place; `test_standing_still_at_a_rounded_coordinate_does_not_outvote_a_flight` |
| An AirDropped photo or a glasses import carries somebody else's coordinate or a stale one, and read like the owner's camera | `PhotoAsset.origin` from the importer Photos recorded, and `PhotosAppSource(origins=…)` for both readings; no importer and no camera capture source is `unknown`, never `own-camera`, and `records_origin` says when a library has neither; `test_unknown_is_never_own_camera` |
| Meta glasses have no GPS: the Meta AI app stamps each photo and video with the phone's fix, and about 3% of those with a phone photo within the hour were 10 km or more from it, some by hundreds | an origin of their own, `glasses` (bundle id `com.facebook.stella…`), read by the reviews only with `--origin glasses`; each one 10 km or more from the photo of your own camera nearest in time within the hour, faster than `--fast-kmh` between them, or in another region at that speed by the map, is `against_camera` and proves nothing, and so is every shot of the same frozen fix; `test_glasses_far_from_the_camera_within_the_hour_are_against_it`, `test_a_frozen_fix_is_rejected_past_the_hour`, `test_a_glasses_shot_in_another_region_beside_the_camera_is_against_it`, `test_glasses_are_judged_by_the_camera_photo_nearest_in_time` |
| Photos recorded no bundle id for years, so `trips review` (own camera only) saw nothing of 2019–2024: 43,774 of the owner's own iPhone photos read as `unknown` | with no bundle id, a capture source `ZIMPORTEDBY` of 1 or 2 (this library's back or front camera) and no mark of sharing is `own-camera`; AirDrop, apps, shared photos and a missing value stay `unknown`; the reviews print the camera models taken this way, year by year, because another person's device on the same iCloud account reads the same, and `--no-capture-source` turns it off; `test_no_bundle_id_but_this_librarys_camera_is_own_camera`, `test_the_reviews_name_the_models_they_take_by_capture_source` |
| A guide's photo AirDropped as it was taken proves the owner was there, yet every AirDrop read as `airdrop` and the reviews dropped it, while the iPhone app counts it | an AirDrop added to the library within `FRESH_SECONDS` (60) of its creation date (`ZADDEDDATE`) is `own-camera`, the owner's rule of 2026-12-08: AirDrop starts only within a few metres. Later, or with no `ZADDEDDATE`, it stays `airdrop`; the reviews print the senders' models, and `--no-fresh-airdrop` turns it off; `test_an_airdrop_added_within_a_minute_is_own_camera` |
| A second phone signed in to the same Apple ID imports through `com.apple.camera`, so its photos are `own-camera` with no mark that tells them from the owner's | warn only, by the owner's decision of 2026-12-22: `camera_devices` counts the `own-camera` photos of the chosen dates by camera model, and `trips review`, `series review` and `evidence` print the models when there are two or more, with no word on whose each is; nothing stops counting, and one model (or none recorded) prints nothing; `test_the_review_says_when_the_camera_is_more_than_one_model`, `test_the_series_review_says_when_the_camera_is_more_than_one_model`, `test_camera_models_are_said_only_when_there_are_two_or_more` |
| A photo's local clock runs backwards across the date line, so sorting by it puts the arrival before the departure | `PhotoAsset.taken_utc` is the absolute time; `taken` still dates the photo; `test_taken_utc_orders_photos_across_a_date_line_flight` |
| Photos stores absolute time and the offset apart, so a date window cut at the Mac's midnight trims or pads the edge days when the Mac and the camera are in different zones | `WINDOW` cuts on the photo's own wall clock; `test_since_is_the_photos_date_not_the_macs` |

## KYE: the one list with no judgement call in the geometry

Know Your Earth cuts the globe into 10°×10° boxes — 648, of which 179 are open
ocean and excluded, 469 markable, and 434 the scoring maximum once the deep-south
boxes collapse into one tick. Membership is arithmetic on a coordinate, so unlike
regions there are no stale ids and unlike series there is no radius to choose.

The judgement moves entirely to *whether a coordinate is a visit*. Every cell a
coordinate falls inside is graded:

| test | result |
|---:|---|
| ≥2 distinct days, or one day with 10+ points over 2+ hours | **marked** |
| most consecutive legs above 200 km/h, or a lone point | **held** |

What it holds includes boxes in mid-ocean too far apart for the hours between them,
a country flown over at aircraft speed, and airport layovers — every one of which a
point-count test marks and a speed test refuses. Held is not rejected: the user
decides, which is the same rule the series thresholds follow. Photos in a row with
exactly one coordinate have since been counted once, because a phone in flight can
repeat a stale fix for hours; a phone lying still does too, so that is also a hold.

## Series: what the measurements actually showed

Ticking every series object within a few kilometres looks obvious and is wrong.
Scored against 392 objects a real user had already ticked by hand:

| radius | candidates offered | of the already-ticked, found |
|---:|---:|---:|
| 1 km | 2,770 | 33% |
| 3 km | 5,738 | 57% |
| 10 km | 9,839 | 84% |

No threshold is both honest and useful — series like *Art Museums* and *Markets*
pack hundreds of objects into one city centre, and a day-level track has one
point per city. So `wanderfill` treats series as a **shortlist generator** and
prints that recall curve every time.

The exceptions are series where being somewhere *is* the visit — World Capitals,
European Cities, Cities of the Americas, African Cities, Cities of Asia and
Oceania. Those match on **place name**, not distance. Airports get the opposite
rule, matching on distance only, because their objects are named after their
cities. Every rule is scored against what is already ticked before it may add
anything; on the original run, that gate stopped the Airports rule at 25% recall
on its own. That 25% was measured with one point per city per day; distance from each
photo, below, can do better. Both are recall, not precision.

### Answering, on a page or in a conversation

`wanderfill series` turns photos into questions, and your answers into plans. It
sends nothing to the profile.

```bash
wanderfill series review --since 2024-01-01            # writes the list, and a page
wanderfill series ask review/review-<hash>.json [--series 22]
wanderfill series answer review/review-<hash>.json series-answers.json \
    --said "your reply, word for word" --item 22:101=y
wanderfill series plan review/review-<hash>.json series-answers.json --series 22
wanderfill series named --series 22 --name "Exact Catalogue Name" \
    --said "your own words"
```

**`review`** reads your Photos library, the map tiles and the live series, and
writes two files into `review/`: a page to open in a browser, and the list it was
made from. An item is on it only if it is not ticked and a photo taken **on the
ground** is within 2 km. A photo does not count if the speed around it says it was
taken on the way, if it is beside a jump no aircraft makes, or if it has no absolute
time. Only photos from your own camera count, unless `--origin` names others, and
each origin is graded on its own. A library that does not record where its photos
came from is refused.

| flag | what it does |
|---|---|
| `--since`, `--until` | the first and the last day, by the photo's own clock. `--until` is for a stay that is not over |
| `--radius KM` | how near a photo has to be; 2 unless you say, 20 at most |
| `--origin NAME` | `own-camera`, `glasses`, `airdrop`, `other` or `unknown`, and again for another. The last three may be somebody else's photos |
| `--spans FILE` | stretches of photos that prove nothing, or only an airport |
| `--series ID` | only this series, and again for another |
| `--library`, `--out` | another Photos library, another directory |

A spans file is a JSON list. `use` is `"none"` for a false position or a photo that
is not yours, and `"airports"` for a layover. `bbox` is west, south, east, north:

```json
[{"from": "2024-02-01", "to": "2024-02-02", "bbox": [10.0, 20.0, 11.0, 21.0],
  "why": "the receiver was wrong", "use": "none"}]
```

A time "by the photo's own clock" is UTC for a photo with no recorded zone.

It prints how much of what you have ticked already the same photos find. That says
what the list will miss, and not how often it is right. Things that no photo is near
are not in this list or on its page, except the ticked airports of the next paragraph.

Airports come first in that table. The ticked ones with no photo near are counted there
and named on the page only, because they are ticked: few people photograph every
airport, and the list is not all of them. A layover span counts for airports and for
nothing else. A photo from the air offers no airport, and no nearest one is guessed. The
airports with one photo, or none within a kilometre, are under their own heading after
the other items. After those are the ones with a conflict or one spot, and last the ones
that are both.

You answer "I was there" (`y`), "I was not there" (`n`) or "I don't remember" (`q`), or
nothing: in a conversation through `ask` and `answer`, as for trips, with your reply kept
word for word beside each answer, or on the page. The page loads nothing and sends
nothing. Both write one file of answers, which fits that list and no other.

**`plan`** takes the list, the answers and one series. Only "I was there" becomes a
tick. It reads the account and the series again. An item that is gone from the series
refuses the whole plan, ticked or not, and so does one that is not ticked and has
another name now. What is ticked by now is left out and named, also if its name has
changed, for nothing would be sent for it.
**`named`** is for one place you remember yourself. The name has to be the
catalogue's, letter for letter, and your words go into the plan as the evidence. If
it does not match, nothing is suggested. Both write `plan-series-<ID>.json`, or
`--plan FILE`, and never replace a file. Then `show -v`, `check` and `apply`, as for
any plan.

| exit | `series review` | `series plan`, `series named` |
|---:|---|---|
| 0 | both files written, also when the list is empty | the plan is written, or nothing is left to tick and none is |
| 1 | no token | no token; a list or answers that cannot be used, a series that is not on the list, a name that does not match, nothing said |
| 2 | an error, and no file | an error, another account, an item that is gone, a plan file that exists |
| 3 | both files written, and a map tile could not be read, so the list is incomplete: run it again; `series plan` refuses it unless the owner chose `--incomplete-ok` | |

With exit 2 a run leaves no file of its own; a list that was there before stays.

The files in `review/` hold coordinates and dates. They are readable by you alone and
ignored by git.

---

## Sources

| Source | Status |
|---|---|
| **macOS Photos.app** | **the main source**: `trips review`, `series review`, `evidence`, and `history` by default. It reads the library on this Mac, which has your phone's photos once iCloud has synced them, often well before a server-side copy such as Immich does |
| CSV (date, lat, lon, optional place) | a track: `history --track`, `trips review --track` beside the photos, `sweep`. Also the way in for anything else |
| GPX / XML | a track, as CSV. Covers Garmin, OsmAnd, Komoot, Gaia, and Strava *exports* |
| GeoJSON | a track, as CSV |
| EXIF photo folders | planned |
| Immich API | planned |
| Google Timeline | planned, isolated, expect yearly breakage |
| Strava API | **won't**. Restrictive terms, wrong data shape. Export GPX and give it as a track. |
| Polarsteps API | **won't**. That means reverse-engineering a second private API. |

A track alone does not make a plan yet: every command that writes starts from
the photos.

**Rule for contributors:** a new source is a parser that emits `DayPoint`. It
must not add an HTTP client for a third party's private API.

---

## For NomadMania

If you would like this changed or taken down, open an issue or email the
maintainer and it will happen.

Two things this project commits to: it ships **none** of your data — no
catalogue, no polygons, no tiles in the repository, all fetched at runtime — and
it documents only what an account holder needs for their own data. Anything that
looks like a missing authorisation check gets reported privately and stays out of
the repo.

One free bug report, offered in good faith: **`location/get-region` is running on
a stale polygon set.** Roughly 14% of the region ids it returns no longer exist
in `regions/get-regions-list-2`. Observed cases include region 463 (Cyprus, now
1592/1593), 49 (Portugal → 1312), 208 (Hungary → 1376), 87 (Austria → 1378) and
12 (Greece → 1594).

## License

Apache-2.0. See [LICENSE](LICENSE) and [NOTICE](NOTICE).

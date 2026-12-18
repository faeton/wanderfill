// Written by Tools/embed-pages.py from src/wanderfill/plan/*_page.html. Do not edit:
// change the page there and run the script again.

/// The pages a list is shown on, as `manifest.fill_page` reads them.
public enum PageTemplate {
    /// `review_page.html`
    public static let review = #"""
<!doctype html>
<html lang="en" translate="no">
<head>
<meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
<meta name="referrer" content="no-referrer">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Series review</title>
<style>
:root {
  color-scheme: light dark;
  --back: #fafaf8; --card: #ffffff; --ink: #1c1c1a; --soft: #5b5b55; --line: #d5d5ce;
  --accent: #0b5c8a; --on-accent: #ffffff;
  --warn-back: #fff1d6; --warn-ink: #6b3d00; --stop-back: #a3180f; --stop-ink: #ffffff;
}
@media (prefers-color-scheme: dark) {
  :root {
    --back: #161614; --card: #21211e; --ink: #ecece6; --soft: #a8a89f; --line: #41413b;
    --accent: #7cc3ee; --on-accent: #08222f;
    --warn-back: #3b2c0c; --warn-ink: #ffd890; --stop-back: #ffb4ab; --stop-ink: #45070a;
  }
}
* { box-sizing: border-box; }
html { scroll-padding-bottom: 11rem; }
body {
  margin: 0; padding: 0 1rem; background: var(--back); color: var(--ink);
  font: 16px/1.5 system-ui, sans-serif; overflow-wrap: anywhere;
}
main { max-width: 46rem; margin: 0 auto; }
h1 { font-size: 1.5rem; margin: 1.25rem 0 0.5rem; }
h2 { font-size: 1.15rem; margin: 1.75rem 0 0.5rem; }
h3 { font-size: 1rem; margin: 1rem 0 0.5rem; unicode-bidi: isolate; }
p, ul, dl { margin: 0.5rem 0; }
ul { padding-left: 1.25rem; }
.stop {
  margin: 0 -1rem; padding: 0.9rem 1rem; background: var(--stop-back); color: var(--stop-ink);
  font-weight: 600;
}
.note { border-left: 4px solid var(--accent); padding: 0.25rem 0 0.25rem 0.9rem; }
.soft { color: var(--soft); }
.wide { overflow-x: auto; }
table { border-collapse: collapse; font-variant-numeric: tabular-nums; }
th, td {
  text-align: left; padding: 0.25rem 0.75rem 0.25rem 0; border-bottom: 1px solid var(--line);
  unicode-bidi: isolate;
}
.filters { display: flex; flex-wrap: wrap; gap: 0.75rem; }
.filters label { flex: 1 1 10rem; font-size: 0.9rem; }
select, button, textarea {
  font: inherit; color: inherit; background: var(--card); border: 1px solid var(--line);
  border-radius: 6px; min-height: 2.75rem; padding: 0.4rem 0.75rem;
}
select { width: 100%; display: block; }
button { cursor: pointer; }
button[aria-pressed="true"] {
  background: var(--accent); color: var(--on-accent); border-color: var(--accent);
  text-decoration: underline;
}
button.clear { background: none; border-color: transparent; color: var(--soft); text-decoration: underline; }
:focus-visible { outline: 3px solid var(--accent); outline-offset: 2px; }
details.day { border-top: 1px solid var(--line); padding: 0.25rem 0; }
summary { cursor: pointer; padding: 0.5rem 0; }
.when { font-weight: 600; }
.many { color: var(--soft); margin-left: 0.75rem; }
.item {
  background: var(--card); border: 1px solid var(--line); border-radius: 8px; padding: 0.75rem;
  margin: 0.6rem 0; content-visibility: auto; contain-intrinsic-size: auto 9rem;
}
.name { font-weight: 600; margin: 0; unicode-bidi: isolate; }
.facts { margin: 0.25rem 0; color: var(--soft); font-size: 0.92rem; }
.flags { list-style: none; padding: 0; margin: 0.4rem 0; }
.flags li { margin: 0.25rem 0; font-size: 0.92rem; }
.flags li, .warn {
  background: var(--warn-back); color: var(--warn-ink); border-radius: 4px; padding: 0.2rem 0.5rem;
}
.buttons { display: flex; flex-wrap: wrap; gap: 0.5rem; margin-top: 0.6rem; }
.bar {
  position: sticky; bottom: 0; z-index: 1; max-height: 50vh; overflow-y: auto;
  margin: 1.5rem -1rem 0; padding: 0.6rem 1rem;
  background: var(--card); border-top: 1px solid var(--line);
}
.bar-in { max-width: 46rem; margin: 0 auto; }
.bar p { margin: 0.25rem 0; font-size: 0.92rem; }
textarea { width: 100%; height: 8rem; font-family: ui-monospace, monospace; font-size: 0.85rem; }
[hidden] { display: none; }
</style>
</head>
<body>
<div id="incomplete" class="stop" role="alert" hidden></div>
<main>
<p id="start">This page has not started, and nothing has been answered. It needs JavaScript, which
runs only inside this file. If it stays like this, the file is damaged: run the command again.</p>
<h1>Were you there?</h1>
<div class="note">
<p>These are things near photos of yours that your profile does not have ticked. Answer from what
you remember yourself.</p>
<ul>
<li>Leaving an item blank is fine and means no answer.</li>
<li>A photo nearby does not prove that you went inside.</li>
<li>Times are by the photo's own clock, and a photo with no recorded time zone shows UTC.</li>
<li>Your answers change nothing by themselves. This page sends nothing anywhere: you save the
answers as a file, and a plan is made from it for you to read first.</li>
</ul>
<p><strong>I was there</strong>: the item goes into that plan, to be ticked.<br>
<strong>I was not there</strong>: the item stays unticked. It never removes anything from your profile.<br>
<strong>I don't remember</strong>: a final answer. The item stays unticked.</p>
</div>

<h2>What was looked at</h2>
<ul id="about"></ul>
<h2>What was left out, and why</h2>
<p class="soft">Photos that did not count, and series that are not offered.</p>
<ul id="left-out"></ul>
<p id="airports-note" hidden></p>
<details>
<summary>How much of what you have ticked these photos find</summary>
<p id="recall-note" class="soft"></p>
<div class="wide" role="region" aria-label="Found, by series and distance" tabindex="0">
<table id="recall"></table>
</div>
<ul id="airports-missed" aria-label="Ticked airports with no photo near"></ul>
</details>

<h2>Your list</h2>
<p id="unused" class="warn" hidden></p>
<div class="filters">
<label>Series <select id="by-series" autocomplete="off"></select></label>
<label>Distance <select id="by-km" autocomplete="off"></select></label>
<label>Answers <select id="by-answer" autocomplete="off">
<option value="">Any</option>
<option value="blank">No answer yet</option>
<option value="answered">Answered</option>
<option value="y">I was there</option>
<option value="n">I was not there</option>
<option value="q">I don't remember</option>
</select></label>
</div>
<p id="shown" class="soft" role="status"></p>
<div id="days"></div>
</main>
<div class="bar" id="bar">
<div class="bar-in">
<div id="news" aria-live="polite" aria-atomic="false">
<p id="counts"></p>
<p id="said"></p>
<p id="kept" class="soft"></p>
</div>
<div class="buttons">
<button type="button" id="download">Download answers</button>
<button type="button" id="copy">Copy answers</button>
<button type="button" id="show">Show the text</button>
</div>
<textarea id="text" readonly spellcheck="false" aria-label="Your answers, as text" hidden></textarea>
</div>
</div>

<script type="application/json" id="data">__DATA__</script>

<script id="logic">
/* What the page decides, with no document in it, so that it can be run without one. */
const Review = (() => {
  "use strict";

  const FILE = "series-answers.json";
  const WORDS = { y: "I was there", n: "I was not there", q: "I don't remember" };
  const VALUES = Object.keys(WORDS);
  const AIRPORTS = 5;
  const ORIGINS = {
    "own-camera": "your own camera",
    glasses: "your glasses, with the phone's position",
    airdrop: "AirDrop, which may be somebody else's photo",
    other: "another app, which may be somebody else's photo",
    unknown: "not recorded",
  };
  const WEEKDAYS = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];

  const plural = (n, one, many = one + "s") => n + " " + (n === 1 ? one : many);
  const keyOf = (c) => c.series + ":" + c.item;
  const knownKeys = (data) => new Set(data.candidates.map(keyOf));

  /* What a catalogue string is shown as. Direction marks reorder what is beside them, and in an
     option nothing isolates them: "Series 51" can be made to read "Series 15". The data that is
     hashed and exported keeps them. */
  const CONTROLS = [[0x0, 0x1f], [0x7f, 0x9f], [0x61c, 0x61c], [0x200e, 0x200f],
    [0x202a, 0x202e], [0x2066, 0x2069]];

  function shown(text, fallback = "") {
    const plain = [...text].filter((ch) => {
      const n = ch.codePointAt(0);
      return !CONTROLS.some(([low, high]) => low <= n && n <= high);
    }).join("");
    return plain.trim() ? plain : fallback;
  }

  const itemTitle = (c) => shown(c.name, "(no name in the catalogue)");

  /* With the id, for two series may look alike. */
  function seriesTitle(id, name) {
    const plain = shown(name);
    return plain ? plain + " (" + id + ")" : "Series " + id;
  }

  /* The answers, each kept under a name of its own, so that a press in one tab never writes what
     another tab has changed. `where` gives the browser's storage, and it and every use of it may
     throw. A press that could not be stored is held here: it wins over storage in this tab, as an
     answer and as a clear, until a press on the same item is stored. */
  function openStore(where, data) {
    const known = knownKeys(data);
    const nameOf = (key) => "wanderfill-series-review:" + data.sha256 + ":" + key;
    const answers = new Map();
    const held = new Set(); /* pressed here and not stored */
    const unused = new Set(); /* stored, and no answer */
    let readable = true;

    /* Text or null. Anything else is a storage that is not there, and as "nothing stored" it
       would let go of a clear that was never made. */
    function read(key) {
      const text = where().getItem(nameOf(key));
      if (text !== null && typeof text !== "string") throw new Error("not a stored value");
      return text;
    }

    function take(key, text) {
      const good = VALUES.includes(text);
      if (good) answers.set(key, text);
      else answers.delete(key);
      if (good || text === null) unused.delete(key);
      else unused.add(key);
    }

    function hold(key, value) {
      take(key, value === "" ? null : value);
      held.add(key);
    }

    function pull() {
      readable = true;
      for (const key of known) {
        if (held.has(key)) continue;
        try {
          take(key, read(key));
        } catch {
          readable = false; /* what was read before stays */
        }
      }
    }

    /* Whether the storage keeps what it is given and lets go of it. Where the old value is read
       back after a write that did not throw, this tells another tab's answer, which is the later
       one, from a write that was lost. It looks under a name that no answer and no tab has. */
    function keeps() {
      const name = nameOf("probe:" + Math.random());
      where().setItem(name, "1");
      const kept = where().getItem(name) === "1";
      where().removeItem(name);
      return kept && where().getItem(name) === null;
    }

    function set(key, value) {
      if (!known.has(key) || !(value === "" || VALUES.includes(value))) return;
      const wanted = value === "" ? null : value;
      try {
        const was = read(key);
        if (wanted === null) where().removeItem(nameOf(key));
        else where().setItem(nameOf(key), wanted);
        const now = read(key);
        if (now !== wanted && now === was && !keeps()) {
          hold(key, value);
        } else {
          held.delete(key);
          take(key, now === wanted ? now : read(key)); /* which another tab has just written */
        }
      } catch {
        hold(key, value);
      }
    }

    pull();
    return {
      answers: () => answers,
      kept: () => readable && !held.size,
      unused: () => unused.size,
      pull,
      set,
    };
  }

  function counts(data, answers) {
    const out = { y: 0, n: 0, q: 0, blank: 0 };
    for (const c of data.candidates) out[answers.get(keyOf(c)) || "blank"] += 1;
    return out;
  }

  /* Only what was answered, in the order of the list. */
  function exportAnswers(data, answers) {
    const out = {};
    for (const c of data.candidates) {
      if (answers.has(keyOf(c))) out[keyOf(c)] = answers.get(keyOf(c));
    }
    return { format: 1, account: data.account, manifest: data.sha256, answers: out };
  }

  const exportText = (data, answers) =>
    JSON.stringify(exportAnswers(data, answers), null, 1) + "\n";

  /* `filter` has series, km and answer, each "" for any. */
  function matches(c, answer, filter) {
    if (filter.series !== "" && String(c.series) !== filter.series) return false;
    if (filter.km !== "" && c.km > Number(filter.km)) return false;
    if (filter.answer === "") return true;
    if (filter.answer === "blank") return !answer;
    if (filter.answer === "answered") return Boolean(answer);
    return answer === filter.answer;
  }

  const dayOf = (c) => c.at.slice(0, 10);

  function dayTitle(day) {
    const [y, m, d] = day.split("-").map(Number);
    const date = new Date(0);
    date.setUTCFullYear(y, m - 1, d);
    return day + ", " + WEEKDAYS[date.getUTCDay()];
  }

  const flagged = (c) => c.conflict || c.one_spot;
  const thinAirport = (c) => c.series === AIRPORTS && c.thin;

  function inOrder(a, b) {
    return (
      (dayOf(a) < dayOf(b) ? -1 : Number(dayOf(a) > dayOf(b))) ||
      a.series - b.series ||
      flagged(a) - flagged(b) ||
      thinAirport(a) - thinAirport(b) ||
      a.km - b.km ||
      a.item - b.item
    );
  }

  function byDay(list) {
    const days = new Map();
    for (const c of [...list].sort(inOrder)) {
      if (!days.has(dayOf(c))) days.set(dayOf(c), []);
      days.get(dayOf(c)).push(c);
    }
    return [...days].map(([day, items]) => ({ day, items }));
  }

  /* The list in the parts it is shown in, each with a heading or "". The thin airports are on
     their own, and the flagged ones after them, for no flagged item of a series is put before
     one that has no flag; and of those the thin ones under a heading of their own too, for under
     one heading the days come first, and a thin one of an earlier day with them. */
  function sections(list) {
    const flaggedAirport = (c) => c.series === AIRPORTS && flagged(c);
    const parts = [
      ["", (c) => !thinAirport(c) && !flaggedAirport(c)],
      ["Airports: one photo, or over 1 km away", (c) => thinAirport(c) && !flagged(c)],
      ["Airports: with a conflict or one spot", (c) => flaggedAirport(c) && !c.thin],
      ["Airports: with a conflict or one spot, and one photo or over 1 km away",
        (c) => flaggedAirport(c) && c.thin],
    ];
    return parts.map(([title, has]) => ({ title, days: byDay(list.filter(has)) }))
      .filter((s) => s.days.length);
  }

  const kmText = (km) =>
    km < 1 ? Math.round(km * 1000) + " m" : Number(km.toFixed(2)) + " km";

  const originText = (origins) => origins.map((o) => ORIGINS[o] || o).join("; ");

  function facts(c) {
    return [
      "Nearest ground photo: " + kmText(c.km) + " away, " + dayOf(c) + " " + c.at.slice(11, 16) +
        " by the photo's own clock",
      plural(c.photos, "photo") + " on " + plural(c.days, "day") + ", from " +
        originText(c.origins),
      "The item is at " + c.lat.toFixed(5) + ", " + c.lon.toFixed(5),
    ];
  }

  function flags(c) {
    const out = [];
    if (c.conflict) out.push("Conflict: a photo that day has an impossible jump");
    if (c.one_spot) {
      out.push("One spot: every photo on several days has exactly the same coordinate: check it is not a frozen or false position");
    }
    if (c.thin) out.push("Thin: one photo, or over 1 km away");
    if (c.fast_near) {
      out.push("Fast: " + plural(c.fast_near, "photo") + " nearby " + (c.fast_near === 1
        ? "was taken at travel speed and does not count"
        : "were taken at travel speed and do not count"));
    }
    return out;
  }

  function incomplete(data) {
    const { tiles_read: read, tiles_unread: unread } = data.coverage;
    if (!unread) return "";
    return "This list is incomplete. " + unread + " of " + (read + unread) + " map tiles could " +
      "not be read, and things near your photos there may be missing from it. Run the command " +
      "again; the answers you give here are for this list only.";
  }

  function about(data) {
    const p = data.params;
    return [
      "Account " + data.account,
      "Photos from " + p.since + " to " + (p.until || "the newest one"),
      "Things within " + kmText(p.radius_km) + " of a photo taken on the ground",
      "Photos from: " + originText(p.origins),
      plural(data.candidates.length, "item") + " on this list",
      plural(data.coverage.tiles_read, "map tile") + " read, " + data.coverage.tiles_unread +
        " not read",
      "Made " + shown(data.created) + ". List " + data.sha256.slice(0, 12),
    ];
  }

  function leftOut(data) {
    const { speeds, until, skip } = data.params;
    const why = {
      fast: "taken at travel speed, over " + speeds.fast_kmh + " km/h",
      conflict: "beside an impossible jump, over " + speeds.impossible_kmh + " km/h",
      no_utc: "with no absolute time, which cannot be shown to be on the ground",
      after_until: "taken after " + (until || "the last day"),
      span_none: "in a stretch you said not to use",
      span_airports: "in a layover, used for airports only",
      other_origin: "from another origin, which were not used",
      against_camera: "of your glasses, where your phone's camera was not at the time",
    };
    const out = Object.keys(why).filter((k) => k in data.left_out)
      .map((k) => plural(data.left_out[k], "photo") + " " + why[k]);
    const skipped = data.coverage.skipped || {};
    for (const id of Object.keys(skipped).map(Number).sort((a, b) => a - b)) {
      out.push(plural(skipped[id], "thing") + " of series " + id + " near your photos, not offered");
    }
    if (skip.length) out.push("Series that are never offered: " + skip.join(", "));
    return out;
  }

  const byNumber = (a, b) => Number(a) - Number(b);

  /* The first row is the headings. */
  function recallRows(data) {
    const rows = data.coverage.recall;
    const names = new Map(data.candidates.map((c) => [String(c.series), c.series_name]));
    const last = (id) => Number(Number(id) !== AIRPORTS);
    const ids = Object.keys(rows).sort((a, b) => last(a) - last(b) || byNumber(a, b));
    if (!ids.length) return [];
    const radii = [...new Set(ids.flatMap((id) => Object.keys(rows[id].found)))].sort(byNumber);
    return [
      ["Series", "Ticked", "On the map read", ...radii.map((r) => "Within " + Number(r) + " km"),
        "No photo near"],
      ...ids.map((id) => [
        seriesTitle(id, rows[id].name || names.get(id) || ""),
        rows[id].ticked,
        rows[id].located,
        ...radii.map((r) => (r in rows[id].found ? rows[id].found[r] : "")),
        rows[id].no_photo.length,
      ]),
    ];
  }

  /* By name, because they are ticked. Nothing else without a photo is named anywhere. */
  function airportsMissed(data) {
    const row = data.coverage.recall[AIRPORTS];
    if (!row) return [];
    return row.no_photo.map((id) => shown((row.no_photo_names || {})[id] || "",
      "Airport " + id + ", with no name in the catalogue"));
  }

  function airportsNote(data) {
    const n = airportsMissed(data).length;
    return n ? plural(n, "airport") + " you have ticked " + (n === 1 ? "has" : "have") +
      " no photo near, so the airports on this list are not complete. They are named under " +
      "\"How much of what you have ticked\", below." : "";
  }

  const recallNote = (data) =>
    Object.keys(data.coverage.recall).length
      ? "Of the things already ticked on your profile, how many the same photos find. Where few " +
        "are found, this list will miss things too. It does not say how often the list is right."
      : "Nothing is ticked yet in these series, so there is nothing to compare with, and no " +
        "telling what this list will miss.";

  function countsText(data, answers) {
    const n = counts(data, answers);
    return n.y + " there, " + n.n + " not there, " + n.q + " don't remember, " + n.blank +
      " with no answer";
  }

  function exportNote(data, answers) {
    const n = counts(data, answers);
    return plural(answers.size, "answer") + " in it. " + plural(n.blank, "item") +
      (n.blank === 1 ? " has" : " have") + " no answer and " +
      (n.blank === 1 ? "is" : "are") + " not in it.";
  }

  function keptNote(store, before) {
    if (!store.kept()) {
      return "Your answers are not being kept by this browser. Download or copy them before you " +
        "close or reload this page.";
    }
    return (before ? plural(before, "answer") + " you gave on this list before " +
      (before === 1 ? "is" : "are") + " back. " : "") +
      "Answers are kept by this browser, for this list only.";
  }

  const unusedNote = (n) => n
    ? "What this browser had stored for " + plural(n, "item") + " of this list could not be read " +
      "and was not used. Such an item has no answer until you give it one."
    : "";

  return {
    FILE, WORDS, VALUES, about, airportsMissed, airportsNote, counts, countsText, dayTitle, exportAnswers, exportNote,
    exportText, facts, flags, incomplete, itemTitle, keptNote, keyOf, leftOut, matches,
    openStore, plural, recallNote, recallRows, sections, seriesTitle, unusedNote,
  };
})();
</script>

<script id="page">
/* What the page draws. Every text of the data goes in through textContent. */
(() => {
  "use strict";

  const $ = (id) => document.getElementById(id);
  const data = JSON.parse($("data").textContent);
  const store = Review.openStore(() => window.localStorage, data);
  const before = store.answers().size;
  const openDays = new Set();
  const OPEN_UP_TO = 40; /* so few are drawn at once; more wait for their day to be opened */
  let drawn = ""; /* the filters the list was drawn with */
  let redraw = new Map(); /* key to function, of the items and the days that are drawn */

  function el(tag, cls, text) {
    const e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text !== undefined) e.textContent = text;
    return e;
  }

  /* Writing a text again is news to a live region, though nothing in it changed. */
  function put(id, text) {
    if ($(id).textContent !== text) $(id).textContent = text;
  }

  function button(cls, text, act) {
    const b = el("button", cls, text);
    b.setAttribute("type", "button");
    b.addEventListener("click", act);
    return b;
  }

  const option = (value, text) => {
    const o = el("option", "", text);
    o.value = value;
    return o;
  };

  const lines = (texts) => texts.map((t) => el("li", "", t));

  function drawItem(c, dayChanged) {
    const key = Review.keyOf(c);
    const box = el("div", "item");
    const id = "name-" + key.replace(":", "-");
    const name = el("p", "name", Review.itemTitle(c));
    name.setAttribute("id", id);
    name.setAttribute("dir", "auto");
    const said = el("div", "facts");
    said.append(...Review.facts(c).map((f) => el("div", "", f)));
    box.append(name, said);
    if (Review.flags(c).length) {
      const flags = el("ul", "flags");
      flags.append(...lines(Review.flags(c)));
      box.append(flags);
    }
    const row = el("div", "buttons");
    row.setAttribute("role", "group");
    row.setAttribute("aria-labelledby", id);
    const answer = (value) => {
      store.set(key, value);
      redrawAll(key);
      dayChanged();
      put("said", ""); /* it was about a file without this answer */
    };
    const buttons = Review.VALUES.map((v) => [v, button("", Review.WORDS[v], () => answer(v))]);
    row.append(...buttons.map(([, b]) => b),
      button("clear", "Clear this answer", () => answer("")));
    const draw = () => {
      for (const [v, b] of buttons) {
        b.setAttribute("aria-pressed", String(store.answers().get(key) === v));
      }
    };
    draw();
    redraw.set(key, draw);
    box.append(row);
    return box;
  }

  function drawDay(where, { day, items }, open) {
    const box = el("details", "day");
    const head = el("summary");
    const many = el("span", "many");
    const body = el("div");
    let filled = false;
    const count = () => {
      const done = items.filter((c) => store.answers().has(Review.keyOf(c))).length;
      many.textContent = Review.plural(items.length, "item") + ", " + done + " answered";
    };
    const fill = () => {
      if (filled) return;
      filled = true;
      let series = null;
      for (const c of items) {
        if (c.series !== series) {
          const title = el("h3", "", Review.seriesTitle(c.series, c.series_name));
          title.setAttribute("dir", "auto");
          body.append(title);
          series = c.series;
        }
        body.append(drawItem(c, count));
      }
    };
    count();
    redraw.set(where, count);
    head.append(el("span", "when", Review.dayTitle(day)), many);
    box.append(head, body);
    box.addEventListener("toggle", () => {
      if (box.open) {
        openDays.add(where);
        fill();
      } else {
        openDays.delete(where);
      }
    });
    if (open || openDays.has(where)) {
      box.open = true;
      fill();
    }
    return box;
  }

  const picked = () => ({
    series: $("by-series").value, km: $("by-km").value, answer: $("by-answer").value,
  });

  function drawList() {
    const filter = picked();
    drawn = JSON.stringify(filter);
    store.pull();
    const list = data.candidates.filter(
      (c) => Review.matches(c, store.answers().get(Review.keyOf(c)), filter));
    const parts = Review.sections(list);
    redraw = new Map();
    const nodes = [];
    parts.forEach((part) => {
      if (part.title) nodes.push(el("h2", "", part.title));
      for (const day of part.days) {
        nodes.push(drawDay(part.title + " " + day.day, day, list.length <= OPEN_UP_TO));
      }
    });
    $("days").replaceChildren(...nodes);
    put("shown", list.length
      ? "Showing " + list.length + " of " + Review.plural(data.candidates.length, "item") +
        ", each under the day of its nearest ground photo. An item you answer stays in view " +
        "until you change a filter."
      : data.candidates.length ? "No items match these filters." : "No items on this list.");
    drawState();
  }

  function drawState() {
    put("counts", Review.countsText(data, store.answers()));
    put("kept", Review.keptNote(store, before));
    $("kept").className = store.kept() ? "soft" : "warn";
    put("unused", Review.unusedNote(store.unused()));
    $("unused").hidden = !store.unused();
    if (!$("text").hidden) $("text").value = Review.exportText(data, store.answers());
  }

  /* One item and the totals, or with no key everything that is drawn. */
  function redrawAll(key) {
    if (key === undefined) redraw.forEach((draw) => draw());
    else redraw.get(key)();
    drawState();
  }

  function refresh() {
    store.pull();
    redrawAll();
  }

  /* What is shown is what is exported: another tab's answers are drawn before they go out. */
  function ready() {
    refresh();
    return exported();
  }

  /* The text, and what is said of that text whatever is answered after it was taken. */
  const exported = () => ({
    text: Review.exportText(data, store.answers()),
    note: Review.exportNote(data, store.answers()),
  });

  const say = (text, note) => put("said", text + " " + note);

  function download() {
    const { text, note } = ready();
    const url = URL.createObjectURL(new Blob([text], { type: "application/json" }));
    const a = el("a");
    a.hidden = true;
    a.setAttribute("href", url);
    a.setAttribute("download", Review.FILE);
    $("bar").append(a);
    a.click();
    a.remove();
    setTimeout(() => URL.revokeObjectURL(url), 10000); /* some browsers read it after the click */
    say("The file is " + Review.FILE + ". If none was saved, copy the answers instead.", note);
  }

  function showText() {
    const { text, note } = ready();
    $("text").hidden = false;
    $("text").value = text;
    $("text").focus();
    $("text").select();
    say("Copy all of the text below into a file named " + Review.FILE + ".", note);
  }

  async function copy() {
    const { text, note } = ready();
    try {
      await navigator.clipboard.writeText(text);
    } catch {
      showText();
      return;
    }
    say("Copied. Paste it into a file named " + Review.FILE + ".", note + (
      exported().text === text ? "" :
        " It is older than this page: the answers have changed, so copy them again."));
  }

  const stop = Review.incomplete(data);
  $("incomplete").textContent = stop;
  $("incomplete").hidden = !stop;
  $("about").replaceChildren(...lines(Review.about(data)));
  $("left-out").replaceChildren(...lines(Review.leftOut(data)));
  $("recall-note").textContent = Review.recallNote(data);
  $("recall").replaceChildren(...Review.recallRows(data).map((cells, n) => {
    const row = el("tr");
    row.append(...cells.map((cell, i) => {
      const e = el(n && i ? "td" : "th", "", String(cell));
      if (!n || !i) e.setAttribute("scope", n ? "row" : "col");
      if (!i) e.setAttribute("dir", "auto");
      return e;
    }));
    return row;
  }));

  $("airports-note").textContent = Review.airportsNote(data);
  $("airports-note").hidden = !Review.airportsNote(data);
  $("airports-missed").replaceChildren(...lines(Review.airportsMissed(data)));

  const series = new Map(data.candidates.map((c) => [c.series, c.series_name]));
  $("by-series").replaceChildren(option("", "All series"), ...[...series]
    .sort((a, b) => a[0] - b[0])
    .map(([id, name]) => option(String(id), Review.seriesTitle(id, name))));
  $("by-km").replaceChildren(option("", "Any"), ...[0.2, 0.5, 1, 2, 5]
    .filter((km) => km < data.params.radius_km)
    .map((km) => option(String(km), "Within " + km + " km")));
  for (const id of ["by-series", "by-km", "by-answer"]) $(id).addEventListener("change", drawList);

  $("download").addEventListener("click", download);
  $("copy").addEventListener("click", copy);
  $("show").addEventListener("click", showText);
  window.addEventListener("storage", refresh);
  /* A page the browser kept, or whose filters it put back, has seen no event. */
  window.addEventListener("pageshow", () => {
    if (JSON.stringify(picked()) === drawn) refresh();
    else drawList();
  });
  /* Focus scrolls clear of the bar, however tall it is now. */
  if (window.ResizeObserver) {
    new window.ResizeObserver(() => {
      document.documentElement.style.scrollPaddingBottom = $("bar").offsetHeight + "px";
    }).observe($("bar"));
  }

  drawList();
  $("start").hidden = true;
})();
</script>
</body>
</html>

"""#

    /// `trips_page.html`
    public static let trips = #"""
<!doctype html>
<html lang="en" translate="no">
<head>
<meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
<meta name="referrer" content="no-referrer">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Trips review</title>
<style>
:root {
  color-scheme: light dark;
  --back: #fafaf8; --card: #ffffff; --ink: #1c1c1a; --soft: #5b5b55; --line: #d5d5ce;
  --accent: #0b5c8a; --on-accent: #ffffff; --tint: #e8f1f7;
  --warn-back: #fff1d6; --warn-ink: #6b3d00; --stop-back: #a3180f; --stop-ink: #ffffff;
}
@media (prefers-color-scheme: dark) {
  :root {
    --back: #161614; --card: #21211e; --ink: #ecece6; --soft: #a8a89f; --line: #41413b;
    --accent: #7cc3ee; --on-accent: #08222f; --tint: #1b2a33;
    --warn-back: #3b2c0c; --warn-ink: #ffd890; --stop-back: #ffb4ab; --stop-ink: #45070a;
  }
}
* { box-sizing: border-box; }
html { scroll-padding-bottom: 11rem; }
body {
  margin: 0; padding: 0 1rem; background: var(--back); color: var(--ink);
  font: 17px/1.5 system-ui, sans-serif; overflow-wrap: anywhere;
}
main { max-width: 46rem; margin: 0 auto; }
h1 { font-size: 1.6rem; margin: 1.25rem 0 0.75rem; }
h2 { font-size: 1.2rem; margin: 1.75rem 0 0.5rem; }
h3 { font-size: 1rem; margin: 1rem 0 0.5rem; unicode-bidi: isolate; }
p, ul, ol, dl { margin: 0.5rem 0; }
ul, ol { padding-left: 1.4rem; }
li { margin: 0.25rem 0; }
.stop {
  margin: 0 -1rem; padding: 0.9rem 1rem; background: var(--stop-back); color: var(--stop-ink);
  font-weight: 600;
}
.todo {
  background: var(--tint); border: 2px solid var(--accent); border-radius: 10px;
  padding: 0.75rem 1rem; margin: 0.75rem 0 1rem;
}
.todo h2 { margin-top: 0.25rem; }
.todo ol { font-size: 1.05rem; }
.safe { font-weight: 600; }
.note { border-left: 4px solid var(--accent); padding: 0.25rem 0 0.25rem 0.9rem; }
.soft { color: var(--soft); }
.wide { overflow-x: auto; }
table { border-collapse: collapse; font-variant-numeric: tabular-nums; }
th, td {
  text-align: left; padding: 0.25rem 0.75rem 0.25rem 0; border-bottom: 1px solid var(--line);
  unicode-bidi: isolate;
}
button, textarea, input {
  font: inherit; color: inherit; background: var(--card); border: 1px solid var(--line);
  border-radius: 6px; min-height: 2.75rem; padding: 0.4rem 0.75rem;
}
button { cursor: pointer; text-align: left; }
button[aria-pressed="true"] {
  background: var(--accent); color: var(--on-accent); border-color: var(--accent);
  font-weight: 600; text-decoration: underline;
}
button.clear { background: none; border-color: transparent; color: var(--soft); text-decoration: underline; }
button.primary {
  background: var(--accent); color: var(--on-accent); border-color: var(--accent);
  font-weight: 700; font-size: 1.1rem; padding: 0.5rem 1.25rem;
}
:focus-visible { outline: 3px solid var(--accent); outline-offset: 2px; }
summary { cursor: pointer; padding: 0.5rem 0; min-height: 2.75rem; }
.find { display: flex; flex-wrap: wrap; gap: 0.5rem; align-items: center; margin: 0.75rem 0; }
.find label { font-weight: 600; }
.find input { flex: 1 1 14rem; }
.run {
  background: var(--card); border: 1px solid var(--line); border-radius: 8px; padding: 0.75rem 1rem;
  margin: 0.75rem 0; content-visibility: auto; contain-intrinsic-size: auto 16rem;
}
.run.held { border-left: 6px solid var(--warn-ink); }
.grey { background: none; border-style: dashed; color: var(--soft); }
.tag {
  display: inline-block; margin: 0 0 0.4rem; padding: 0.1rem 0.6rem; border-radius: 999px;
  background: var(--accent); color: var(--on-accent); font-size: 0.85rem; font-weight: 600;
}
.trip-group { border-left: 4px solid var(--accent); padding-left: 0.75rem; margin: 1.25rem 0; }
.trip-head { font-weight: 700; margin: 0.5rem 0; }
.hidden-runs { text-align: center; font-style: italic; }
.fold { border: 1px dashed var(--line); border-radius: 8px; padding: 0 0.75rem; margin: 0.75rem 0; }
.fold > summary { color: var(--soft); }
.fold-open { margin-left: 0.5rem; }
.between { border-left: 3px solid var(--line); margin: 0.6rem 0 0.6rem 1rem; padding: 0.1rem 0.9rem; }
.between .ask { font-weight: 600; }
.trip, .not-made { border-left: 4px solid var(--accent); padding: 0.1rem 0.9rem; margin: 0.75rem 0; }
.not-made { border-left-color: var(--line); color: var(--soft); }
.name { font-weight: 700; margin: 0; unicode-bidi: isolate; }
.run .name { font-size: 1.3rem; }
.when { margin: 0.1rem 0 0.4rem; font-weight: 500; }
.ask { margin: 0.6rem 0 0.25rem; font-weight: 600; }
.hold { background: var(--warn-back); color: var(--warn-ink); border-radius: 6px; padding: 0.4rem 0.75rem; }
.hold p, .hold ul { margin: 0.25rem 0; }
.facts { margin: 0.25rem 0; color: var(--soft); font-size: 0.92rem; }
.visits, .over { color: var(--soft); font-size: 0.92rem; }
.more { margin-top: 0.5rem; font-size: 0.95rem; }
.flight { margin: 0.4rem 0; font-size: 0.95rem; }
.flight p { margin: 0.25rem 0; }
.facts div, li { unicode-bidi: isolate; }
.flags { list-style: none; padding: 0; margin: 0.4rem 0; }
.flags li { margin: 0.25rem 0; font-size: 0.92rem; }
.flags li, .warn {
  background: var(--warn-back); color: var(--warn-ink); border-radius: 4px; padding: 0.2rem 0.5rem;
}
.buttons { display: flex; flex-wrap: wrap; gap: 0.5rem; margin-top: 0.5rem; }
.quals { display: grid; grid-template-columns: repeat(auto-fill, minmax(11rem, 1fr)); gap: 0.5rem; width: 100%; }
.choice { display: flex; flex-direction: column; }
.choice .soft { font-size: 0.85rem; }
.why, .run label { display: block; margin: 0.6rem 0 0.25rem; }
.run label { font-weight: 600; }
.legend { font-size: 0.95rem; }
.bar {
  position: sticky; bottom: 0; z-index: 1; max-height: 50vh; overflow-y: auto;
  margin: 1.5rem -1rem 0; padding: 0.6rem 1rem;
  background: var(--card); border-top: 2px solid var(--accent);
}
.bar-in { max-width: 46rem; margin: 0 auto; }
.bar p { margin: 0.25rem 0; font-size: 0.95rem; }
textarea { width: 100%; }
#text { height: 8rem; font-family: ui-monospace, monospace; font-size: 0.85rem; }
[hidden] { display: none; }
</style>
</head>
<body>
<div id="incomplete" class="stop" role="alert" hidden></div>
<main>
<p id="start">This page has not started, and nothing has been answered. It needs JavaScript, which
runs only inside this file. If it stays like this, the file is damaged: run the command again.</p>
<h1>Which of these were visits?</h1>

<section class="todo" aria-labelledby="todo-title">
<h2 id="todo-title">What to do</h2>
<ol>
<li>Look at each stretch below. A stretch is some days when your photos are in one region.</li>
<li>If you remember it, press the answer that is true. Answer only from your own memory.</li>
<li>If you are not sure, leave it blank. That is fine.</li>
<li>When you stop, press <strong>Download answers</strong> at the bottom. Then tell the person
who runs the tool that the file trips-answers.json is saved.</li>
</ol>
<p class="safe">This page sends nothing anywhere. Nothing changes on your profile from this page.
A plan is made from your file later, and you read it first.</p>
</section>

<h2>What the answers mean</h2>
<ul id="meanings" class="legend"></ul>
<details>
<summary>Good to know</summary>
<ul>
<li>A photo does not prove a visit. A stretch begins and ends on a day with a photo, and the days
with no photo in it are named.</li>
<li>The first or the last day of a stretch can be a flight day: photos in the region were taken
at speed, as at an airport. It is in the stretch unless you leave it out. After a night flight a
phone can still say the old place, so it can be a day too many.</li>
<li>A day beside a stretch can have photos in the region beside an impossible jump, and none at
speed. Those say the old place as often as not, so it is out unless you include it.</li>
<li>Times are by the photo's own clock.</li>
<li>Stretches that are on your profile already, or cannot go into a trip, are folded away in
their place. Open a fold to see them. They are there so that the order is true.</li>
</ul>
</details>

<h2>Your stretches</h2>
<p id="howmany"></p>
<p id="legend" class="legend soft"></p>
<div class="find">
<label for="search">Search by region name</label>
<input type="search" id="search" autocomplete="off" spellcheck="false" aria-describedby="found">
<button type="button" id="search-clear" hidden>Show every stretch again</button>
</div>
<p id="found" aria-live="polite"></p>
<div class="buttons"><button type="button" id="unfold" hidden>Open the folded stretches</button></div>
<p id="unused" class="warn" hidden></p>
<div id="list"></div>

<h2>The trips your answers make</h2>
<p class="soft">Nothing is made by this page. This is what the plan would have in it.</p>
<div id="preview"></div>

<details id="looked">
<summary>What was looked at, and what was left out</summary>
<h3>What was looked at</h3>
<ul id="about"></ul>
<h3>Sources</h3>
<ul id="sources"></ul>
<h3>What was left out, and why</h3>
<ul id="left-out"></ul>
<details>
<summary>The same photos at other gaps</summary>
<p class="soft">A stretch goes on over days with no photo, if there are fewer of them in a row than
the gap. This is how many there would be at other gaps.</p>
<div class="wide" role="region" aria-label="Stretches by gap" tabindex="0">
<table id="gaps"></table>
</div>
</details>
</details>
</main>
<div class="bar" id="bar">
<div class="bar-in">
<div id="news" aria-live="polite" aria-atomic="false">
<p id="counts"></p>
<p id="said"></p>
<p id="kept" class="soft"></p>
</div>
<div class="buttons">
<button type="button" id="download" class="primary">Download answers</button>
<button type="button" id="copy">Copy answers</button>
<button type="button" id="show">Show the text</button>
</div>
<p class="soft">It saves a file named trips-answers.json. Then tell the person who runs the tool
that it is saved.</p>
<textarea id="text" readonly spellcheck="false" aria-label="Your answers, as text" hidden></textarea>
</div>
</div>

<script type="application/json" id="data">__DATA__</script>

<script id="logic">
/* What the page decides, with no document in it, so that it can be run without one. */
const Trips = (() => {
  "use strict";

  const FILE = "trips-answers.json";
  const NO = "Not a visit – leave it out";
  const ASK = "I don't remember";
  const LEAVE_DAY = "Leave this day out";
  const INCLUDE_DAY = "Include this day";
  const CUT_WORDS = { same: "Same trip", cut: "A new trip starts here" };
  const CUTS = Object.keys(CUT_WORDS);

  const plural = (n, one, many = one + "s") => n + " " + (n === 1 ? one : many);
  const idOf = (run) => run.region + ":" + run.first + ":" + run.last;
  const outOf = (run, day) => "out:" + idOf(run) + ":" + day;
  /* The flight days that can be left out: where a quality is taken. */
  const leavable = (run) => (["offered", "held"].includes(run.status) ? run.flight : []);
  const inOf = (run, day) => "in:" + idOf(run) + ":" + day;
  /* The days beside a jump that can be included: the same runs, and the days the list offers. */
  const joinable = (run) => (["offered", "held"].includes(run.status) ? run.includable : []);
  const cutOf = (edge) => edge.before + "|" + edge.after;
  const kindOf = (text) => text.split(":")[0];
  const within = (ranges, n) => ranges.some(([low, high]) => low <= n && n <= high);
  const points = (text) => [...text].map((ch) => ch.codePointAt(0));

  /* What a name is shown as. Direction marks reorder what is beside them. The data that is hashed
     and exported keeps them. */
  function shown(data, text, fallback = "") {
    const plain = [...text].filter((ch) => !data.page.controls.includes(ch.codePointAt(0))).join("");
    return plain.trim() ? plain : fallback;
  }

  /* -- the owner's words: the same rules as `words_problem` and `_says` in Python */

  const says = (data, text) => points(text).some((n) => !within(data.page.blank, n));

  function wordsProblem(data, text) {
    const all = points(text);
    if (all.length > data.page.max_words) {
      return "too long: " + all.length + " of " + data.page.max_words + " characters";
    }
    if (all.some((n) => within(data.page.refused, n))) {
      return "they have a line break or another control character in them";
    }
    if (!says(data, text)) return "there is nothing that can be read in them";
    return "";
  }

  /* -- what may be answered */

  const qualities = (data) => Object.keys(data.page.quality);

  /* The answers that a run takes, in the order of its buttons. */
  function takes(data, run) {
    if (run.status === "there" || run.status === "home") return [];
    return run.status === "fixed" ? ["no"] : [...qualities(data), "no", "?"];
  }

  function answerWord(data, value) {
    if (value === "no") return NO;
    if (value === "?") return ASK;
    return value + " – " + data.page.quality[value];
  }

  const marksNothing = (data, value) => Number(value) < data.page.marks_from;
  const MARKS_NOTHING = "stored, but does not mark the region";

  /* Every answer there can be: the name it is kept under, and what it can be. */
  function slots(data) {
    const out = new Map();
    for (const run of data.runs) {
      const values = takes(data, run);
      if (values.length) out.set("run:" + idOf(run), (text) => values.includes(text));
      if (run.status === "held") out.set("words:" + idOf(run), (text) => text !== "");
      for (const day of leavable(run)) out.set(outOf(run, day), (text) => text === "out");
      for (const day of joinable(run)) out.set(inOf(run, day), (text) => text === "in");
    }
    for (const edge of data.boundaries) {
      if (!edge.forced) out.set("cut:" + cutOf(edge), (text) => CUTS.includes(text));
    }
    return out;
  }

  /* The answers, each kept under a name of its own, so that a press in one tab never writes what
     another tab has changed. `where` gives the browser's storage, and it and every use of it may
     throw. A press that could not be stored is held here: it wins over storage in this tab, as an
     answer and as a clear, until a press on the same thing is stored. */
  function openStore(where, data) {
    const known = slots(data);
    const nameOf = (key) => "wanderfill-trips-review:" + data.sha256 + ":" + key;
    const answers = new Map();
    const held = new Set(); /* pressed here and not stored */
    const unused = new Set(); /* stored, and no answer */
    let readable = true;

    /* Text or null. Anything else is a storage that is not there, and as "nothing stored" it
       would let go of a clear that was never made. */
    function read(key) {
      const text = where().getItem(nameOf(key));
      if (text !== null && typeof text !== "string") throw new Error("not a stored value");
      return text;
    }

    function take(key, text) {
      const good = text !== null && known.get(key)(text);
      if (good) answers.set(key, text);
      else answers.delete(key);
      if (good || text === null) unused.delete(key);
      else unused.add(key);
    }

    function hold(key, value) {
      take(key, value === "" ? null : value);
      held.add(key);
    }

    function pullOne(key) {
      if (held.has(key)) return;
      try {
        take(key, read(key));
      } catch {
        readable = false; /* what was read before stays */
      }
    }

    function pull() {
      readable = true;
      for (const key of known.keys()) pullOne(key);
    }

    /* Whether the storage keeps what it is given and lets go of it. Where the old value is read
       back after a write that did not throw, this tells another tab's answer, which is the later
       one, from a write that was lost. It looks under a name that no answer and no tab has. */
    function keeps() {
      const name = nameOf("probe:" + Math.random());
      where().setItem(name, "1");
      const kept = where().getItem(name) === "1";
      where().removeItem(name);
      return kept && where().getItem(name) === null;
    }

    function set(key, value) {
      if (!known.has(key) || typeof value !== "string") return;
      if (value !== "" && !known.get(key)(value)) return;
      const wanted = value === "" ? null : value;
      try {
        const was = read(key);
        if (wanted === null) where().removeItem(nameOf(key));
        else where().setItem(nameOf(key), wanted);
        const now = read(key);
        if (now !== wanted && now === was && !keeps()) {
          hold(key, value);
        } else {
          held.delete(key);
          take(key, now === wanted ? now : read(key)); /* which another tab has just written */
        }
      } catch {
        hold(key, value);
      }
    }

    pull();
    return {
      get: (key) => answers.get(key) || "",
      size: () => answers.size,
      kept: () => readable && !held.size,
      unused: () => unused.size,
      pull, pullOne, set,
    };
  }

  /* The answers as the file has them, in the order of the list. Words that cannot be taken are
     not in it: the file is not given out while there are any. */
  /* With a focus, only what is shown is given: `read_answers` refuses the rest. */
  function given(data, store) {
    const runs = {};
    const cuts = {};
    const view = inView(data);
    for (const [n, run] of data.runs.entries()) {
      if (view && !view.has(n)) continue;
      const row = {};
      const a = store.get("run:" + idOf(run));
      const words = store.get("words:" + idOf(run));
      if (a) row.a = a;
      if (words && !wordsProblem(data, words)) row.words = words;
      const out = leavable(run).filter((day) => store.get(outOf(run, day)));
      if (out.length) row.out = out;
      const within = joinable(run).filter((day) => store.get(inOf(run, day)));
      if (within.length) row.in = within;
      if (Object.keys(row).length) runs[idOf(run)] = row;
    }
    for (const [n, edge] of data.boundaries.entries()) {
      if (view && !(view.has(n) && view.has(n + 1))) continue;
      const cut = store.get("cut:" + cutOf(edge));
      if (cut) cuts[cutOf(edge)] = cut;
    }
    return { runs, cuts };
  }

  /* Why the words of a run cannot be taken, or "". */
  function problemOf(data, store, run) {
    const words = store.get("words:" + idOf(run));
    return words ? wordsProblem(data, words) : "";
  }

  const problems = (data, store) => data.runs
    .filter((run, n) => !inView(data) || inView(data).has(n))
    .map((run) => [run, problemOf(data, store, run)])
    .filter(([, why]) => why)
    .map(([run, why]) => runTitle(data, run) + ": " + why);

  const exportText = (data, store) => JSON.stringify(
    { format: 1, account: data.account, manifest: data.sha256, ...given(data, store) },
    null, 1) + "\n";

  /* -- from answers to trips: the same rules as `group` in trips.py, in the same words */

  function group(data, answers) {
    const { runs, boundaries } = data;
    const rowOf = (run) => answers.runs[idOf(run)] || {};
    const wordsOf = (run) => rowOf(run).words || "";

    const stretches = [];
    runs.forEach((run, n) => {
      const openEnd = run.reasons.map(kindOf).includes("open") && !says(data, wordsOf(run));
      const edge = n ? boundaries[n - 1] : null;
      const said = edge ? answers.cuts[cutOf(edge)] : undefined;
      if (edge === null || edge.forced || openEnd || said === "cut") {
        stretches.push({ members: [], holds: [] });
      }
      stretches[stretches.length - 1].members.push(run);
    });

    const trips = [];
    const notMade = [];
    for (const { members, holds } of stretches) {
      const rows = [];
      for (const run of members) {
        const answer = rowOf(run).a;
        if (run.status === "there" || run.status === "home" || answer === "no") continue;
        if (answer === undefined) {
          holds.push(idOf(run) + " is not answered");
        } else if (answer === "?") {
          holds.push(idOf(run) + " is answered with a question mark");
        } else if (run.status === "held" && !says(data, wordsOf(run)) &&
            !(answer === ONE && oneWillDo(run))) {
          holds.push(idOf(run) + " needs words of yours");
        } else {
          /* Without a flight day, the silent days between it and the rest are not in it. */
          const out = rowOf(run).out || [];
          const within = rowOf(run).in || [];
          const kept = [...run.days, ...run.flight.filter((d) => !out.includes(d)),
            ...run.includable.filter((d) => within.includes(d))].sort();
          rows.push([run, Number(answer), wordsOf(run), kept[0], kept[kept.length - 1]]);
        }
      }
      const once = new Map();
      for (const [run] of rows) {
        if (!once.has(run.region)) {
          once.set(run.region, run);
        } else {
          holds.push("a trip has a region once, and " + idOf(once.get(run.region)) + " and " +
            idOf(run) + ' are of one region; press "' + CUT_WORDS.cut +
            '" somewhere between the two');
        }
      }
      if (holds.length) {
        notMade.push({ runs: members.map(idOf), reasons: holds });
      } else if (rows.length) {
        trips.push({
          rows: rows.map(([run, quality, words, first, last]) =>
            [idOf(run), quality, words, first, last]),
          date_from: rows.map((row) => row[3]).sort()[0],
          date_to: rows.map((row) => row[4]).sort()[rows.length - 1],
        });
      }
    }
    return { trips, notMade };
  }

  /* -- what is said */

  /* With the id, for two regions may look alike. */
  function regionTitle(data, id) {
    const run = data.runs.find((r) => r.region === id);
    const plain = run ? shown(data, run.name) : "";
    return plain ? plain + " (" + id + ")" : (run ? "Region " : "region ") + id;
  }

  const span = (first, last) => (first === last ? first : first + " to " + last);
  const runTitle = (data, run) => regionTitle(data, run.region) + ", " + span(run.first, run.last);

  /* A text of the planner, with the region and the days of a run where it has the id. */
  const named = (data, text) => text.replace(
    /(-?\d+):(\d{4}-\d\d-\d\d):(\d{4}-\d\d-\d\d)/g,
    (_, id, first, last) => regionTitle(data, Number(id)) + ", " + span(first, last));

  const cap = (text) => text.charAt(0).toUpperCase() + text.slice(1);

  const NOT_OVER = "This stretch may not be over: no photo on a later day shows you in another region.";

  /* A reason, a flag or a suggestion of the planner, by its kind. */
  const PLAIN = {
    open: () => NOT_OVER,
    brief: (d) => "Very short: " + d + ".",
    "layover?": () => "It may be a change of planes: under 24 hours, with a photo at travel speed " +
      "before it and after it.",
    undated: (d) => (/^and \d+ more/.test(d)
      ? cap(d).replace(/^(And 1 more visit) with/, "$1 on your profile that has")
        .replace(/^(And \d+ more visits) with/, "$1 on your profile that have") + " may be it."
      : "It may be a visit on your profile that has no full dates: " +
        d.replace(/^may be /, "") + "."),
    overlap: (d) => "It shares a day with a visit on your profile: " +
      d.replace(/^shares a day with /, "") + ".",
    continuation: (d, data) => cap(named(data, d.replace(/\brun (?=-?\d+:)/, "the photos in "))) + ".",
    "not read": (d) => "The map could not be read for a photo on " + d.replace(/^a map tile on /, "") +
      ". Run the command again.",
    "stale map": (d) => "A photo is in a region that is not in the list of regions, on " +
      d.replace(/^a region not in the catalogue on /, "") + ".",
    across: (d) => (d.startsWith("it starts")
      ? "It starts before the first day you asked for, " + d.replace(/^.* /, "")
      : "It ends after the last day you asked for, " + d.replace(/^.* /, "")) + ".",
    clock: () => "Its photos have two clocks, over 12 hours apart, so its dates are not certain.",
    there: (d) => "It is on your profile already, with these dates: " + d + ".",
    conflict: () => "Conflict: a photo of one of these days has an impossible jump.",
    "against camera": () => "Against your camera: a photo of your glasses on one of these days " +
      "is placed here, where your phone's camera was not at the time.",
    "evidence thin": () => "Evidence thin: few photos, or close together in time or place.",
    "fast near": () => "Fast: a photo at travel speed within 6 hours before, after or during it.",
    track: (d, data) => "Your track file has " + d.replace(/\bregion (-?\d+)/g, (_, id) =>
      regionTitle(data, Number(id))) + ".",
    fast: (d) => cap(d) + ".",
    gap: (d, data) => "More than " + plural(data.params.gap_days, "day") + " between them: " +
      d.replace(/^nothing from /, "") + ".",
    profile: () => "One of them is on your profile already, so a new trip always starts here.",
    home: (d) => cap(d) + ".",
    "home part": () => "Partly inside a home range you gave, so it is asked about as any other.",
  };

  function plainText(data, text) {
    const kind = kindOf(text);
    const detail = text.slice(kind.length + 1).trim();
    return Object.hasOwn(PLAIN, kind) ? PLAIN[kind](detail, data) : text;
  }

  const RELEASES = {
    open: "it may not be over",
    brief: "it is very short",
    "layover?": "it may be a change of planes",
    undated: "it may be the visit on your profile",
  };

  /* The answer "1" and the reasons it answers by itself, as in trips.py. */
  const ONE = "1";
  const SHORT_ONLY = ["brief", "layover?"];
  const oneWillDo = (run) => run.reasons.every((r) => SHORT_ONLY.includes(kindOf(r)));

  function wordsLabel(data, run) {
    const kinds = [...new Set(run.reasons.map(kindOf))];
    if (oneWillDo(run)) {
      return 'Answer "' + answerWord(data, ONE) + '" and nothing more is needed. For any other ' +
        "answer you also need your own words: write only what you remember yourself. They are " +
        "needed because " + kinds.map((k) => RELEASES[k]).join("; ") + ".";
    }
    return "Needed: your own words. Write only what you remember yourself. Without them this " +
      "stretch goes into no trip. They are needed because " +
      kinds.map((k) => RELEASES[k]).join("; ") + ".";
  }

  const WHY_NOT = {
    held: "Photos alone do not show this visit. See below what it needs.",
    fixed: "This stretch cannot go into a trip.",
    there: "This stretch is on your profile already. Nothing to answer.",
    home: "You said this region was home on these days. Nothing to answer.",
    offered: "",
  };

  /* -- the trips there are while nothing is answered: the same rule as `stretches` in trips.py.
     A new one starts at a forced boundary and before an open run; a suggested cut splits none. */

  function stretchesOf(data) {
    const out = [];
    data.runs.forEach((run, n) => {
      if (!n || data.boundaries[n - 1].forced || run.reasons.map(kindOf).includes("open")) {
        out.push([]);
      }
      out[out.length - 1].push(n);
    });
    return out;
  }

  const focusOf = (data) => data.params.focus || null;

  /* The same as `in_focus` in trips.py: the trips with a run of a focus region and a run that
     takes an answer, and the one before each that starts at an open run with no forced boundary
     before it, for words on that run would join the two. Null with no focus. */
  function inFocus(data) {
    const focus = focusOf(data);
    if (!focus) return null;
    const parts = stretchesOf(data);
    const quiet = (run) => run.status === "there" || run.status === "home";
    const shown = new Set();
    parts.forEach((part, k) => {
      if (part.some((n) => focus.includes(data.runs[n].region)) &&
          part.some((n) => !quiet(data.runs[n]))) shown.add(k);
    });
    for (const k of [...shown].sort((a, b) => b - a)) {
      for (let j = k; j && !data.boundaries[parts[j][0] - 1].forced; j -= 1) shown.add(j - 1);
    }
    return [...shown].sort((a, b) => a - b).map((k) => parts[k]);
  }

  /* The places of the runs that are shown, or null where every run is. */
  function inView(data) {
    const parts = inFocus(data);
    return parts ? new Set(parts.flat()) : null;
  }

  /* -- how the list is laid out: what is shown, and what is folded away in its place */

  /* A run that takes a quality has a card of its own. The rest is folded. */
  const answerable = (run) => ["offered", "held"].includes(run.status);

  /* The list in its order: runs and edges, with every row of runs that take no quality, and the
     edges between them, in one fold. An edge beside a fold is in it only where it is forced, for
     only then is there nothing to answer in it. Flattened, it is run, edge, run, ... as before. */
  function layout(data) {
    const parts = inFocus(data);
    if (parts) return focusLayout(data, parts);
    const items = [];
    let fold = null;
    data.runs.forEach((run, n) => {
      const here = { run: n };
      if (n) {
        const edge = { edge: n - 1 };
        const forced = data.boundaries[n - 1].forced;
        const was = !answerable(data.runs[n - 1]);
        if (was && !answerable(run)) {
          fold.items.push(edge);
        } else if (was) {
          if (forced) fold.items.push(edge);
          else items.push(edge);
          fold = null;
        } else if (!answerable(run)) {
          fold = { items: [] };
          if (forced) fold.items.push(edge);
          else items.push(edge);
          items.push(fold);
        } else {
          items.push(edge);
        }
      } else if (!answerable(run)) {
        fold = { items: [] };
        items.push(fold);
      }
      (answerable(run) ? items : fold.items).push(here);
    });
    return items;
  }

  /* With a focus: each trip that is shown, whole, with nothing folded, and between two that are
     not next to each other how many runs are not shown. */
  function focusLayout(data, parts) {
    const items = [];
    let last = -1;
    for (const part of parts) {
      if (last >= 0 && part[0] === last + 1) items.push({ edge: last });
      else if (part[0] > last + 1) items.push({ gap: part[0] - last - 1 });
      items.push({ trip: true, items: part.flatMap((n, i) => (i ? [{ edge: n - 1 }] : [])
        .concat([{ run: n }])) });
      last = part[part.length - 1];
    }
    if (last < data.runs.length - 1) items.push({ gap: data.runs.length - 1 - last });
    return items;
  }

  const flat = (items) => items.flatMap((item) => (item.items ? flat(item.items)
    : "gap" in item ? [] : [item]));

  function tripHead(data, trip) {
    const runs = flat(trip.items).filter((i) => "run" in i).map((i) => data.runs[i.run]);
    return "A trip: " + longSpan(runs[0].first, runs.map((r) => r.last).sort().pop()) + " · " +
      plural(runs.length, "stretch", "stretches");
  }

  const hiddenText = (n) => plural(n, "stretch", "stretches") + " not shown here.";

  const isNamed = (data, run) => Boolean(focusOf(data)) && focusOf(data).includes(run.region);
  const NAMED = "You named this region";

  function foldText(data, fold) {
    const runs = fold.items.filter((i) => "run" in i).map((i) => data.runs[i.run]);
    const there = runs.filter((r) => r.status === "there").length;
    const home = runs.filter((r) => r.status === "home").length;
    const parts = [];
    if (there) parts.push(there + " on your profile already");
    if (home) parts.push(home + " at home");
    if (runs.length - there - home) {
      parts.push(runs.length - there - home + " that cannot go into a trip");
    }
    return "Folded here: " + plural(runs.length, "more stretch", "more stretches") + " (" +
      parts.join(", ") + "). ";
  }

  /* How many stretches in a fold are not answered: they hold the trip they are in, as
     anywhere. A boundary with no answer is one trip, so it is no open question. */
  function openIn(data, store, fold) {
    return fold.items.filter((i) => "run" in i && takes(data, data.runs[i.run]).length &&
      !store.get("run:" + idOf(data.runs[i.run]))).length;
  }

  const openText = (n) => (n ? plural(n, "question") + " in here " + (n === 1 ? "has" : "have") +
    " no answer yet." : "");

  /* -- finding a region by its name */

  const plainCase = (text) => text.normalize("NFD").replace(/\p{M}/gu, "").toLowerCase().trim();

  function matches(data, run, query) {
    const q = plainCase(query);
    return !q || plainCase(shown(data, run.name)).includes(q) || String(run.region) === q;
  }

  const foundText = (n) => (n ? plural(n, "stretch", "stretches") + " found."
    : "No stretch has that in its region name. Check the spelling, or type fewer letters.");

  /* -- a card, in plain words */

  const DAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
  const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov",
    "Dec"];

  function dateOf(day) {
    const [y, m, d] = day.split("-").map(Number);
    const date = new Date(0);
    date.setUTCFullYear(y, m - 1, d);
    return date;
  }

  function longDay(day, year = true) {
    const date = dateOf(day);
    return DAYS[date.getUTCDay()] + " " + date.getUTCDate() + " " + MONTHS[date.getUTCMonth()] +
      (year ? " " + date.getUTCFullYear() : "");
  }

  function longSpan(first, last) {
    if (first === last) return longDay(first);
    return longDay(first, first.slice(0, 4) !== last.slice(0, 4)) + " to " + longDay(last);
  }

  const dayCount = (first, last) => Math.round((dateOf(last) - dateOf(first)) / 86400000) + 1;

  function whenText(run) {
    const silent = run.silent.length ? " (" + run.silent.length + " with no photo)" : "";
    return longSpan(run.first, run.last) + " · " + plural(dayCount(run.first, run.last), "day") +
      silent + " · " + plural(run.photos, "photo");
  }

  const regionName = (data, run) => shown(data, run.name, "Region " + run.region);

  const ASK_RUN = "Was this a visit? Press one answer.";
  const ASK_FIXED = "It takes one answer only:";

  function edgeQuestion(data, prior, after) {
    return "From " + regionName(data, prior) + " to " + regionName(data, after) +
      ": one trip, or does a new trip start here?";
  }

  const STANDING = 'Nothing here suggests a new trip, so it stands at "' + CUT_WORDS.same +
    '". You can change it.';
  const STANDS = 'Unless you press "' + CUT_WORDS.cut + '", it is one trip.';

  /* What the answers mean, with the site's own words for each quality. */
  function meanings(data) {
    const q = qualities(data);
    const marking = q.filter((v) => !marksNothing(data, v));
    const not = q.filter((v) => marksNothing(data, v));
    return [
      '"' + answerWord(data, marking[0]) + '" to "' + answerWord(data, marking[marking.length - 1]) +
        '": the stretch goes into its trip, as a visit of that kind.',
      ...not.map((v) => '"' + answerWord(data, v) + '": ' + MARKS_NOTHING + " on NomadMania."),
      '"' + NO + '": it goes into no trip. It never removes anything from your profile.',
      '"' + ASK + '": a final answer. The whole trip that the stretch is in is not made.',
      "Leaving a question blank is fine. Then the trip that it is in is not made.",
    ];
  }

  function legend(data) {
    const not = qualities(data).filter((v) => marksNothing(data, v));
    return not.map((v) => '"' + answerWord(data, v) + '" does not mark the region on ' +
      "NomadMania. ").join("") + "A blank is fine: it holds the trip it is in, and that trip " +
      "is not made.";
  }

  function howMany(data) {
    const parts = inFocus(data);
    if (parts) {
      const focus = focusOf(data);
      const names = focus.map((id) => {
        const run = data.runs.find((r) => r.region === id);
        return run ? regionName(data, run) : "region " + id + ", with no stretch on this list";
      });
      const own = parts.filter((p) => p.some((n) => focus.includes(data.runs[n].region))).length;
      const added = parts.length - own;
      const rest = data.runs.length - parts.flat().length;
      return "Showing the " + plural(own, "trip") + " with the regions you named (" +
        names.join(", ") + ")" + (added ? ", and " + plural(added, "trip") + " just before " +
        "them, which your words on a stay that may not be over would join to them" : "") + ". " +
        plural(rest, "other stretch", "other stretches") + (rest === 1 ? " is" : " are") +
        " not shown: what is not shown is not answered, and does not hold these trips.";
    }
    const ask = data.runs.filter(answerable);
    const held = ask.filter((r) => r.status === "held").length;
    const rest = data.runs.length - ask.length;
    return plural(ask.length, "stretch", "stretches") + " can go into a trip" +
      (held ? ", and " + held + " of them " + (held === 1 ? "needs" : "need") +
        " your own words as well" : "") + "." +
      (rest ? " " + plural(rest, "other stretch", "other stretches") + " are folded away in " +
        "their place: they are on your profile already, " +
        (data.runs.some((r) => r.status === "home") ? "at home, " : "") +
        "or cannot go into a trip." : "");
  }

  /* Days that follow one another are written as one span. */
  function dayList(days) {
    const next = (day) => {
      const [y, m, d] = day.split("-").map(Number);
      const date = new Date(0);
      date.setUTCFullYear(y, m - 1, d + 1);
      return date.toISOString().slice(0, 10);
    };
    const spans = [];
    for (const day of days) {
      const last = spans[spans.length - 1];
      if (last && next(last[1]) === day) last[1] = day;
      else spans.push([day, day]);
    }
    return spans.map(([a, b]) => span(a, b)).join(", ");
  }

  function clockText(photo) {
    const minutes = Math.trunc(Math.abs(photo.zone) / 60);
    const hours = Math.trunc(minutes / 60);
    const rest = minutes % 60 ? ":" + String(minutes % 60).padStart(2, "0") : "";
    const zone = minutes ? (photo.zone < 0 ? "-" : "+") + hours + rest : "";
    return photo.at.slice(0, 10) + " " + photo.at.slice(11, 16) + ", clock UTC" + zone;
  }

  const GRADES = {
    strong: "a set of photos apart in time and place, one with the front camera",
    serial: "a set of photos apart in time and place",
    thin: "few photos, or close together",
    none: "not graded",
  };

  const ends = (row) => (row.date_from === null && row.date_to === null ? "no dates"
    : row.date_from !== null && row.date_from === row.date_to ? row.date_from
      : (row.date_from || "no date") + " to " + (row.date_to || "no date"));

  function visitText(data, v) {
    const word = qualities(data).includes(String(v.quality)) ? answerWord(data, String(v.quality))
      : v.quality === 0 ? data.page.no_visit : "quality " + v.quality;
    return ends(v) + ", " + word + (v.trip_id === null ? "" : ", in a trip");
  }

  const tripText = (data, t) => shown(data, ends(t)) +
    (t.description && shown(data, t.description) ? ", " + shown(data, t.description) : "");

  function facts(data, run) {
    const out = ["Days with photos: " + dayList(run.days)];
    if (run.silent.length) out.push("Days with no photo: " + dayList(run.silent));
    out.push(plural(run.photos, "photo") + (run.photos === 1 ? ": " + clockText(run.first_photo)
      : ". First: " + clockText(run.first_photo) + ". Last: " + clockText(run.last_photo)));
    if (run.glasses) {
      out.push(run.glasses === run.photos
        ? "Every photo is of your glasses, with your phone's position: none is of your camera"
        : run.glasses + " of the " + run.photos + " photos are of your glasses, with your " +
          "phone's position");
    }
    out.push("Evidence: " + run.evidence + ", " + GRADES[run.evidence]);
    if (!data.visits[run.region].length) out.push("No visit to this region is on your profile");
    return out;
  }

  /* A flight day, as it is said beside its button. */
  const jumps = (n) => plural(n, "photo") + " in the region beside an impossible jump, as when " +
    "a phone keeps its position through a flight";

  function flightText(run, n) {
    const [fast, conflict] = run.flight_photos[n];
    const day = run.flight[n];
    const kinds = [plural(fast, "photo") + " taken at speed in the region"];
    if (conflict) kinds.push(jumps(conflict));
    return "The " + (day < run.days[0] ? "first" : "last") + " day is a flight day: " + day + ", " +
      kinds.join(", and ");
  }

  function jumpText(run, n) {
    const day = run.jump[n];
    return "A day " + (day < run.first ? "before" : "after") + " it, " + day + ", has " +
      jumps(run.jump_photos[n]) + ". It is not in the dates" +
      (joinable(run).includes(day) ? " unless you include it." : ".");
  }

  /* By date, and those with no first day last. */
  const byDate = (rows) => [...rows].sort((a, b) => {
    const [x, y] = [a.date_from || "9999", b.date_from || "9999"];
    return x < y ? -1 : Number(x > y);
  });

  const visitLines = (data, run) => byDate(data.visits[run.region]).map((v) => visitText(data, v));
  const visitsTitle = (n) => plural(n, "visit") + " of this region on your profile";

  /* Which trips are over a run is worked out once, in Python, and is in the data. */
  const tripLines = (data, run) =>
    byDate(data.page.over[idOf(run)].map((n) => data.trips[n])).map((t) => tripText(data, t));
  const tripsTitle = (n) => (n > 3 ? n + " trips" : "Trips") + " on your profile over these days";

  /* The stretch after a place may not be over: until it has words, trips.py starts a new trip
     there, whatever is pressed. */
  const opensAfter = (edge, after) => !edge.forced && after.reasons.map(kindOf).includes("open");

  function edgeNotes(data, edge, after) {
    const out = edge.suggestions.map((s) => plainText(data, s));
    if (opensAfter(edge, after)) {
      out.push("The stretch after this may not be over. While it has no words of yours, a new " +
        "trip starts here.");
    }
    return out;
  }

  /* What stands at a place when nothing is pressed there, as trips.py decides it, or "".
     Before a stretch that may not be over its note says it: a new trip starts there while
     the stretch has no words, whatever is pressed, so nothing stands at "Same trip". */
  function standingText(data, edge, after) {
    if (opensAfter(edge, after)) return "";
    return edge.suggestions.length ? STANDS : STANDING;
  }

  /* The answer pressed when nothing is stored: "same" where nothing suggests a new trip. */
  const standingCut = (edge, after) =>
    edge.suggestions.length || opensAfter(edge, after) ? "" : "same";

  function incomplete(data) {
    const { tiles_read: read, tiles_unread: tiles, unread_photos: photos } = data.coverage;
    const rows = data.sources.reduce((sum, s) => sum + s.skipped, 0);
    const out = [];
    if (tiles || photos) {
      out.push(tiles + " of " + (read + tiles) + " map tiles could not be read, and " +
        plural(photos, "photo") + " could not be put in a region.");
    }
    if (rows) {
      out.push(plural(rows, "row") + " of your tracks could not be read, so a day that would end " +
        "a stretch can be missing.");
    }
    if (!out.length) return "";
    return "This list is incomplete. " + out.join(" ") + " Run the command again; the answers you " +
      "give here are for this list only.";
  }

  function gapText(gap) {
    if (gap === 1) return "Every day with no photo ends a stretch";
    if (gap === 2) return "One day with no photo does not end a stretch";
    return "Up to " + (gap - 1) + " days with no photo in a row do not end a stretch";
  }

  function about(data) {
    const p = data.params;
    return [
      "Account " + data.account,
      "Days from " + p.since + " to " + (p.until || "the newest one"),
      gapText(p.gap_days),
      "Over " + p.speeds.fast_kmh + " km/h a photo is in the air",
      p.flight_days ? "A day of photos in flight beside a stretch is in it" :
        "Days of photos in flight are in no stretch",
      ...(p.flight_days ? ["A day with photos beside a jump only is out unless you include it"] : []),
      plural(data.runs.length, "stretch", "stretches") + " on this list",
      plural(data.coverage.tiles_read, "map tile") + " read, " + data.coverage.tiles_unread +
        " not read",
      "Made " + shown(data, data.created) + ". List " + data.sha256.slice(0, 12),
    ];
  }

  const COUNTED = { photos: "photo", track: "row", spans: "span" };
  const SOURCE = { photos: "Photos", track: "Day-by-day track", spans: "Your spans file" };

  function sources(data) {
    const out = data.sources.map((s) => SOURCE[s.kind] + ": " + shown(data, s.label) + ", " +
      plural(s.count, COUNTED[s.kind]) + (s.count ? ", " + span(s.first, s.last) : "") +
      (s.sha256 ? ", file " + s.sha256.slice(0, 12) : "") +
      (s.skipped ? ", " + plural(s.skipped, "row") + " could not be read" : ""));
    if (data.no_track) out.push("You said there is no day-by-day track for these dates.");
    return out;
  }

  const LEFT_OUT = {
    other_origin: "of another camera or another app, which were not used",
    no_place: "with no coordinate, so that a day with one is not a day with no photo",
    no_utc: "with no absolute time",
    span_none: "in a stretch you said not to use",
    conflict: "beside an impossible jump",
    against_camera: "of your glasses, where your phone's camera was not at the time",
    fast: "taken at travel speed",
    span_airports: "in a layover you named",
    unread: "where the map could not be read",
    stale: "in a region that is not in the list of regions",
    nowhere: "with no land near",
    nearest: "beside a region and not in it",
    edge: "near the edge of a region, or of what could be read",
    clock: "with no clock, or one that cannot be the local one",
  };

  function leftOut(data) {
    const out = Object.keys(LEFT_OUT).filter((k) => data.left_out[k])
      .map((k) => plural(data.left_out[k], "photo") + " " + LEFT_OUT[k]);
    return out.length ? out : ["Nothing was left out."];
  }

  const gapRows = (data) => [
    ["Days", "Stretches", "Cuts to answer", "Held"],
    ...data.sweep.map((r) => [
      r.gap_days + (r.gap_days === data.params.gap_days ? " (this list)" : ""),
      r.runs, r.suggested, r.held]),
  ];

  /* What the answers make, for the owner to read. */
  function preview(data, store) {
    const answers = given(data, store);
    const view = inView(data);
    const seen = (id) => !view || view.has(data.runs.findIndex((r) => idOf(r) === id));
    const made = group(data, answers);
    const trips = made.trips.filter((t) => seen(t.rows[0][0]));
    const notMade = made.notMade.filter((n) => seen(n.runs[0]));
    const titles = new Map(data.runs.map((run) => [idOf(run), runTitle(data, run)]));
    const region = (id) => regionTitle(data, Number(id.split(":")[0]));
    return {
      trips: trips.map((t) => ({
        title: "Trip: " + span(t.date_from, t.date_to),
        rows: t.rows.map(([id, quality, words, first, last]) => region(id) + ", " +
          span(first, last) + ": " +
          answerWord(data, String(quality)) +
          (marksNothing(data, quality) ? " (" + MARKS_NOTHING + ")" : "") +
          (words ? ". Your words: " + shown(data, words) : "")),
      })),
      notMade: notMade.map((n) => ({
        title: "Not made: " + n.runs.map((id) => titles.get(id)).join("; "),
        reasons: n.reasons.map((r) => cap(named(data, r)) + "."),
      })),
      leftOut: data.runs.filter((run, n) => (!view || view.has(n)) && (
        run.status === "there" || run.status === "home" ||
        (answers.runs[idOf(run)] || {}).a === "no")).map((run) => "In no trip: " +
          titles.get(idOf(run)) + (run.status === "there" ? ", which is on your profile already"
          : run.status === "home" ? ", which you said was home" : ", which you left out")),
    };
  }

  function counts(data, store) {
    const view = inView(data);
    const ask = data.runs.filter((run, n) => (!view || view.has(n)) && takes(data, run).length);
    const cuts = data.boundaries.filter((e, n) => (!view || (view.has(n) && view.has(n + 1))) &&
      !e.forced && e.suggestions.length);
    return {
      runs: ask.length, answered: ask.filter((run) => store.get("run:" + idOf(run))).length,
      cuts: cuts.length, cut: cuts.filter((e) => store.get("cut:" + cutOf(e))).length,
    };
  }

  function countsText(data, store) {
    const n = counts(data, store);
    const { trips, notMade } = preview(data, store);
    const rows = trips.reduce((sum, t) => sum + t.rows.length, 0);
    return n.answered + " of " + plural(n.runs, "stretch", "stretches") + " and " + n.cut + " of " +
      plural(n.cuts, "question") + " between them answered. " + plural(trips.length, "trip") +
      " with " + plural(rows, "region") + ", " + notMade.length + " not made.";
  }

  function exportNote(data, store) {
    const n = counts(data, store);
    return "Answers to " + n.answered + " of " + plural(n.runs, "stretch", "stretches") +
      " are in it. What has no answer is not in it.";
  }

  const refusal = (list) => "Nothing was saved: some words cannot be taken. " + list.join(". ") + ".";

  function keptNote(store, before) {
    if (!store.kept()) {
      return "Your answers are not being kept by this browser. Download or copy them before you " +
        "close or reload this page.";
    }
    return (before ? plural(before, "answer") + " you gave on this list before " +
      (before === 1 ? "is" : "are") + " back. " : "") +
      "Answers are kept by this browser, for this list only.";
  }

  const unusedNote = (n) => n
    ? "What this browser had stored for " + plural(n, "question") + " of this list could not be " +
      "read and was not used. Such a question has no answer until you give it one."
    : "";

  return {
    CUT_WORDS, FILE, INCLUDE_DAY, LEAVE_DAY, MARKS_NOTHING, WHY_NOT, about, answerWord,
    countsText, cutOf, edgeNotes, exportNote, exportText, facts, flightText, gapRows, given, group,
    idOf, inOf, incomplete, joinable, jumpText, keptNote, leavable, leftOut, marksNothing, openStore,
    outOf, plainText, preview, problemOf, problems, refusal, runTitle, says, sources, takes,
    tripLines, tripsTitle, unusedNote, visitLines, visitsTitle, wordsLabel, wordsProblem,
    ASK_FIXED, ASK_RUN, NAMED, STANDING, STANDS, answerable, standingCut, standingText, hiddenText, inFocus, inView, isNamed,
    stretchesOf, tripHead, edgeQuestion, flat, foldText, foundText, howMany,
    layout, legend, longDay, longSpan, matches, meanings, openIn, openText, regionName, whenText,
  };
})();
</script>

<script id="page">
/* What the page draws. Every text of the data goes in through textContent. */
(() => {
  "use strict";

  const $ = (id) => document.getElementById(id);
  const data = JSON.parse($("data").textContent);
  const store = Trips.openStore(() => window.localStorage, data);
  const before = store.size();
  const redraw = []; /* of every run and every boundary */
  const cards = []; /* [box, run], for the search */
  const edges = []; /* [box, edge, prior, after] */
  const folds = []; /* [box, the fold, whether it was open before a search] */

  function el(tag, cls, text) {
    const e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text !== undefined) e.textContent = text;
    return e;
  }

  /* Writing a text again is news to a live region, though nothing in it changed. */
  function put(id, text) {
    if ($(id).textContent !== text) $(id).textContent = text;
  }

  function button(cls, text, act) {
    const b = el("button", cls, text);
    b.setAttribute("type", "button");
    b.addEventListener("click", act);
    return b;
  }

  const lines = (texts) => texts.map((t) => {
    const li = el("li", "", t);
    li.setAttribute("dir", "auto");
    return li;
  });

  function listOf(cls, texts) {
    const ul = el("ul", cls);
    ul.append(...lines(texts));
    return ul;
  }

  /* Closed, for there can be many lines in it. */
  function boxOf(cls, title, texts) {
    const box = el("details", cls);
    box.append(el("summary", "", title), listOf("", texts));
    return box;
  }

  function answered(key, value) {
    store.set(key, value);
    drawAll();
    put("said", ""); /* it was about a file without this answer */
  }

  /* One button for each value, and what is pressed when nothing is answered, or "". The
     qualities are in a grid of their own. */
  function choices(row, key, values, word, standing) {
    const buttons = values.map((v) => [v, button("", word(v), () => {
      if (v === standing) {
        store.pullOne(key);
        if (!store.get(key)) {
          drawAll();
          return; /* it stands there already, and nothing is stored of that */
        }
      }
      answered(key, v);
    })]);
    redraw.push(() => {
      const now = store.get(key) || standing;
      for (const [v, b] of buttons) b.setAttribute("aria-pressed", String(v === now));
    });
    const quals = el("div", "quals");
    if (values.some((v) => /^\d$/.test(v))) row.append(quals);
    for (const [v, b] of buttons) {
      const box = el("span", /^\d$/.test(v) ? "choice" : "");
      box.append(b);
      if (/^\d$/.test(v) && Trips.marksNothing(data, v)) {
        box.append(el("span", "soft", " " + Trips.MARKS_NOTHING));
      }
      (/^\d$/.test(v) ? quals : row).append(box);
    }
    if (!standing) row.append(button("clear", "Clear this answer", () => answered(key, "")));
  }

  function drawRun(run, n) {
    const id = Trips.idOf(run);
    const values = Trips.takes(data, run);
    const grey = !Trips.answerable(run);
    const box = el("div", grey ? "run grey" : run.status === "held" ? "run held" : "run");
    const name = el("h3", "name", Trips.regionName(data, run));
    name.setAttribute("id", "name-" + n);
    name.setAttribute("dir", "auto");
    const when = el("p", "when", Trips.whenText(run));
    when.setAttribute("id", "when-" + n);
    box.append(name, when);
    if (Trips.isNamed(data, run)) box.append(el("p", "tag", Trips.NAMED));

    /* Why it is held, or cannot go into a trip, before anything is asked. */
    if (Trips.WHY_NOT[run.status] || run.reasons.length) {
      const why = el("div", run.status === "held" ? "hold" : "");
      if (Trips.WHY_NOT[run.status]) why.append(el("p", "why", Trips.WHY_NOT[run.status]));
      if (run.reasons.length) {
        why.append(listOf("reasons", run.reasons.map((r) => Trips.plainText(data, r))));
      }
      box.append(why);
    }
    run.flight.forEach((day, i) => drawDay(box, "flight-" + n + "-" + i, Trips.flightText(run, i),
      Trips.leavable(run).includes(day) && [Trips.outOf(run, day), "out", Trips.LEAVE_DAY]));
    run.jump.forEach((day, i) => drawDay(box, "jump-" + n + "-" + i, Trips.jumpText(run, i),
      Trips.joinable(run).includes(day) && [Trips.inOf(run, day), "in", Trips.INCLUDE_DAY]));

    const row = el("div", "buttons");
    row.setAttribute("role", "group");
    row.setAttribute("aria-labelledby", "name-" + n + " when-" + n);
    if (values.length) {
      const ask = el("p", "ask", Trips.answerable(run) ? Trips.ASK_RUN : Trips.ASK_FIXED);
      box.append(ask);
      choices(row, "run:" + id, values, (v) => Trips.answerWord(data, v), "");
    }
    box.append(row);
    if (run.status === "held") drawWords(box, run, n);

    /* The rest of what is known of it, closed. */
    const more = el("details", "more");
    more.append(el("summary", "", "More about this stretch"));
    const said = el("div", "facts");
    said.append(...Trips.facts(data, run).map((f) => {
      const line = el("div", "", f);
      line.setAttribute("dir", "auto");
      return line;
    }));
    more.append(said);
    if (run.flags.length) {
      more.append(listOf("flags", run.flags.map((f) => Trips.plainText(data, f))));
    }
    const visits = Trips.visitLines(data, run);
    if (visits.length) more.append(boxOf("visits", Trips.visitsTitle(visits.length), visits));
    const trips = Trips.tripLines(data, run);
    if (trips.length > 3) {
      more.append(boxOf("over", Trips.tripsTitle(trips.length), trips));
    } else if (trips.length) {
      const few = el("div", "over");
      few.append(el("div", "", Trips.tripsTitle(trips.length)), listOf("", trips));
      more.append(few);
    }
    box.append(more);
    cards.push([box, run]);
    return box;
  }

  /* A day beside a run, and one button, which takes back what it did. A flight day is in until
     it is pressed, and a day beside a jump is out. */
  function drawDay(box, id, said, answer) {
    const line = el("div", "flight");
    const text = el("p", "", said);
    text.setAttribute("id", id);
    line.append(text);
    if (answer) {
      const [key, value, word] = answer;
      const b = button("", word, () => answered(key, store.get(key) ? "" : value));
      b.setAttribute("aria-describedby", id);
      redraw.push(() => b.setAttribute("aria-pressed", String(store.get(key) === value)));
      line.append(b);
    }
    box.append(line);
  }

  /* Kept as typed, whatever it is. What cannot be taken is said here, and stops the file. */
  function drawWords(box, run, n) {
    const key = "words:" + Trips.idOf(run);
    const label = el("label", "", Trips.wordsLabel(data, run));
    const field = el("textarea", "words");
    const problem = el("p", "problem warn");
    label.setAttribute("for", "words-" + n);
    field.setAttribute("id", "words-" + n);
    field.setAttribute("rows", "2");
    field.setAttribute("dir", "auto");
    field.setAttribute("autocomplete", "off");
    field.setAttribute("aria-describedby", "problem-" + n);
    problem.setAttribute("id", "problem-" + n);
    field.addEventListener("input", () => answered(key, field.value));
    redraw.push(() => {
      const why = Trips.problemOf(data, store, run);
      if (field.value !== store.get(key)) field.value = store.get(key);
      field.setAttribute("aria-invalid", String(Boolean(why)));
      problem.hidden = !why;
      problem.textContent = why && "These words cannot be taken: " + why + ".";
    });
    box.append(label, field, problem);
  }

  function drawEdge(edge, prior, after) {
    const box = el("div", "between");
    if (!edge.forced) box.append(el("p", "ask", Trips.edgeQuestion(data, prior, after)));
    const notes = Trips.edgeNotes(data, edge, after);
    if (notes.length) box.append(listOf("", notes));
    const standing = Trips.standingText(data, edge, after);
    if (!edge.forced && standing) box.append(el("p", "soft", standing));
    const row = el("div", "buttons");
    row.setAttribute("role", "group");
    row.setAttribute("aria-label", "Between " + Trips.runTitle(data, prior) + " and " +
      Trips.runTitle(data, after));
    if (!edge.forced) {
      choices(row, "cut:" + Trips.cutOf(edge), Object.keys(Trips.CUT_WORDS),
        (v) => Trips.CUT_WORDS[v], Trips.standingCut(edge, after));
    }
    box.append(row);
    edges.push([box, edge, prior, after]);
    return box;
  }

  function drawItem(item) {
    if ("run" in item) return drawRun(data.runs[item.run], item.run);
    if ("edge" in item) {
      return drawEdge(data.boundaries[item.edge], data.runs[item.edge], data.runs[item.edge + 1]);
    }
    if ("gap" in item) return el("p", "hidden-runs soft", Trips.hiddenText(item.gap));
    if (item.trip) {
      const group = el("section", "trip-group");
      const head = el("p", "trip-head", Trips.tripHead(data, item));
      group.append(head, ...item.items.map(drawItem));
      return group;
    }
    const box = el("details", "fold");
    const head = el("summary");
    const open = el("span", "fold-open warn");
    head.append(el("span", "", Trips.foldText(data, item)), open);
    box.append(head, ...item.items.map(drawItem));
    redraw.push(() => {
      const text = Trips.openText(Trips.openIn(data, store, item));
      if (open.textContent !== text) open.textContent = text;
      open.hidden = !text;
    });
    folds.push([box, item, false]);
    return box;
  }

  /* Only the names are looked in. A fold with a stretch found in it is opened while the search
     lasts, and is as it was after it. */
  let searching = false;
  function search() {
    const query = $("search").value;
    const on = Boolean(query.trim());
    if (on && !searching) folds.forEach((f) => { f[2] = f[0].open; });
    const found = new Set(data.runs.filter((run) => Trips.matches(data, run, query)));
    for (const [box, run] of cards) box.hidden = on && !found.has(run);
    for (const [box, edge, prior, after] of edges) {
      box.hidden = on && (edge.forced || !(found.has(prior) || found.has(after)));
    }
    for (const f of folds) {
      const inside = Trips.flat(f[1].items).some((i) => "run" in i && found.has(data.runs[i.run]));
      f[0].hidden = on && !inside;
      if (on) f[0].open = inside;
      else if (searching) f[0].open = f[2];
    }
    searching = on;
    $("search-clear").hidden = !on;
    put("found", on ? Trips.foundText(found.size) : "");
  }

  function drawPreview() {
    const p = Trips.preview(data, store);
    const part = (cls, title, texts) => {
      const box = el("div", cls);
      const head = el("p", "name", title);
      head.setAttribute("dir", "auto");
      box.append(head, listOf("", texts));
      return box;
    };
    const nodes = [
      ...p.trips.map((t) => part("trip", t.title, t.rows)),
      ...p.notMade.map((t) => part("not-made", t.title, t.reasons)),
      ...p.leftOut.map((t) => {
        const line = el("p", "left-out", t);
        line.setAttribute("dir", "auto");
        return line;
      }),
    ];
    if (!p.trips.length) nodes.unshift(el("p", "soft", "No trip yet."));
    $("preview").replaceChildren(...nodes);
  }

  function drawAll() {
    redraw.forEach((draw) => draw());
    drawPreview();
    put("counts", Trips.countsText(data, store));
    put("kept", Trips.keptNote(store, before));
    $("kept").className = store.kept() ? "soft" : "warn";
    put("unused", Trips.unusedNote(store.unused()));
    $("unused").hidden = !store.unused();
    if (!$("text").hidden) {
      $("text").value = Trips.problems(data, store).length ? "" : Trips.exportText(data, store);
    }
  }

  function refresh() {
    store.pull();
    drawAll();
  }

  /* The text, and what is said of that text whatever is answered after it was taken. */
  const exported = () => ({
    text: Trips.exportText(data, store),
    note: Trips.exportNote(data, store),
  });

  /* What is shown is what is exported: another tab's answers are drawn before they go out. While
     some words cannot be taken nothing goes out, and this says which. */
  function ready() {
    refresh();
    const list = Trips.problems(data, store);
    if (!list.length) return exported();
    put("said", Trips.refusal(list));
    return null;
  }

  const say = (text, note) => put("said", text + " " + note);

  function download() {
    const out = ready();
    if (!out) return;
    const url = URL.createObjectURL(new Blob([out.text], { type: "application/json" }));
    const a = el("a");
    a.hidden = true;
    a.setAttribute("href", url);
    a.setAttribute("download", Trips.FILE);
    $("bar").append(a);
    a.click();
    a.remove();
    setTimeout(() => URL.revokeObjectURL(url), 10000); /* some browsers read it after the click */
    say("The file is " + Trips.FILE + ". If none was saved, copy the answers instead.", out.note);
  }

  function showText() {
    const out = ready();
    if (!out) return;
    $("text").hidden = false;
    $("text").value = out.text;
    $("text").focus();
    $("text").select();
    say("Copy the whole text below into a file named " + Trips.FILE + ".", out.note);
  }

  async function copy() {
    const out = ready();
    if (!out) return;
    try {
      await navigator.clipboard.writeText(out.text);
    } catch {
      showText();
      return;
    }
    say("Copied. Paste it into a file named " + Trips.FILE + ".", out.note + (
      exported().text === out.text && !Trips.problems(data, store).length ? "" :
        " It is older than this page: the answers have changed, so copy them again."));
  }

  const stop = Trips.incomplete(data);
  $("incomplete").textContent = stop;
  $("incomplete").hidden = !stop;
  $("meanings").replaceChildren(...lines(Trips.meanings(data)));
  $("legend").textContent = Trips.legend(data);
  $("howmany").textContent = Trips.howMany(data);
  $("about").replaceChildren(...lines(Trips.about(data)));
  $("sources").replaceChildren(...lines(Trips.sources(data)));
  $("left-out").replaceChildren(...lines(Trips.leftOut(data)));
  $("gaps").replaceChildren(...Trips.gapRows(data).map((cells, n) => {
    const row = el("tr");
    row.append(...cells.map((cell, i) => {
      const e = el(n && i ? "td" : "th", "", String(cell));
      if (!n || !i) e.setAttribute("scope", n ? "row" : "col");
      return e;
    }));
    return row;
  }));

  const nodes = Trips.layout(data).map(drawItem);
  $("list").replaceChildren(...nodes);
  if (!nodes.length) $("list").append(el("p", "soft", "Nothing is on this list."));

  /* Every fold opens at once, and closes again. Nothing is answered by it. */
  const SHUT = "Open the folded stretches", OPENED = "Close the folded stretches";
  $("unfold").hidden = !folds.length;
  $("unfold").addEventListener("click", () => {
    const open = $("unfold").textContent !== OPENED;
    folds.forEach((f) => { f[0].open = open; });
    $("unfold").textContent = open ? OPENED : SHUT;
  });
  $("unfold").textContent = SHUT;

  $("search").addEventListener("input", search);
  $("search-clear").addEventListener("click", () => {
    $("search").value = "";
    search();
    $("search").focus();
  });
  $("download").addEventListener("click", download);
  $("copy").addEventListener("click", copy);
  $("show").addEventListener("click", showText);
  window.addEventListener("storage", refresh);
  /* A page the browser kept has seen no event. */
  window.addEventListener("pageshow", () => {
    refresh();
    search(); /* a kept page can have kept what was typed in the search */
  });
  /* Focus scrolls clear of the bar, however tall it is now. */
  if (window.ResizeObserver) {
    new window.ResizeObserver(() => {
      document.documentElement.style.scrollPaddingBottom = $("bar").offsetHeight + "px";
    }).observe($("bar"));
  }

  drawAll();
  search();
  $("start").hidden = true;
})();
</script>
</body>
</html>

"""#
}

# App screen mockups

Mockups of the iPhone, iPad and Duo screens described in `docs/swift-rebuild.md`
section 11. They are a picture of the spec, not the spec: where they differ, section 11
wins, and a change to a screen goes into section 11 first.

- `png/` — every screen, rendered. Start here. Files numbered as on the canvas:
  01–05 first launch signed out, 06–10 signed in and the profile, 11–15 from photos to
  read-back, 16–18 one screen on every device, 19–22 starred, "I was here" and export,
  23–27 tracks, series question, the run, a blocked write.
- `src/` — the HTML of each screen (`*.dc.html`), the shared `brand.css` (the site's
  Atlas tokens from `site/assets/site.css`), `canvas.json` (order, titles, sizes) and the
  two map pictures and the logos in `assets/`. Each file opens in a browser on its own.
- `render.mjs` — re-renders `png/` from `src/` with Playwright:
  `PW_ROOT="$(npm root -g)/" node docs/design/screens/render.mjs docs/design/screens`.

Everything shown is made up: regions are the site's invented Aldmoor, Berrow, Cressing,
Kestrel and Harrowgate, and numbers are placeholders such as `[n]`. The Duo's sizes are
placeholders until it is measured (section 11.7).

The same screens are on a claude.ai design canvas ("Wanderfill screens"), which is easier
to browse and comment on. The files here are the copy that lasts.

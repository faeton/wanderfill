# Most Traveled People (mtp.travel): what the web app talks to

Notes from reading the site's own JavaScript and from read and write requests
in December 2026. Unofficial, like `nomadmania-api.md`: any deploy can change
it. The client is `src/wanderfill/mtp/`, the commands `wanderfill mtp ...`.

## Shape of the site

`mtp.travel` is a Next.js app behind CloudFront. Pages are shells; data comes
from a backend-for-frontend under `/bff/` (the client helper is literally
`"/bff/" + path`). Behind it is a Laravel-style API (`created_at` fields,
`status` letters).

Auth is better-auth (`basePath: /bff/auth`). Only one cookie matters:
`__Secure-better-auth.session_token`. The `csrf_token` cookie the browser also
sends is not needed, and an honest `User-Agent` is accepted. A session lasts
about a week (`expiresAt` in `GET /bff/auth/get-session`). Without the cookie
the user endpoints answer 403. The tool reads it from `MTP_SESSION` (the
environment or a `.env`), and treats it like the NomadMania token.

## The model: checklists of ids, no dates

MTP keeps visits as flat sets of ids per list. No trips, no dates, no
qualities: a place is checked or it is not.

| Read | Auth | Returns |
|---|---|---|
| `GET /bff/auth/get-session` | cookie | session (`userId`, `expiresAt`) and user |
| `GET /bff/userChecklists` | cookie | `{data: {locations, uncountries, tccs, unps, capitalCities, whss, ichs, festivals, trekkings, hotels, bars, restaurants, beaches, divesites, golfcourses}}`, each a list of ids |
| `GET /bff/userChecklists?user_id=N` | cookie | the same for another user |
| `GET /bff/checklists/<list>` | none | the catalogue of one list, `{data: {id: item}}` |
| `GET /bff/user/N`, `/user/N/activity`, `/user/N/scorecard/{locations,uncountries}`, `/users/N/ranks/all` | cookie | profile page data |

`unps` is what the profile calls ISO Regions. Catalogue sizes: `locations`
1500 (MTP Regions), `uncountries` 193, `tccs` 330, `capitalCities` 193,
`whss` 4299.

A `locations` item has `id`, `location_name`, `country_id`/`country_name`,
`region_name`, `lat`/`lng`, `bbox` and `bboxes[]` (rectangles only),
`admin_level`, and the cross-references `tcc_id`, `unp_id`, `is_un`,
`is_tcc`, `is_unp`.

## Writes

From the map component (`toggleLocationVisited`):

```
POST   /bff/userChecklists/locations?id=1,2,3&type=<list>[&as_country=1]   check
DELETE /bff/userChecklists/locations?id=1,2,3&type=<list>                  uncheck
```

No body. A check answers 200 with
`{"data": {"method": "checkIn", "type", "id": [...], "ids": [...], "rank", "visitors", "user": {"ranks": {...}, "scores": {...}}}}`.

Measured, re-checking an id that was already checked:

- the lists and the activity feed did not change;
- the server still counted a check-in: the account's ranks were computed, and
  the region's `visitors` count went up by one. A repeated check is not a pure no-op.

Checking a region also checks, on the server, its UN country, TCC region and
ISO region: regions sent as `locations` grew all four lists, and nothing else was
sent. Only `locations` needs writing to follow a
region.

MTP keeps no visit date anywhere the web app shows or sends: a check-in has
only its own `created_at`, the moment it was sent. The profile's Recent
Activity shows the newest 10 items, so a sync of hundreds shows as its last
ten check-ins and nothing older.

Checked directly, the lists behave differently (measured 2026-12-17):

- `uncountries`: the country alone is checked; no region, TCC or ISO entry
  follows.
- `tccs`: where the TCC entry is itself an MTP region (same id: Gibraltar,
  Macau, Easter Island, the single emirates), the MTP region is checked too,
  and its ISO entry with it. Any other TCC entry answers `checkIn` and is not
  stored.
- `unps`: answers `checkIn` and is not stored unless the entry is also an MTP
  region.

This is the site's design, not a fault: on the map, ticking a TCC or ISO
entry that is not an MTP region does not send it; it opens a picker that says
"Please check in to one of the MTP locations within this region". A World
Heritage site with components opens one that says "Mark the site(s) you've
visited". So TCC and ISO entries are derived from checked MTP regions. A country whose
MTP regions are all unchecked keeps its TCC and ISO entries empty, whatever is
sent; only checking one of its regions fills them. `mtp apply` reads back and
reports such ids as not there.

A first check-in puts a `checkins` item, and sometimes a `milestones` item, on
the public activity feed. A bulk sync is visible to anyone who opens the
profile.

Unchecking a UN country also unchecks every MTP region in it (the site warns
"Will uncheck sublocations"). World Heritage checks cascade into related
sites. So the client never unchecks `uncountries`, `tccs`, `unps` or `whss`,
and plans have no uncheck op at all.

`mtp plan` therefore offers `locations`, `uncountries`, `whss` and
`capitalCities`, and not `tccs` or `unps`.

## Polygons

The map paints regions from one Mapbox vector tileset, `cveley.main-map`
(source id `main-map-tileset-src`), read with the public token in MTP's own
JavaScript. It has tiles from z0 to z10, about 1.2 GB in all, with four layers,
each feature tagged with the checklist id (`id`, or `locid` where `id` is
missing):

| Layer | Features | Notes |
|---|---|---|
| `locations` | 1484 of 1500 | missing: 16 reefs, rocks and enclaves (Rockall, UN HQ, the Order of Malta...) |
| `tccs` | 330 | |
| `uncountries` | 193 | |
| `unps` | 249 | ISO regions |

Tile names are shorter than catalogue names ("Admiralty Islands (Manus)"
against "Admiralty Islands / Manus (Lorengau)"); match by id. Walking down
from z0 and skipping the children of absent tiles costs about 12,000 requests
and 39 MB to z7.

`GET /bff/geocode/nearest?lat=&lng=` returned an empty list for a city
centre, signed in or not. `/bff/geocoding/search` needs a session. Neither is
used: `MtpResolver` reads the tiles instead.

## From NomadMania to MTP

`wanderfill mtp crosswalk` lays every NomadMania region over each of the four
MTP layers at z7. Shares are of the part of the region under the layer's
polygons: NomadMania draws coastal regions with their sea and MTP draws land,
so by whole area Crete is 71% Greece and by land it is 100%. Measuring by
whole area first left 575 regions "split" that were only wet. A NomadMania region whose area is at least 97% inside one MTP region
implies that region: being anywhere in it is being there. A region that
straddles several MTP regions implies none of them: which part was visited is
a question for photos or the owner, never for the largest share. On z7, by land, 1181 of 1381 NomadMania regions are inside one MTP region
(195 split, 5 over no polygon); for UN countries 1348 (7 split), TCC 1341,
ISO 1355.

World Heritage Sites and capitals have no polygons: NomadMania series 22 and 1
are matched to MTP `whss` (sites only, not components) and `capitalCities` by
exact normalised name, and anything else goes to the owner.

## Dates and trips

None, on either MTP surface, as of December 2026:

- The new site (`/bff/`) has no date on a check-in but its own `created_at`.
  Its only dated objects are events (`/bff/users/events`, `type=promise` or
  `tour`: Map the Planet promises and tours) and travel cards (membership
  cards with `valid_from`/`valid_to`).
- The old Angular app still runs at `api.mtp.travel`, with its API at
  `https://api.mtp.travel/api/v2/...` (Bearer token from an email and
  password login; the new site's cookie is not accepted there). Its `trips`
  are TripBuilder itineraries for planning (stops, hotels, bookings), not
  visit history. It also has `POST /v2/users/me/checklists/locations/import`
  with `source=nm_xlsx`: MTP's own importer for a NomadMania Excel export,
  with a `preview=true` mode. It sets regions only, no dates.

## Open questions

- Rate limits, and whether a batch `id=` list has a cap. Writes go one id at a
  time, 1.5 s apart.

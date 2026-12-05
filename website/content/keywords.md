# OurGarage keyword plan

Topics with a clear "track it / remind me" intent, ranked with Semrush data (see below): the
searcher has a recurring task and a reason to want it remembered. One guide per
day. The slug is final once a guide is published; never change it afterwards.

**Ground rules for every guide**

- Answer in the first two sentences, then explain.
- General ranges only. Always say "check your owner's manual for your exact
  interval". No per-make or per-model numbers until we can verify them.
- Name sources in plain language (owner's manual, the tire placard, NHTSA, the
  FTC). Never invent a statistic. If we can't support a number, leave it out.
- 4–8 inline links to related guides (anchor = the target guide's main
  keyword or a natural variant, never a guide competing for the same query),
  a `[[cta]]` marker right after the key answer, and the end CTA (added
  automatically).
- Frontmatter: `meta_title` (≤60 chars, the SERP title), `description`
  (≤155), `tldr` (2–4 bullets), and FAQs from real questions.
- `campaign` only when the slug, minus its "how-often-to-change-" style
  prefix, is over 24 characters: a short code for the App Store links
  (`seo-<code>-m`, `-e`, `-q`). The build fails on a long or shared code.
  Never change it after publishing.
  Until 2026-12-05 every guide CTA used `seo-<full slug>` (both boxes); look
  there in App Analytics for older data.
- Main keyword in the H1 and the first 100 words; at least one question-style
  H2; end with a "The bottom line" section that says what to do, not a recap.
- Banned: unlock, harness, delve, seamless, robust, powerful, cutting-edge,
  game-changer, "let's dive in", "it's important to note", "whether you're
  a…", em dashes. `npm run check` tests all of this on unpublished guides.
- Images only from real photos/screenshots; ideas go in `asset-queue.md`.

Intent: **R** = wants a reminder/interval, **T** = wants to track/log,
**C** = checklist, **S** = sharing/household.

Status: `scheduled YYYY-MM-DD` is set by `npm run schedule`, `draft` is
written but unscheduled, `—` is not written yet.

## Keyword data (Semrush, US, November 2026)

Volumes are Semrush's monthly US estimates; KD is its 0–100 difficulty. Use
them to rank topics, never as facts in a guide. Re-check before relying on a
number more than a few months old.

What the data changed:

- The tool/template guides first targeted long phrases almost nobody types.
  They now target the head form of the same need, with the long phrase kept
  as a secondary keyword (slugs unchanged):

  | Guide | Was | Now targets |
  |---|---|---|
  | printable-car-maintenance-checklist | printable car maintenance checklist (70) | **car maintenance checklist** (110,000, KD 17) |
  | car-maintenance-log-template | car maintenance log template (590) | **vehicle maintenance log** (1,600), car maintenance log (1,300), auto maintenance log (1,000) |
  | best-app-to-track-car-maintenance | best app to track car maintenance (20) | **best car maintenance app** (170, KD 14), car maintenance app (480) |
  | oil-change-reminder-app | oil change reminder app (30) | **oil change reminder** (590, KD 22) |
  | car-maintenance-schedule-by-mileage | car maintenance schedule by mileage (170) | + car maintenance schedule (5,400, KD 52), car maintenance chart (3,600) |

- The interval guides are the traffic base: batteries 27,100 (KD 14),
  tires 22,200, tire rotation 22,200, oil 9,900, brake pads 9,900,
  transmission fluid 8,100, cabin filter 5,400, brakes 4,400, spark plugs and
  alternators 3,600 (KD 4–6), brake fluid and engine air filter 2,900.
- Household/app-intent topics (sharing, multiple cars, teen driver, low
  mileage) have 20 searches or fewer. Keep them for conversion, but don't
  write more pages like them unless the data shows demand.

## Priority queue: next guides (from 2026-12-17)

Ordered by volume and difficulty, with a reminder or tracking angle. Guides
8–14 are published (link table under "Guides 8–14" below).

Future checklist pages (100,000-mile, winter, summer) target their own
qualified query, never plain "car maintenance checklist", and link to
printable-car-maintenance-checklist.

| Order | Target query (US volume, KD) | Slug | Angle / watch out for | Status |
|---|---|---|---|---|
| 31 | how often should a car be serviced (~5,000 across variants, KD 3–15) | how-often-should-a-car-be-serviced | Service types and frequency; links to the schedule hub, must not repeat its chart | scheduled 2026-12-21 |
| 32 | how often should you wash your car (2,400, KD 10; + wax 720) | how-often-to-wash-car | Climate, salt, parking; wax as an H2 | — |
| 33 | how often to get a wheel alignment (880 + 260, KD 10–17) | how-often-wheel-alignment | Signs, after new tires/hits | — |
| 34 | how often should you start your car (880, KD 17) | how-often-to-start-your-car | Absorbs "car sat for months" as an H2 restart checklist | — |
| 35 | car maintenance cost (880, KD 8) | car-maintenance-cost | Only sourced figures (e.g. AAA's published driving-cost study); absorbs "cost tracker" | — |
| 36 | 100000 mile maintenance (590, KD 3) | 100000-mile-maintenance | Checklist; links to every interval guide it mentions | scheduled 2026-12-19 |
| 37 | how to check tire tread depth (480, KD 13) | how-to-check-tire-tread-depth | How-to only; the "when to replace" answer stays in how-long-do-tires-last | — |
| 38 | oil life monitor (390, KD 19) | oil-life-monitor-explained | Link to how-often-to-change-oil, which keeps the interval answer | — |
| 39 | lease car maintenance (1,300, KD 22) | lease-car-maintenance | What the lease requires, keeping records for return | scheduled 2026-12-20 |
| 40 | electric car maintenance (1,600, KD 24) | electric-car-maintenance | Hybrid (880, KD 20) as an H2 | — |
| 41 | car maintenance spreadsheet (210, KD 11) | car-maintenance-spreadsheet-vs-app | Honest trade-offs, template link | scheduled 2026-12-18 |
| 42 | does changing your own oil void warranty (260, KD 33) | diy-maintenance-warranty | FTC source | — |
| 43 | how long can you go without an oil change (1,300, KD 18; + how many miles over oil change 320, KD 9) | how-long-can-you-go-past-an-oil-change | GSC shows ~15 variants landing on how-often-to-change-oil at 50–96; that guide keeps the interval answer and links here | scheduled 2026-12-06 |

Low or no measurable demand (Semrush shows 20 or fewer, or no data): when was
my last oil change, registration renewal reminder, managing a parent's car,
rebuilding lost service records, car storage checklist. Write these only as
H2s or FAQs inside related guides. Dropped: check recalls by VIN (KD 78, owned
by NHTSA and manufacturers). Per-make schedules (Honda, Toyota) have volume
but break the no-per-make-numbers rule.

Spouse queries ("share car maintenance with spouse/partner") are served by
the existing family guide (#7) plus a section in #13, so they don't get a
separate page that would compete with #7.

Comparison guides (#10, #17) must be dated, describe competitors only by what
their current App Store listing says, leave out prices (they vary by region and
change), and state OurGarage's limits as plainly as its strengths.

## Guides 15–30: maintenance-item intervals (scheduled Dec 1–17, 2026; #43 took Dec 6)

One query per guide; variants are H2s or FAQs, never a second page.

| # | Main keyword | Slug | publish_date |
|---|---|---|---|
| 15 | how long do car batteries last | how-long-do-car-batteries-last | 2026-12-01 |
| 16 | how long do brake pads last | how-long-do-brake-pads-last | 2026-12-02 |
| 17 | how long do tires last | how-long-do-tires-last | 2026-12-03 |
| 18 | cabin air filter | how-often-to-change-cabin-air-filter | 2026-12-04 |
| 19 | change spark plugs | how-often-to-change-spark-plugs | 2026-12-05 |
| 20 | transmission fluid | how-often-to-change-transmission-fluid | 2026-12-07 |
| 21 | brake fluid | how-often-to-change-brake-fluid | 2026-12-08 |
| 22 | engine air filter | how-often-to-change-engine-air-filter | 2026-12-09 |
| 23 | how long do brakes last (rotors) | how-long-do-brakes-last | 2026-12-10 |
| 24 | windshield wipers | how-often-to-replace-wiper-blades | 2026-12-11 |
| 25 | coolant / antifreeze | how-often-to-change-coolant | 2026-12-12 |
| 26 | how long do alternators last | how-long-do-alternators-last | 2026-12-13 |
| 27 | differential fluid | how-often-to-change-differential-fluid | 2026-12-14 |
| 28 | serpentine belt / timing belt | serpentine-and-timing-belt-replacement | 2026-12-15 |
| 29 | fuel filter | how-often-to-change-fuel-filter | 2026-12-16 |
| 30 | power steering fluid | how-often-to-change-power-steering-fluid | 2026-12-17 |

Synthetic oil intervals and the oil filter are covered inside how-often-to-change-oil (no separate page).

# Backlog by cluster

### Cluster 1: Oil and fluids

| # | Topic / target query | Slug | Intent | Status |
|---|---|---|---|---|
| 1 | how often to change oil | how-often-to-change-oil | R | scheduled (guide 1) |
| 2 | oil change every 6 months or by mileage (whichever comes first) | oil-change-time-vs-mileage | R | covered by how-often-to-change-oil |
| 3 | how long can you go past an oil change | how-long-can-you-go-past-an-oil-change | R | queue #43. The 20/mo figure was the wrong variant; "without an oil change" has 1,300 (Dec 2026) |
| 4 | severe vs normal maintenance schedule: which one applies to me | severe-vs-normal-maintenance-schedule | R | covered by how-often-to-change-oil (H2) |
| 5 | how often to check engine oil level | how-often-to-check-oil-level | R | covered by how-often-to-change-oil (H2) |
| 6 | how often to change brake fluid | how-often-to-change-brake-fluid | R | scheduled 2026-12-08 |
| 7 | how often to change coolant | how-often-to-change-coolant | R | scheduled 2026-12-12 |
| 8 | how often to change transmission fluid | how-often-to-change-transmission-fluid | R | scheduled 2026-12-07 |
| 9 | oil life monitor vs fixed interval | oil-life-monitor-explained | R | queue #38 |

### Cluster 2: Tires

| # | Topic / target query | Slug | Intent | Status |
|---|---|---|---|---|
| 10 | how often to rotate tires (tire rotation interval) | how-often-to-rotate-tires | R | scheduled (guide 2) |
| 11 | how often to check tire pressure | how-often-to-check-tire-pressure | R | scheduled (guide 4) |
| 12 | how to check tire tread depth (penny test) | how-to-check-tire-tread-depth | C | queue #37 |
| 13 | when to replace tires by age and tread | when-to-replace-tires | R | covered by how-long-do-tires-last (2026-12-03) |
| 14 | how often to get a wheel alignment | how-often-wheel-alignment | R | queue #33 |
| 15 | seasonal tire changeover: when to switch to winter tires | when-to-switch-winter-tires | R | 140/mo, KD 8: later |

### Cluster 3: Schedules and planning

| # | Topic / target query | Slug | Intent | Status |
|---|---|---|---|---|
| 16 | car maintenance schedule by mileage | car-maintenance-schedule-by-mileage | R | scheduled (guide 3) |
| 17 | what is a 30k / 60k / 90k mile service | 30-60-90-mile-service | R | covered by car-maintenance-schedule-by-mileage |
| 18 | 100,000 mile maintenance checklist | 100000-mile-maintenance | C | queue #36 |
| 19 | monthly car maintenance checklist | monthly-car-maintenance-checklist | C | covered by printable-car-maintenance-checklist |
| 20 | car maintenance for low-mileage drivers | low-mileage-car-maintenance | R | scheduled 2026-11-30 |
| 21 | how often to replace engine and cabin air filters | how-often-to-replace-air-filters | R | covered by cabin (2026-12-04) + engine (2026-12-09) air filter guides |
| 22 | how often to replace wiper blades | how-often-to-replace-wiper-blades | R | scheduled 2026-12-11 |
| 23 | how long does a car battery last and when to test it | car-battery-life-and-testing | R | covered by how-long-do-car-batteries-last (2026-12-01) |
| 24 | how often to replace brake pads (and the signs) | when-to-replace-brake-pads | R | covered by how-long-do-brake-pads-last (2026-12-02) |
| 25 | timing belt replacement interval (and how to tell if you have a chain) | timing-belt-replacement-interval | R | covered by serpentine-and-timing-belt-replacement (2026-12-15) |
| 26 | annual car maintenance budget: how to plan for it | car-maintenance-budget | T | merged into queue #35 car-maintenance-cost |

### Cluster 4: Seasons and trips

| # | Topic / target query | Slug | Intent | Status |
|---|---|---|---|---|
| 27 | what to check before a road trip | road-trip-car-checklist | C | scheduled (guide 5) |
| 28 | winter car maintenance checklist | winter-car-maintenance-checklist | C | low demand (50/mo) |
| 29 | summer car maintenance checklist | summer-car-maintenance-checklist | C | — |
| 30 | car maintenance before storing a car | car-storage-checklist | C | no data: H2 in queue #34 |

### Cluster 5: Records and paperwork

| # | Topic / target query | Slug | Intent | Status |
|---|---|---|---|---|
| 31 | how to keep a car service record for resale | car-service-records-for-resale | T | scheduled (guide 6) |
| 32 | does doing your own oil change void the warranty | diy-maintenance-warranty | T | queue #42 |
| 33 | how to track car maintenance costs | track-car-maintenance-costs | T | merged into queue #35 |
| 34 | how to check for open recalls by VIN | check-car-recalls-by-vin | R | dropped (KD 78) |
| 35 | car registration and inspection renewal reminders | registration-inspection-reminders | R | no data: FAQ only |
| 36 | lost service records: how to rebuild a car's maintenance history | rebuild-car-service-history | T | no data: H2 in car-service-records-for-resale later |

### Cluster 6: Household and sharing

| # | Topic / target query | Slug | Intent | Status |
|---|---|---|---|---|
| 37 | sharing car maintenance with family | share-car-maintenance-with-family | S | scheduled (guide 7) |
| 38 | keeping track of maintenance for multiple cars | track-maintenance-multiple-cars | T/S | published |
| 39 | maintaining a teen driver's car: what they should know | teen-driver-car-maintenance | S | published |
| 40 | managing an elderly parent's car maintenance remotely | manage-parents-car-maintenance | S | low demand: section in family guide later |

## Internal-link map

| Guide | Links to |
|---|---|
| how-often-to-change-oil | car-maintenance-schedule-by-mileage, how-often-to-rotate-tires, car-service-records-for-resale |
| how-often-to-rotate-tires | how-often-to-check-tire-pressure, how-often-to-change-oil, car-maintenance-schedule-by-mileage |
| car-maintenance-schedule-by-mileage | how-often-to-change-oil, how-often-to-rotate-tires, car-service-records-for-resale |
| how-often-to-check-tire-pressure | how-often-to-rotate-tires, road-trip-car-checklist |
| road-trip-car-checklist | how-often-to-check-tire-pressure, how-often-to-change-oil, share-car-maintenance-with-family |
| car-service-records-for-resale | car-maintenance-schedule-by-mileage, share-car-maintenance-with-family, how-often-to-change-oil |
| share-car-maintenance-with-family | car-service-records-for-resale, car-maintenance-schedule-by-mileage, road-trip-car-checklist |

Links to a guide that isn't published yet render as plain text and turn into
links automatically on the day that guide goes live.

### Guides 8–14

| Guide | Links to |
|---|---|
| car-maintenance-log-template | car-service-records-for-resale, car-maintenance-schedule-by-mileage, printable-car-maintenance-checklist |
| printable-car-maintenance-checklist | how-often-to-check-tire-pressure, car-maintenance-log-template, road-trip-car-checklist |
| best-app-to-track-car-maintenance | oil-change-reminder-app, car-maintenance-log-template, share-car-maintenance-with-family |
| oil-change-reminder-app | how-often-to-change-oil, best-app-to-track-car-maintenance, low-mileage-car-maintenance |
| track-maintenance-multiple-cars | car-maintenance-log-template, share-car-maintenance-with-family, car-maintenance-schedule-by-mileage |
| teen-driver-car-maintenance | how-often-to-check-tire-pressure, share-car-maintenance-with-family, printable-car-maintenance-checklist |
| low-mileage-car-maintenance | how-often-to-change-oil, oil-change-reminder-app, car-maintenance-schedule-by-mileage |

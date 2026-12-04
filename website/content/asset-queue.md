# Image and asset queue

Guides use only images we own: diagrams drawn by `scripts/make-diagrams.py`
(SVG in `public/guides/`, light and dark), and real app screenshots
(`public/shots/`, regenerated from `screenshots/1206x2622/` by `npm run og`),
always captioned as sample data. No hotlinked, stock or AI images that pretend
to show a real car. Add an image as a `<figure class="fig">` block (screenshots:
`fig fig-shot`) with `alt`, `width`, `height`, `loading="lazy"` and a caption;
`npm run check` fails an `<img>` without alt, width or height.
Exception: a printable's page preview sits right above its download box as
`<figure class="download-preview">` with no caption, since the box below it
says what it is.

## In use

| Image | Guides |
|---|---|
| oil-change-whichever-first.svg | how-often-to-change-oil, low-mileage-car-maintenance |
| tire-rotation-patterns.svg | how-often-to-rotate-tires |
| tire-dot-date-code.svg | how-long-do-tires-last |
| tire-tread-depth.svg | how-long-do-tires-last, road-trip-car-checklist |
| disc-brake-parts.svg | how-long-do-brakes-last, how-long-do-brake-pads-last |
| shots/01_garage.webp | share-car-maintenance-with-family, track-maintenance-multiple-cars, best-app-to-track-car-maintenance |
| shots/02_reminders.webp | oil-change-reminder-app |
| car-maintenance-log-page-1.png (from `npm run pdfs`) | car-maintenance-log-template |
| shots/03_history.webp | car-service-records-for-resale, teen-driver-car-maintenance |

## Wanted: real photos

These need a real photo (taken by us). Store them in `public/guides/<slug>/`.

| Guide | Asset | Suggested alt text |
|---|---|---|
| low-mileage-car-maintenance | Photo: battery maintainer clipped to a battery in a garage | Battery maintainer connected to a car battery on a rarely driven car |
| low-mileage-car-maintenance | App screenshot: oil change reminder set by date only | OurGarage oil change reminder set every 12 months for a low-mileage car |
| how-long-do-car-batteries-last | Photo: date code sticker on a battery case | Date code on a car battery case showing when it was made |
| how-long-do-car-batteries-last | Photo: corroded vs clean battery terminals | White corrosion on car battery terminals next to clean terminals |
| how-long-do-brake-pads-last | Photo: outer brake pad seen through wheel spokes | Checking brake pad thickness through the wheel spokes |
| how-long-do-brake-pads-last | Photo: new pad next to a worn pad | New brake pad next to a worn brake pad with about 3 mm left |
| how-long-do-tires-last | Photo: DOT date code on a sidewall, last four digits visible | DOT code on a tire sidewall showing the week and year it was made |
| how-long-do-tires-last | Photo: penny test in a tread groove | Penny test for tire tread depth with Lincoln's head upside down |
| how-often-to-change-cabin-air-filter | Photo: dirty filter next to a new one | Dirty cabin air filter full of leaves next to a new cabin air filter |
| how-often-to-change-cabin-air-filter | Photo: glovebox lowered with the filter cover open | Cabin air filter housing behind a lowered glovebox |
| how-often-to-change-spark-plugs | Photo: old plugs laid out in cylinder order | Old spark plugs laid out by cylinder to compare their tips |
| how-often-to-change-transmission-fluid | Photo: fresh red ATF next to dark, used fluid on white paper | Fresh red transmission fluid next to dark used transmission fluid |
| how-often-to-change-brake-fluid | Photo: reservoir cap showing the DOT rating | Brake fluid reservoir cap marked with the DOT fluid type |
| how-often-to-change-brake-fluid | Photo: fresh vs old brake fluid in clear cups | Fresh light amber brake fluid next to dark old brake fluid |
| how-often-to-change-engine-air-filter | Photo: filter held up to a light, new vs dirty | Dirty engine air filter held up to the light next to a new one |
| how-long-do-brakes-last | Photo: MIN TH marking on a rotor edge | Minimum thickness marking stamped on a brake rotor |
| how-long-do-brakes-last | Photo: scored rotor with an outer lip | Worn brake rotor with deep grooves and a lip at the outer edge |
| how-often-to-replace-wiper-blades | Photo: cracked wiper rubber edge, close-up | Cracked rubber edge on a worn windshield wiper blade |
| how-often-to-change-coolant | Photo: coolant reservoir MIN and MAX marks | Engine coolant reservoir with MIN and MAX level marks |
| how-long-do-alternators-last | Photo: voltmeter on battery terminals, engine running | Voltmeter reading at the battery to check that the alternator is charging |
| how-often-to-change-differential-fluid | Photo: rear differential with fill and drain plugs | Rear differential housing showing the fill plug and drain plug |
| serpentine-and-timing-belt-replacement | Photo: belt routing diagram label under the hood | Serpentine belt routing diagram on a label under the hood |
| serpentine-and-timing-belt-replacement | Photo: cracked serpentine belt ribs | Cracks across the ribs of a worn serpentine belt |
| how-often-to-change-fuel-filter | Photo: diesel water separator drain valve | Water separator drain on a diesel fuel filter |
| how-often-to-change-power-steering-fluid | Photo: reservoir cap with steering-wheel symbol and HOT/COLD marks | Power steering fluid reservoir with HOT and COLD level marks |

## Fact-check notes (Nov 30 – Dec 16)

Ranges were checked against what currently ranks on Google (Nov 2026). Before
an update, re-check anything marked here.

- Batteries: AAA's climate statement (about 3 years in hot southern climates,
  5+ in cooler northern ones) is attributed to AAA in the text.
- Cabin air filter: range widened from 15,000–30,000 to 12,000–30,000 miles;
  several ranking pages give 12,000–15,000 or once a year.
- Spark plugs: copper range changed to 20,000–30,000 miles to match ranking
  sources.
- Tires: UTQG treadwear grade is described as a relative grade assigned by the
  maker (NHTSA's program), with only a relative comparison (600 vs 300), never
  a mileage.
- car-maintenance-schedule-by-mileage was aligned on 2026-11-29 (air filters
  12,000–30,000, copper plugs 20,000–30,000) and now links every interval guide.
- Engine air filter: range widened to 12,000–30,000 miles, matching the
  cabin filter guide and ranking sources.
- Brake rotors: "30,000 to 70,000 miles" is given as an often-quoted range,
  with minimum thickness as the real limit.
- Fuel filter: "20,000 to 30,000 miles" is given only for older in-line
  filters, as what older manuals often listed.
- Power steering: "40,000 to 80,000 miles" is labeled as a mechanics' rule
  of thumb, not a manufacturer interval.
- Brake fluid: "a yearly test in humid climates" is advice, not a statistic.
- Hedged ranges to re-check on update: alternator 7–10 years and 13.5–14.5 V
  while charging (13.8–14.7 V is also commonly quoted), serpentine belt
  60,000–100,000 miles, timing belt 60,000–105,000 miles, coolant 30,000 miles
  (conventional) and 100,000+ (long-life), differential 30,000–60,000 miles,
  wiper blades six to twelve months.
- No GSC data yet for these pages (all unpublished), so anchors use the target
  guide's main keyword or a natural variant.

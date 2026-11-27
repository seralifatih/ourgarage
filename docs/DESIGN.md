# OurGarage design rules

**Genre: quiet utility.** The app is opened for a few seconds at a time to
answer "is anything due?" and to log a service. It should feel calm, plain and
trustworthy. Nothing competes for attention except the one thing that needs it.

Read this before any UI change. Every value below comes from the code; the file
that holds it is named so it can be checked. If code and this file disagree,
fix one of them in the same change.

## Colour

- **One accent:** teal `#0F9C8E`, the seed of the Material 3 scheme
  (`AppTheme._seedColor` in `lib/core/theme.dart`). Use it through
  `colorScheme.primary` and friends, never as a hard-coded hex.
- **Neutral background:** the scheme's default `surface` / `onSurface` /
  `onSurfaceVariant`. No gradients, no tinted page backgrounds, no brand
  colour fills behind content.
- Secondary text uses `onSurfaceVariant`. Destructive actions use
  `colorScheme.error`.
- Light and dark themes both come from the same seed (`AppTheme.light`,
  `AppTheme.dark`). Never style for one brightness only.

### Status tokens

Reminder state has its own three colour tokens: `StatusTone` and
`StatusColors` in `lib/core/theme.dart`.

| Token | Meaning | Light bg / fg | Dark bg / fg |
| --- | --- | --- | --- |
| `StatusTone.ok` | Up to date | `#D7F2DB` / `#1B5E27` | `#17371F` / `#9FD5A8` |
| `StatusTone.dueSoon` | Due within 30 days or 500 units | `#FFEBC2` / `#6B4E00` | `#4A3609` / `#F5C86B` |
| `StatusTone.overdue` | Overdue, or due within 7 days / 200 units | `#FFDAD6` / `#8C1D18` | `#5C1F1C` / `#FFB4AB` |

Urgency maps to a tone with `statusToneFor`
(`lib/features/reminders/reminder_status_tone.dart`).
Thresholds live in `ReminderStatus` (`reminder_engine.dart`).

Rules:

- Status colours mean status. **Never** use them for decoration, icons,
  illustrations, buttons or brand moments.
- Colour never carries meaning alone: the same state is always spelled out in
  words next to it.
- Only the thing that needs action gets a status colour. Everything else stays
  neutral.

Known drift, to fix when the file is next touched: the reminder rows in
`vehicle_reminders_section.dart` and `vehicle_reminders_list_screen.dart`
colour status text with `colorScheme.error` / `tertiary` instead of the tokens.

## Type

- **One family:** the platform system font (SF Pro on iOS, Roboto on
  Android). No `fontFamily` is set anywhere and none should be added. The
  embedded Roboto in `assets/fonts/` is only for PDF export.
- Use the named styles in `AppTextStyles` (`lib/core/theme.dart`):

| Style | Size / weight | Use |
| --- | --- | --- |
| `metricLarge` | 40 / w700, tabular figures | The one number a screen is about |
| `headline` | 22 / w600, tabular figures | The one line a card leads with |
| `listTitle` | 16 / w600 | Row and card titles |
| `listSubtitle` | 13 / w400 | Secondary lines, units, hints |
| `sectionHeader` | 13 / w600, 0.5 letter spacing | Section labels |

Otherwise fall back to `Theme.of(context).textTheme`. Numbers that change or
line up (odometers, counts) use tabular figures, as `metricLarge` and
`headline` do.

## Icons

- **One set:** Material Icons (`Icons.*`), outlined variants where one exists
  (`Icons.info_outline`, `Icons.delete_outline`, `Icons.error_outline`).
- Cupertino icons are not used. Don't mix sets.
- Icons support a label; they don't replace one. Default size 24, 16–20 inline
  with text.

## Spacing

Fixed scale, `AppSpacing` in `lib/core/theme.dart`:

| Token | Value |
| --- | --- |
| `xs` | 4 |
| `sm` | 8 |
| `md` | 12 |
| `lg` | 16 |
| `xl` | 24 |
| `xxl` | 32 |

- 16 is by far the most common padding (cards, rows, sections), then 12 and
  8. Gaps between related lines `xs`–`sm`, between groups `md`–`xl`.
- Older code still has off-scale values (2, 3, 6, 10, 14, 20). Don't add new
  ones; move a value onto the scale when you touch it.
- Corner radii in use: 12 for sheets and containers, 20 for pill badges (the Premium badge).

## Numbers, dates and money

- **Distance:** grouped thousands with a comma and the vehicle's own unit,
  separated by a space: `128,500 km`, `320 mi`. Use `formatOdometer`
  (`lib/features/vehicles/widgets/odometer_format.dart`) or
  `NumberFormat('#,##0')`. The unit is chosen per vehicle (new vehicles
  default to `mi` for `en_US`, `km` elsewhere); never convert.
  Known drift: `ReminderStatusLabel` prints distances ungrouped
  (`Due in 1340 mi`).
- **Day counts:** `1 day`, `12 days`. At 30 days or more a countdown stops being
  useful; name the month instead: `Due Mar 2027` (`DateFormat('MMM yyyy')`).
- **Dates:** `12 Mar 2026` (`DateFormat('d MMM yyyy')`) in the app and PDF.
  `yyyy-MM-dd` only in CSV and file names.
- **Money:** amount then ISO code, never a symbol: `1,240.5 USD` in the app
  (`NumberFormat('#,##0.##')`), `1,240.50 USD` in the PDF
  (`NumberFormat('#,##0.00')`). With no currency code, the bare amount. Cost
  is optional and premium-only; when there is none, show nothing (not a zero).
- **Status lines** come from one place, `ReminderStatusLabel`, so a rule reads
  the same everywhere: `Overdue by 12 days`, `Due in 340 mi`, `Due now`.

## Words

- **Short.** One line where one line works. Sentence case, no exclamation
  marks, no "Oops".
- **Human.** Write like a friend who knows cars: "How far have you driven?",
  "Odometer may be out of date", "Tap to log it."
- **Name the car.** Use the vehicle's nickname, not "your vehicle":
  "Blue Civic: Oil change due today".
- **Specific.** Say what, which car, and how far or how long: "320 mi to oil
  change", not "Service due".
- Reminder names: built-in ones (`ServiceType.label`) start lower case
  mid-sentence ("320 mi to oil change") and capitalised at the start
  ("Oil change due today"). A custom name is the user's own words: never
  change its case.
- Errors say what happened and what to do next, without blame:
  "Could not open link".

## Layout

- The garage card leads with the most urgent reminder in `headline`, with a
  status dot (`vehicleCardHeadline` in `vehicle_card.dart`). The odometer
  is secondary, small, beside the name. Even when everything is up to date
  the card names the next reminder ("4,800 mi to oil change"); "All up to
  date" is for a vehicle with no active reminders. Headline text takes a status colour only when the reminder needs
  attention; up to date stays neutral, with green on the dot alone.
- One primary action per screen. Destructive actions sit apart and confirm
  first.
- Content width is capped on iPad with `readablePadding`
  (`lib/core/widgets/readable_width.dart`).

# Edge Cases — Content, Absence, Cardinality, Actors

Always load: `feature-mockup` builds to it, `feature-mockup-review` checks against it. A mockup drawn with one typical dataset proves the happy path only; real content is longer, shorter, emptier and stranger.

## Axes

Take the limits from the data model and spec (max length, nullable, enum list), never from taste. A field with no defined limit is a spec gap: hand it off to `/myspec:feature-update`.

- **Length** — 1 character, typical, the model's max, and one unbroken token (URL, email, SKU, German compound). Does each field truncate, wrap, or clamp?
- **Translation** — labels grow ~30% in translation, short ones (≤ 10 characters: buttons, tabs, badges) up to 200–300%. Fixed-width buttons and tabs are the first to break.
- **Absence** — every optional field empty at once: no avatar (initials or placeholder), no description, no price. Show `—` for unknown, `0` for zero; never a blank gap or the literal `null`.
- **Broken relations** — deleted author, archived parent, missing image URL. Render a named fallback ("Deleted user"), not an empty cell.
- **Cardinality** — 0 (the empty state, never a 0-row table), 1 (spacing still right with a single card or row), typical, many. Many means past the container: 40 tags, 300 rows, 12 assignees. Pick overflow per collection: "+N more", scroll, pagination, or "Show all".
- **Plurals** — 0, 1, 2, 5, 22 items. Languages differ (Polish has three forms); never build "item(s)".
- **Numbers and dates** — large (1,234,567 shown as "1.2M" with the exact value on hover), negative, zero, decimals; today, years ago, future, another time zone. One currency and unit format across the feature, symbol position per locale.
- **Characters** — emoji, right-to-left text in a left-to-right row, CJK, diacritics, names without a surname or with one letter.
- **Enum coverage** — every status value appears in some dataset, including rare ones (suspended, pending, expired). Each needs its badge, copy, and allowed actions.
- **Actors** — each spec role; read-only access; first-time user vs a user with years of data.
- **Partial failure and staleness** — one widget fails while the rest load; data edited elsewhere since load; an action finished for some items only.

## Content variants

A data-driven surface (renders records, a list, counts or user content) carries one preview control: `controls: content=typical|extremes|sparse`.

| Variant | Dataset |
|---|---|
| `typical` | The realistic default the mockup already shows |
| `extremes` | Every length at its max, collections past overflow, unicode, large numbers, the rare enum values |
| `sparse` | One record, every optional field empty, broken relations |

Draw records from `seed.json` entries whose `_scenario` starts with `edge-case-` when present; build the rest from the axes above. Across the three datasets, every enum value appears at least once. A surface that renders no data records `content: n/a — {reason}` in its inventory entry instead of the control.

## Review checks

- **Missing control** — data-driven surface without `content=` and without an `n/a` reason → Medium, as a missing empty or error state is.
- **Unrendered enum value** — a value from the model that no dataset shows → Medium.
- **No overflow rule** — a field or collection with no truncate / wrap / clamp / "+N more" decision visible in `extremes` → Medium.
- **Bare truncation** — cut text with no way to see the full value (tooltip, expand, detail link) → Medium.
- **Absent value as blank** — `sparse` shows an empty gap, `null`, `undefined` or `NaN` → Medium.
- **Overflow seen rendered** — horizontal scroll, clipped text, or overlapping elements in the stress pass → High on primary content or a CTA, Medium elsewhere.

Missing control, missing datasets and unrendered enum values are coverage gaps: route them to the handoff list for `/myspec:feature-mockup`, never write the datasets during the review. Overflow and truncation fixes in existing markup are judgement-based fixes.

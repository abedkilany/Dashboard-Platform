# D08/W1 format contract draft v1

Status: worker draft for D08 coordination; not a frozen shared contract. Based on
FormatSpec (schemaVersion plus fields) in D01 contracts 0.2.0. Presentation
formatting never changes the TypedValue, source row, query result, or aggregate.

## Field format

FormatSpec(schemaVersion: 1, fields: {kind, locale, nullDisplay, number?, currency?, date?})

- kind: general, number, currency, percent, date, or text.
- locale: BCP-47 language tag. Initial deterministic symbol profiles: en-US,
  en-GB, de-DE, fr-FR, ar-EG; unknown region falls back to language profile,
  unknown language is rejected. No implicit machine locale.
- nullDisplay: explicit string (default —); NULL never becomes zero/empty.
- number: minimumFractionDigits (0..15), maximumFractionDigits (same or
  greater), grouping boolean, rounding fixed to halfAwayFromZero. Other rounding
  modes and unknown fields reject.
- currency: ISO-4217 code, display: symbol|code; unsupported codes are rejected; valid codes without a curated symbol display the
  code. Mixed currency cells are shown with their individual code; any
  matrix total over mixed codes is rejected until an explicit conversion
  contract exists.
- date: style: short|medium|long|isoDate; date/time values are displayed
  using their supplied civil fields. Conversion to a different time zone is not
  implied by formatting.

Values are matched by tag: integer/decimal for numeric formats, date-time for
date, text for text. Invalid specs or incompatible typed values produce an
explicit format error; they are never silently coerced through binary floating
point. Decimal rounding/grouping is display-only.

Supported locale language profiles are English, German, French and Arabic;
unknown regions use their language default, while unknown languages reject.
Currency codes are checked against an explicit active ISO-4217 allowlist.

## Conditional rules

The table optional conditionalRules extension uses
{schemaVersion: 1, match: first, rules: [...]}. Each rule has a stable id,
columnId, integer priority, one typed operator (equal, notEqual, lessThan,
lessOrEqual, greaterThan, greaterOrEqual, isNull, isNotNull), a tagged
threshold except for null tests, and a style with optional textColor / fillColor
six-digit hex colors. Rules are capped at 64 per column and sorted by priority
then source order. Unsupported types, operators, malformed colors, duplicate
IDs, or excessive rules reject the whole rule set. No HTML, executable
callbacks, downloaded assets, or untrusted style code is accepted. A rule
changes paint only; it cannot change values, filters, totals, or authorization.

This draft deliberately does not define the shared chart/visual registry. W2/W3
and the architect may align field naming before the owner freezes any shared
revision.

# D08/S02 W3 visual and interaction interfaces

Status: W3 source handoff for W02 integration; architect acceptance and runtime
verification remain pending. D09 may consume the intent envelope below, but it
must revalidate current model/filter/query authority before applying it.

## Authorized visual preparation

The engine entry point is `AuthorizedVisualizationAdapter`, implementing the
contracts package's `AuthorizedVisualizationPort`:

```dart
Future<EngineResult<AuthorizedVisualData>> prepareAuthorized(
  VisualSpec spec,
  Stream<QueryResultRef> results,
  OperationContext context,
)
```

The adapter receives the D03 `AuthorizedQueryResultsPort`. It resolves every
reference, checks project/principal/role/model scope and bound authorized
columns, invokes a type-registered pure projector, and revalidates every ref
before publication. An incomplete lease must yield `state: partial`; a complete
lease may yield `partial` when a visual projection applies a documented row or
column cap. The adapter currently accepts exactly one registered
result page per visual; it resolves all supplied refs and then returns
`multipleResultsUnsupported` if more than one is present. Multi-page and
multi-result composition remains pending; no page is silently selected or
combined.

Projectors have the type
`EngineResult<VisualData> Function(VisualSpec, QueryBatch)`. Register exact
visual type keys using `AuthorizedVisualizationAdapter.withAdvancedVisuals`
and its `additionalProjectors` map. W3 advanced projectors are registered by
default. W1/W2 projectors can be added by the later composition owner without
private imports.

The common output envelope is `VisualData(schemaVersion: 1)` with `kind` and
`state`, where `state` is exactly `ready`, `partial`, or `empty` for trusted
output. The W3 advanced envelope contains `chartSchema: 1`, `kind`, `state`,
`partial`, `series`, and `warnings`; `customVisual` appears only for
`custom_declarative`. Partial/continuation data remains `state: partial` and is
visibly warned in the UI. Fixture projections use the distinct `state:
fixture`; they cannot pass the authorized adapter or live view gate.

The app-level `AuthorizedVisualView` is the shared render gate. It requires
`AuthorizedVisualData`, rejects fixture/unknown states, calls
`revalidateResult` for every result reference before paint and every second
while visible, and watches `watchRevocations`. Any revalidation failure,
revocation, or expired operation context blanks the prior visual. Its builder
receives `VisualData` only after that gate succeeds.

## Visual selection intent for D09

```text
FilterIntent(schemaVersion: 1, fields: {
  intent: "visualSelection",
  visualId: string,
  nodeKey: string,
  filters: [{
    columnId: string,
    operator: "equals",
    value: TypedValue
  }]
})
```

The exact field set above is produced by
`VisualSelectionIntent.fromBoundValues` or the decomposition-node adapter.
Each filter value must be a `TypedValue` from a column bound by the same
`VisualSpec`; display strings, calculated doubles, binary values, unknown
roles, duplicate columns, empty filters, more than 64 filters, node keys over
512 characters, text values over 4,096 characters, or decimal strings over
256 characters are rejected. The intent contains no SQL, source identity,
credentials, or authority claim. D09 must reject stale visual/model context,
re-resolve the selected value under current authorization, and apply only
allowed filter operators. Chart V1 points are unchanged and do not currently
carry typed bound values; chart-click selection remains pending a separately
approved point-schema extension.

## W3 scope and evidence

| F-ID | W3 behavior | Evidence / current limit |
|---|---|---|
| F083 | Waterfall deltas and running totals; missing values remain explicit | Existing S01 projector cases retained; S02 adapter tests cover authorization/revocation and partial state. Tests NOT RUN. |
| F084 | Funnel declared stages and values; invalid order rejected | Existing S01 projector and validation cases retained. Tests NOT RUN. |
| F085 | Scatter x/y and explicit null-coordinate omission | Existing S01 projector cases retained. Tests NOT RUN. |
| F086 | Treemap nonnegative weights and zero-total warning | Existing S01 projector cases retained. Tests NOT RUN. |
| F087 | Explicit coordinate maps; unknown/unverified region bindings fail closed | New unknown-region authored case. No Natural Earth artifact was downloaded or registered: this Cloud network policy does not allow the official domain, so artifact SHA/version/license and bounded geometry verification remain BLOCKED. Region geometry stays unavailable; no substitute data or paid API is used. |
| F088 | Decomposition groups use typed framed keys and bound typed filter values | Existing exact-decimal aggregation cases retained; S02 app intent tests reject mismatched bindings. Tests NOT RUN. |
| F089 | Declarative visual data is allowlisted, bounded, and non-executable | Existing positive/negative validator cases retained. Tests NOT RUN. |
| F104 | Tooltips expose only the visual's bound typed values | Existing policy tests retained. App widget tests are NOT RUN; `flutter_test` is absent from the app package and no dependency was added. |

Flutter, Dart, and .NET SDK executables are unavailable in this Cloud instance;
format/analyzer checks are NOT RUN. No tests, builds, app, database, or Actions
were run. The D03 composition root and Natural Earth asset registration remain
outside this worker grant and require later owner/architect integration.

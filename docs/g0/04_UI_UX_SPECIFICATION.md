# G0.4 — UI/UX specification
Design baseline; no runtime UI has been built. Owner workflow is the six stages, KPI-first before table mapping. Windows-first, responsive layout for other targets. Product owner retains final UX approval.

## Shell and style
Professional compact Material-based interface, neutral light/dark themes, consistent 8px spacing grid, 4/8/12/16/24/32 spacing tokens, typography 12/14/16/20/24/32, clear contrast, keyboard focus and status feedback. Dense data grids with stable columns, header alignment, resizing, scroll virtualization, selection and explicit row counts. No SQL in widgets. English and Arabic strings via localization resources; RTL mirrors navigation but numeric tables/expressions maintain sensible direction. Locale and theme persisted. Sidebar on wide screens (Home, Sources, Model, KPIs, Dashboards, Settings); collapsible, never auto-opens on pointer edge; compact navigation on phone. Top bar breadcrumb, project, save/status, refresh, help/settings. No spontaneous reset to Home. Shared dialogs, forms, tables, empty/error/loading states and validation components.

## Six-step setup wizard
Wide: fixed step navigation, central content, right context panel optional; bottom Back / Save & exit / Next. Compact: current step and progress, full-width content, bottom controls; no hidden essential actions. Save progress after explicit validated changes; resume exact step, not reset. Back preserves drafts. Changed source/model invalidates affected bindings with impact summary and confirmation. Buttons show reasons when disabled. No automated approval.

| Step / route | Main layout and actions | Next gate |
|---|---|---|
| 1 / setup/connect | Provider cards, local/network/gateway mode, host/port/database optional, auth/TLS options, credential entry, Connect, capability summary | actual connection success, supported transport; error with actionable safe detail |
| 2 / setup/permissions | Catalog and per-database actual/required/unknown matrix, excess privilege warnings, recheck, safe evidence drawer | report exists; unknown/denied required access blocks affected selection, excess risk flagged according to policy |
| 3 / setup/databases | Searchable multi-select databases, availability badges, source grouping, selected count | at least one permitted database; store stable IDs |
| 4 / setup/kpis | Sector/search catalog and custom measure, selected cards, units/grain, required inputs and definition preview | at least one valid KPI selected, no table mapping required to choose |
| 5 / setup/mapping | KPI status list, table/column suggestions, relationship graph, mapping editor, reference totals, validate/approve actions, missing/drift indicators | each selected KPI explicitly validated and approved, or deselected by owner; no fabricated result |
| 6 / setup/dashboard | Design canvas, visual palette, selected KPI fields, page navigation, property inspector, filters, save/preview | valid layout, bindings, policy and persistence; publication not automatic |

## Supporting screens
| Screen | Controls and behavior |
|---|---|
| Home / Projects | New/open/rename/duplicate/archive with confirmation, recent projects, import template, migration status; no synthetic dashboard on empty project |
| Source manager | Profile list, add/edit/remove, recheck, credential clear, capabilities, connection status; warn/invalidate dependent mappings on change |
| Data explorer | Database/table/view tree, paged preview, typed columns, search, schema refresh, errors; never download full table for preview |
| Transform editor | Step list, typed operator forms, preview, error rows, M editor with syntax diagnostics; apply/undo validated steps, save pipeline |
| Semantic model | Relationship graph with cardinality/direction/active labels, table/column properties, hierarchies, calendar, ambiguity warnings; relation editor and role preview |
| Metric editor | Name, formula, unit, grain, date/filter context, dependencies, syntax/type errors, quick measures; preview with reference data only after valid binding |
| Role/security | Role list, predicates, preview as role, permission report, export policy; explicit active role indicator |
| Mapping workspace | Per-KPI required inputs and candidates, joins/cardinality, missing fields, reference result comparison and approval history |
| Dashboard designer | Wide canvas + left visual/field palette + right property/filter panel; multi-page, drag/resize/snap, keyboard alternative, themes, conditional formatting, duplicate, undo/redo commands, bookmarks and mobile layout; inspector changes only selected visual |
| Dashboard viewer | Responsive visual layout, filter chips and slicers, drill/down/through, tooltips, refresh/stale label, export actions if authorized, no editing controls |
| Refresh/diagnostics | Policies, running jobs, cancel, status, next schedule, last successful time, schema drift, performance durations, redacted exportable logs |
| Settings | Locale/theme, storage/backup, permissions, connection/gateway config, update info, accessibility and about/version |
| Export dialog | PDF/CSV, page/visual/data scope, filters, destination, allowed rows, cancel, completion/error; do not claim success until actual write |

## Wireframe (desktop)
```text
┌──────────────── Project / Breadcrumb ─────── Save  Refresh Settings ┐
│ Sidebar     │ Step 1  2  3  4  5  6                                 │
│ Home        │                                                        │
│ Sources     │ Primary workspace / table / designer    │ Context      │
│ Model       │                                        │ inspector    │
│ KPIs        │                                        │ or evidence  │
│ Dashboards  │                                                        │
│ Settings    │ Status / validation       Back  Save & exit  Next      │
└──────────────────────────────────────────────────────────────────────┘
```
Designer uses canvas with page tabs and properties rather than wizard navigation when editing saved report. Responsive breakpoints proposed: compact <600 logical px, medium 600–1023, wide >=1024; compact sheets instead of fixed inspector. Keyboard shortcuts scoped to focus; Escape dismisses/cancels, Enter confirms only where labeled; visible focus, screen reader semantic labels, minimum touch targets, text scaling, no color-only state. Every async screen: initial/loading/content/empty/error/denied/stale/cancel states. No refresh on minimize/restore unless source/model change requires it; preserve edits and selection. Acceptance includes navigation, persistence, role and failure states, keyboard and responsiveness; actual visual approval after Windows practical trial.

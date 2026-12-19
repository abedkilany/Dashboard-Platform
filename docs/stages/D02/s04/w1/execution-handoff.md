# D02 S04 W1 SQL execution handoff

## Implemented source

The native SQL Server handler now returns bounded pages from the existing version 2 execute envelope. Its accepted relational shape remains a single `scan` with at most one `project`; identifiers are resolved through the live catalog and quoted, and values are tagged scalars. It rejects filters, joins, aggregates, ordering, parameters, and relationship bindings before provider I/O. It does not accept caller SQL.

A first page materializes at most `plan limit + 1` rows subject to the existing 900 KiB response/budget ceiling, then keeps at most the plan limit as a short lived snapshot. Opaque continuation tokens are one use, expire after two minutes, are bound to session generation/plan/schema/table/projection/model scope, and are invalidated on session close or failed live permission checks. Registry capacity is 128 tokens and 16 MiB aggregate buffered JSON; each snapshot is at most 900 KiB. Every page rechecks current catalog fingerprint and SQL Server SELECT permission before releasing rows. The initial snapshot has provider-defined row order because the frozen execute subset has no ORDER BY; later pages preserve the snapshot sequence and do not rerun the source query.

The Dart transport now permits the existing QueryBatch continuation shape while retaining per-page resolver, session generation, and authorization rechecks. The D03 binder must mint a fresh wire request ID for each dispatch, including continuation/retry, and must keep it stable while resolving and comparing the same logical frame around that dispatch. Host dispatcher replay protection rejects reused wire IDs.

Result scalar mapping covers boolean, exact integer, decimal, bounded text, bounded binary, date and datetime. SQL `date` is represented as midnight UTC. SQL `datetime` values without offset are interpreted as UTC; `datetimeoffset` is normalized to UTC. `float`/`real` remain explicitly unsupported because the frozen typed wire scalar grammar has no IEEE floating-point representation. No source SQL writes are available.

## Not implemented / integration limits

The frozen B01/B02 preview path is still scan/project only. This work does not change the wire contract or D03 plan authority. Filters with typed parameters, final null-aware sorting, relational limit semantics, joins requiring current model binding, and aggregates are not executable by this host subset; they fail closed in request parsing. They need an approved expanded provider frame/authority contract before implementation. SQL transaction-level snapshot isolation is not requested: consistency across pages is provided by buffering the initial bounded page set in process memory, not by holding a database transaction open.

The transport remains dependent on the existing injected D03 resolver and W2 session registry; shared bootstrap/HostRegistry/Program files remain reserved. Tests are authored only; no tests, builds, app, database, restore, or Actions were run.

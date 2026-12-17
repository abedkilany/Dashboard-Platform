# D01/S02 W3 — SQL Server PBIDS 0.1 mapping

F137 exports one SQL Server source only. `PbidsExporter.forSqlServer()` is the callable D01 entry point; it registers provider ID `sql-server` and uses PBIDS protocol `tds`.

The document shape is:

```json
{
  "version": "0.1",
  "connections": [
    {
      "details": {
        "protocol": "tds",
        "address": {
          "server": "analytics.example",
          "database": "sales"
        }
      },
      "options": {},
      "mode": "DirectQuery"
    }
  ]
}
```

`database` is omitted when the profile has no selected database. `mode` maps to `Import` or `DirectQuery`. Only `server` and optional `database` are accepted address keys, and both must be strings. The exporter rejects empty values, unsupported providers, multiple sources, arbitrary address keys, non-string values, credential-bearing connection-string attributes, and URL user-info. The model exposes no credential field and the export path never consults the credential vault.

Reference: [Microsoft Power BI Desktop data sources — PBIDS files](https://learn.microsoft.com/en-us/power-bi/connect-data/desktop-data-sources#pbids-files). This implements only the documented SQL Server single-source subset needed by D01; other provider protocols and provider-specific address fields require their owning stage to add and review a mapping. Opening the exported file in Power BI Desktop is deferred to Part B; it was not run as part of S02.

# F087 offline geography provenance

The upstream Natural Earth vector repository tags release v5.1.1 at commit
`9380cca83db5f9aef52d5e762765100745f84b27`. The [dataset version file](https://github.com/nvkelso/natural-earth-vector/blob/9380cca83db5f9aef52d5e762765100745f84b27/110m_cultural/ne_110m_admin_0_countries.VERSION.txt)
also records 5.1.1.

| Evidence | Observed |
| --- | --- |
| [Upstream 1:110m Admin 0 Countries GeoJSON](https://github.com/nvkelso/natural-earth-vector/blob/9380cca83db5f9aef52d5e762765100745f84b27/geojson/ne_110m_admin_0_countries.geojson) | 838,726 bytes, SHA-256 `6866c877d39cba9c357620878839b336d569f8c662d3cfab4cb1dbe2d39c977f` |
| [License at the same commit](https://github.com/nvkelso/natural-earth-vector/blob/9380cca83db5f9aef52d5e762765100745f84b27/LICENSE.md) | Public domain. Permits use, modification, electronic dissemination and commercial use. SHA-256 `2631b5b39b6d1acc56de75235109b5af2dbb4b0ac5a127b6f06185977247fd4b` |
| [Dataset readme at the same commit](https://github.com/nvkelso/natural-earth-vector/blob/9380cca83db5f9aef52d5e762765100745f84b27/110m_cultural/ne_110m_admin_0_countries.README.html) | Uses de facto boundaries. |

The app credits Natural Earth and identifies those boundaries as de facto.
Region inputs use the upstream `ADM0_A3` field, which has 177 unique
identifiers in this release. `ISO_A3` includes repeated placeholders.
Unknown or missing identifiers fail validation. There is no online geocoder.

From the repository root, run
`python3 tools/geography/generate_natural_earth.py UPSTREAM_GEOJSON` to
regenerate the offline geometry. The generator verifies the original GeoJSON
checksum, retains only region IDs and coordinates, and rounds coordinates to
five decimal places. The source contains 148 polygons and 29 multipolygons.
The generated output contains 289 rings.

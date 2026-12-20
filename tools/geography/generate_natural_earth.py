import hashlib
import json
import math
import pathlib
import re
import sys

if len(sys.argv) != 2:
    raise SystemExit('Usage: python3 tools/geography/generate_natural_earth.py UPSTREAM_GEOJSON')
source = pathlib.Path(sys.argv[1]).read_bytes()
if hashlib.sha256(source).hexdigest() != '6866c877d39cba9c357620878839b336d569f8c662d3cfab4cb1dbe2d39c977f':
    raise SystemExit('Unexpected source checksum')
document = json.loads(source)
assert document['type'] == 'FeatureCollection'
regions = {}
for feature in document['features']:
    region = feature['properties']['ADM0_A3']
    assert re.fullmatch('[A-Z0-9]{3}', region) and region not in regions, region
    geometry = feature['geometry']
    kind = geometry['type']
    assert kind in {'Polygon', 'MultiPolygon'}
    polygons = [geometry['coordinates']] if kind == 'Polygon' else geometry['coordinates']
    rings = []
    for polygon in polygons:
        for ring in polygon:
            assert len(ring) >= 4 and ring[0] == ring[-1]
            coordinates = []
            for lon, lat in ring:
                assert math.isfinite(lon) and math.isfinite(lat) and -180 <= lon <= 180 and -90 <= lat <= 90
                coordinates.extend((f'{lon:.5f}'.rstrip('0').rstrip('.'), f'{lat:.5f}'.rstrip('0').rstrip('.')))
            rings.append(' '.join(coordinates))
    regions[region] = rings
assert len(regions) == 177
lines = [
    '// Generated from Natural Earth 5.1.1. See docs/stages/W02/s06/natural-earth.md.',
    '// Each string contains one closed ring of longitude and latitude pairs.',
    'const naturalEarthRegionRings = <String, List<String>>{',
]
for code, rings in sorted(regions.items()):
    lines.append(f"  '{code}': <String>[")
    lines.extend(f"    '{ring}'," for ring in rings)
    lines.append('  ],')
lines.append('};')
pathlib.Path('engines/visualization_engine/lib/src/advanced/natural_earth_region_rings.dart').write_text('\n'.join(lines) + '\n')
print(len(regions), sum(len(rings) for rings in regions.values()))

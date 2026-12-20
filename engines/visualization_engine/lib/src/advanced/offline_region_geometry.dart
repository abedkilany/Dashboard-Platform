import 'natural_earth_region_rings.dart';

/// Natural Earth Admin-0 country geometry at 1:110m.
abstract final class OfflineRegionGeometry {
  static const attribution = 'Made with Natural Earth. De facto boundaries.';

  static bool contains(String region) =>
      naturalEarthRegionRings.containsKey(region);

  static Iterable<String> get regions => naturalEarthRegionRings.keys;

  static Iterable<List<({double longitude, double latitude})>> rings(
    String region,
  ) sync* {
    for (final ring in naturalEarthRegionRings[region] ?? const <String>[]) {
      final coordinates = ring.split(' ');
      yield <({double longitude, double latitude})>[
        for (var index = 0; index < coordinates.length; index += 2)
          (
            longitude: double.parse(coordinates[index]),
            latitude: double.parse(coordinates[index + 1]),
          ),
      ];
    }
  }
}

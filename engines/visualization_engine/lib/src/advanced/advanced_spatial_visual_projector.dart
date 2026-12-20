import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'advanced_basic_visual_projector.dart';
import 'advanced_visual_projection_types.dart';
import 'decimal_amount.dart';
import 'offline_region_geometry.dart';

abstract final class AdvancedSpatialVisualProjector {
  static AdvancedProjectionResult scatter(
    QueryBatch batch,
    Map<String, int> roles,
    List<String> warnings,
  ) {
    final points = <Map<String, Object?>>[];
    for (var i = 0; i < batch.rows.length; i++) {
      final row = batch.rows[i];
      final x = AdvancedBasicVisualProjector.decimal(row[roles['x']!]);
      final y = AdvancedBasicVisualProjector.decimal(row[roles['y']!]);
      if (x == null || y == null) {
        warnings.add(
          'Null scatter coordinate at row ' + i.toString() + ' was omitted.',
        );
        continue;
      }
      final xPlot = AdvancedBasicVisualProjector.plot(x);
      final yPlot = AdvancedBasicVisualProjector.plot(y);
      if (xPlot == null || yPlot == null) {
        return const AdvancedProjectionFailure(
          'limitExceeded',
          'Scatter value is outside finite display range.',
        );
      }
      points.add(<String, Object?>{
        'category': roles.containsKey('series')
            ? AdvancedBasicVisualProjector.display(row[roles['series']!])
            : i.toString(),
        'value': yPlot,
        'displayValue': y.toString(),
        'x': xPlot,
        'xDisplayValue': x.toString(),
        'sourceRow': i,
      });
    }
    return AdvancedProjectionSuccess(points);
  }

  static AdvancedProjectionResult treemap(
    QueryBatch batch,
    Map<String, int> roles,
    List<String> warnings,
  ) {
    final points = <Map<String, Object?>>[];
    var total = DecimalAmount.zero;
    for (var i = 0; i < batch.rows.length; i++) {
      final row = batch.rows[i];
      final weight = AdvancedBasicVisualProjector.decimal(
        row[roles['weight']!],
      );
      if (weight == null) {
        warnings.add('Missing treemap weight at row ' + i.toString() + '.');
        continue;
      }
      if (weight.isNegative) {
        return const AdvancedProjectionFailure(
          'negativeValue',
          'Treemap weights must be nonnegative.',
        );
      }
      final plotted = AdvancedBasicVisualProjector.plot(weight);
      if (plotted == null) {
        return const AdvancedProjectionFailure(
          'limitExceeded',
          'Treemap weight is outside finite display range.',
        );
      }
      total = total + weight;
      points.add(<String, Object?>{
        'category': AdvancedBasicVisualProjector.display(row[roles['label']!]),
        'value': plotted,
        'displayValue': weight.toString(),
        'sourceRow': i,
      });
    }
    points.sort((a, b) {
      final byLabel = (a['category']! as String).compareTo(
        b['category']! as String,
      );
      if (byLabel != 0) return byLabel;
      return (a['sourceRow']! as int).compareTo(b['sourceRow']! as int);
    });
    if (total.isZero) {
      warnings.add('Treemap total is zero; render an explicit empty state.');
      return AdvancedProjectionSuccess(const <Map<String, Object?>>[]);
    }
    if (AdvancedBasicVisualProjector.plot(total) == null) {
      return const AdvancedProjectionFailure(
        'limitExceeded',
        'Treemap total is outside finite display range.',
      );
    }
    return AdvancedProjectionSuccess(points);
  }

  static AdvancedProjectionResult coordinateMap(
    VisualSpec spec,
    QueryBatch batch,
    Map<String, int> roles,
    List<String> warnings,
  ) {
    final mapMode = spec.style.fields['mapMode'];
    if (mapMode != null && mapMode != 'coordinates' && mapMode != 'regions') {
      return const AdvancedProjectionFailure(
        'invalidConfiguration',
        'Map mode must be coordinates or regions.',
      );
    }
    if (mapMode == 'regions' ||
        (mapMode == null && roles.containsKey('region'))) {
      return _regionMap(batch, roles['region']!);
    }
    final points = <Map<String, Object?>>[];
    for (var i = 0; i < batch.rows.length; i++) {
      final row = batch.rows[i];
      final latitude = AdvancedBasicVisualProjector.decimal(
        row[roles['latitude']!],
      );
      final longitude = AdvancedBasicVisualProjector.decimal(
        row[roles['longitude']!],
      );
      if (latitude == null || longitude == null) {
        warnings.add(
          'Missing map coordinate at row ' + i.toString() + ' was omitted.',
        );
        continue;
      }
      final lat = AdvancedBasicVisualProjector.plot(latitude);
      final lon = AdvancedBasicVisualProjector.plot(longitude);
      if (lat == null ||
          lon == null ||
          lat < -90 ||
          lat > 90 ||
          lon < -180 ||
          lon > 180) {
        return const AdvancedProjectionFailure(
          'invalidValue',
          'Coordinate is outside legal latitude/longitude bounds.',
        );
      }
      points.add(<String, Object?>{
        'category': roles.containsKey('region')
            ? AdvancedBasicVisualProjector.display(row[roles['region']!])
            : i.toString(),
        'value': 1,
        'displayValue': 'coordinate',
        'latitude': lat,
        'longitude': lon,
        'sourceRow': i,
      });
    }
    return AdvancedProjectionSuccess(points);
  }

  static AdvancedProjectionResult _regionMap(
    QueryBatch batch,
    int regionIndex,
  ) {
    final points = <Map<String, Object?>>[];
    for (var index = 0; index < batch.rows.length; index++) {
      final value = batch.rows[index][regionIndex];
      if (value is! TextValue || !OfflineRegionGeometry.contains(value.value)) {
        return const AdvancedProjectionFailure(
          'unknownGeography',
          'Region must be a known Natural Earth ADM0_A3 identifier.',
        );
      }
      points.add(<String, Object?>{
        'category': value.value,
        'displayValue': value.value,
        'region': value.value,
        'sourceRow': index,
      });
    }
    return AdvancedProjectionSuccess(points);
  }
}

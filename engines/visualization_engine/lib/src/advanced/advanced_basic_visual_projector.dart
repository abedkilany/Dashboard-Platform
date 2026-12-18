import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'advanced_visual_projection_types.dart';
import 'decimal_amount.dart';

abstract final class AdvancedBasicVisualProjector {
  static AdvancedProjectionResult waterfall(
    QueryBatch batch,
    Map<String, int> roles,
    List<String> warnings,
  ) {
    final points = <Map<String, Object?>>[];
    var running = DecimalAmount.zero;
    for (var i = 0; i < batch.rows.length; i++) {
      final row = batch.rows[i];
      final delta = _decimal(row[roles['delta']!]);
      if (delta == null) {
        warnings.add('Missing delta at row ' + i.toString() + '.');
        points.add(<String, Object?>{
          'category': display(row[roles['category']!]),
          'value': null,
          'displayValue': null,
          'delta': null,
          'runningTotal': running.toString(),
          'missing': true,
          'sourceRow': i,
        });
        continue;
      }
      final plotted = plot(delta);
      if (plotted == null) {
        return const AdvancedProjectionFailure(
          'limitExceeded',
          'Delta is outside finite display range.',
        );
      }
      final previousPlot = plot(running);
      running = running + delta;
      final runningPlot = plot(running);
      if (runningPlot == null) {
        return const AdvancedProjectionFailure(
          'limitExceeded',
          'Running total is outside finite display range.',
        );
      }
      points.add(<String, Object?>{
        'category': display(row[roles['category']!]),
        'value': plotted,
        'displayValue': delta.toString(),
        'delta': delta.toString(),
        'runningTotal': running.toString(),
        'previousTotalProjection': previousPlot,
        'runningTotalProjection': runningPlot,
        'sourceRow': i,
      });
    }
    return AdvancedProjectionSuccess(points);
  }

  static AdvancedProjectionResult funnel(
    VisualSpec spec,
    QueryBatch batch,
    Map<String, int> roles,
    List<String> warnings,
  ) {
    final rawOrder = spec.style.fields['stageOrder'];
    if (rawOrder is! List ||
        rawOrder.isEmpty ||
        rawOrder.any((item) => item is! String)) {
      return const AdvancedProjectionFailure(
        'invalidConfiguration',
        'Funnel requires a declared stageOrder.',
      );
    }
    final order = rawOrder.cast<String>();
    if (order.toSet().length != order.length) {
      return const AdvancedProjectionFailure(
        'invalidConfiguration',
        'Funnel stageOrder must be unique.',
      );
    }
    if (batch.rows.isEmpty)
      return AdvancedProjectionSuccess(const <Map<String, Object?>>[]);
    final values = <String, DecimalAmount>{};
    for (var i = 0; i < batch.rows.length; i++) {
      final row = batch.rows[i];
      final stage = display(row[roles['stage']!]);
      final value = _decimal(row[roles['value']!]);
      if (value == null) {
        warnings.add('Missing funnel value at row ' + i.toString() + '.');
        continue;
      }
      if (value.isNegative) {
        return const AdvancedProjectionFailure(
          'negativeValue',
          'Funnel values must be nonnegative.',
        );
      }
      if (values.containsKey(stage)) {
        return const AdvancedProjectionFailure(
          'invalidConfiguration',
          'Duplicate funnel stage requires a stable distinct key.',
        );
      }
      values[stage] = value;
    }
    if (values.keys.any((stage) => !order.contains(stage)) ||
        order.any((stage) => !values.containsKey(stage))) {
      return const AdvancedProjectionFailure(
        'invalidConfiguration',
        'Observed stages must exactly match declared stageOrder.',
      );
    }
    final points = <Map<String, Object?>>[];
    for (final stage in order) {
      final value = values[stage]!;
      final plotted = plot(value);
      if (plotted == null) {
        return const AdvancedProjectionFailure(
          'limitExceeded',
          'Funnel value is outside finite display range.',
        );
      }
      points.add(<String, Object?>{
        'category': stage,
        'value': plotted,
        'displayValue': value.toString(),
        'sourceRow': null,
      });
    }
    return AdvancedProjectionSuccess(points);
  }

  static String display(TypedValue value) => switch (value) {
    NullValue() => '(blank)',
    BooleanValue(:final value) => value.toString(),
    IntegerValue(:final value) => value.toString(),
    DecimalValue(:final value) => value,
    TextValue(:final value) => value,
    DateTimeValue(:final value) => value.toIso8601String(),
    BinaryValue() => '[binary]',
  };

  static DecimalAmount? decimal(TypedValue value) => _decimal(value);

  static double? plot(DecimalAmount value) {
    final result = value.toFiniteDouble();
    if (result == null || (!value.isZero && result == 0)) return null;
    return result;
  }

  static DecimalAmount? _decimal(TypedValue value) => switch (value) {
    IntegerValue(:final value) => DecimalAmount.parse(value.toString()),
    DecimalValue(:final value) => DecimalAmount.parse(value),
    _ => null,
  };
}

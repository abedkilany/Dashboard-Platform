import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'advanced_operator_specs.dart';
import 'advanced_value_semantics.dart';

final class ResolvedAggregate {
  const ResolvedAggregate(this.spec, this.sourceIndex);
  final GroupAggregateSpec spec;
  final int? sourceIndex;
}

final class GroupAccumulator {
  GroupAccumulator(this.keys, int aggregateCount)
    : counts = List<int>.filled(aggregateCount, 0),
      sums = List<TypedValue?>.filled(aggregateCount, null),
      extrema = List<TypedValue?>.filled(aggregateCount, null);

  final List<TypedValue> keys;
  final List<int> counts;
  final List<TypedValue?> sums;
  final List<TypedValue?> extrema;

  void add(int index, ResolvedAggregate resolved, List<TypedValue> row) {
    final spec = resolved.spec;
    final value = resolved.sourceIndex == null
        ? null
        : row[resolved.sourceIndex!];
    switch (spec.operation) {
      case 'countRows':
      case 'countListItems':
        counts[index]++;
        break;
      case 'countValues':
        if (value != null && value is! NullValue) counts[index]++;
        break;
      case 'sum':
        if (value != null && value is! NullValue) {
          sums[index] = sums[index] == null
              ? value
              : AdvancedValueSemantics.sumValues(<TypedValue>[
                  sums[index]!,
                  value,
                ]);
        }
        break;
      case 'min':
      case 'max':
        if (value != null && value is! NullValue) {
          final current = extrema[index];
          if (current == null ||
              (spec.operation == 'min' &&
                  AdvancedValueSemantics.compareValues(value, current) < 0) ||
              (spec.operation == 'max' &&
                  AdvancedValueSemantics.compareValues(value, current) > 0)) {
            extrema[index] = value;
          }
        }
        break;
    }
  }

  TypedValue result(int index, ResolvedAggregate resolved) =>
      switch (resolved.spec.operation) {
        'countRows' ||
        'countValues' ||
        'countListItems' => IntegerValue(counts[index]),
        'sum' => sums[index] ?? const NullValue(),
        'min' || 'max' => extrema[index] ?? const NullValue(),
        _ => const NullValue(),
      };
}

final class PivotAccumulator {
  PivotAccumulator(this.keys);
  final List<TypedValue> keys;
  final Map<String, List<TypedValue>> cells = <String, List<TypedValue>>{};
}

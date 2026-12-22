import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import '../operator_protocol.dart';

/// Byte accounting and last-use indexes for the bounded local pipeline.
abstract final class TransformPipelineRetention {
  static int estimateBatchBytes(QueryBatch batch) {
    var bytes = 0;
    for (final column in batch.columns) {
      bytes += utf8.encode(column.id).length;
      bytes += utf8.encode(column.name).length;
      bytes += utf8.encode(column.logicalType).length;
    }
    for (final row in batch.rows) {
      for (final value in row) {
        bytes += switch (value) {
          NullValue() => 1,
          BooleanValue() => 1,
          IntegerValue(:final value) => value.toString().length,
          DecimalValue(:final value) => utf8.encode(value).length,
          TextValue(:final value) => utf8.encode(value).length,
          DateTimeValue(:final value) =>
            utf8.encode(value.toUtc().toIso8601String()).length,
          DateOnlyValue(:final value) => utf8.encode(value).length,
          TimeOnlyValue(:final value) => utf8.encode(value).length,
          BinaryValue(:final value) => value.length,
        };
      }
    }
    return bytes;
  }

  static int estimatePageBytes(TransformErrorPage page) {
    var bytes = estimateBatchBytes(page.batch);
    for (final issue in page.issues) {
      bytes += 24 + utf8.encode(issue.columnId).length;
      bytes += utf8.encode(issue.code).length;
    }
    return bytes;
  }

  static Map<String, int> referenceUseCounts(TransformPlan plan) {
    final counts = <String, int>{};
    for (final step in plan.steps) {
      for (final ref in step.inputRefs) {
        final key = '${ref.kind.name}:${ref.id}';
        counts.update(key, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    return counts;
  }
}

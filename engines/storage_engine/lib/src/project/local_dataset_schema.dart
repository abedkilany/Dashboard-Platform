import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'project_local_dataset_store.dart';

/// Records the type of each JSON field using all rows published in one import.
final class LocalDatasetSchema {
  final _types = <String, String?>{};
  bool _truncated = false;

  void addRow(Map<String, Object?> row) {
    if (_truncated) return;
    for (final entry in row.entries) {
      final current = _types[entry.key];
      final next = switch (entry.value) {
        null => null,
        bool() => 'boolean',
        int() => 'integer',
        double() => 'decimal',
        _ => 'text',
      };
      if (current == null || next == null || current == next) {
        _types[entry.key] = current ?? next;
      } else if ((current == 'integer' && next == 'decimal') ||
          (current == 'decimal' && next == 'integer')) {
        _types[entry.key] = 'decimal';
      } else {
        _types[entry.key] = 'text';
      }
      if (_types.length > 4096) {
        _types.clear();
        _truncated = true;
        return;
      }
    }
  }

  String? encode() => _truncated
      ? null
      : jsonEncode({
          for (final entry in _types.entries) entry.key: entry.value ?? 'text',
        });

  static Map<String, String> decode(String source) {
    if (source.length > 8 * 1024 * 1024) {
      throw const LocalDatasetException('schema_invalid');
    }
    final Object? record = jsonDecode(source);
    if (record is! Map<String, Object?> ||
        record.length > 4096 ||
        record.entries.any(
          (entry) =>
              entry.key.isEmpty ||
              entry.key.length > 256 ||
              entry.key.contains('\u0000') ||
              !const {
                'text',
                'decimal',
                'integer',
                'boolean',
              }.contains(entry.value),
        )) {
      throw const LocalDatasetException('schema_invalid');
    }
    return Map<String, String>.unmodifiable(record.cast<String, String>());
  }

  static TypedValue typedValue(String type, Object? value) =>
      switch ((type, value)) {
        (_, null) => const NullValue(),
        ('boolean', final bool flag) => BooleanValue(flag),
        ('integer', final int integer) => IntegerValue(integer),
        ('decimal', final num number) => DecimalValue(_decimalText(number)),
        ('text', final String text) => TextValue(text),
        ('text', final num number) => TextValue(number.toString()),
        ('text', final bool flag) => TextValue(flag.toString()),
        _ => throw const LocalDatasetException('schema_value_mismatch'),
      };

  static String _decimalText(num input) {
    if (!input.isFinite)
      throw const LocalDatasetException('schema_value_mismatch');
    final value = input.toString();
    final parts = value.toLowerCase().split('e');
    if (parts.length == 1) return value;
    final sign = value.startsWith('-') ? '-' : '';
    final magnitude = parts.first.substring(sign.length);
    final decimal = magnitude.indexOf('.');
    final digits = magnitude.replaceAll('.', '');
    final point =
        (decimal < 0 ? magnitude.length : decimal) + int.parse(parts.last);
    if (point <= 0) return '${sign}0.${'0' * -point}$digits';
    if (point >= digits.length)
      return '$sign$digits${'0' * (point - digits.length)}';
    return '$sign${digits.substring(0, point)}.${digits.substring(point)}';
  }
}

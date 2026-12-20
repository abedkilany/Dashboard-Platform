import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Strict, metadata-only JSON codec for Structured Transform Plan V2.
///
/// The wire grammar is intentionally distinct from V1's scalar args/inputRef
/// form. Unknown fields, scalar tags, binary values, duplicate object keys,
/// oversized payloads, forward references and unsupported versions fail
/// closed. Rowsets, credentials and executable code have no representation.
abstract final class TransformPlanV2Codec {
  static const int maxEncodedBytes = maxTransformArgumentBytes;

  static String encode(TransformPlan plan) {
    _requireV2(plan);
    final json = <String, Object?>{
      'schemaVersion': 2,
      'revision': plan.revision,
      'declaredInputs': plan.declaredInputs,
      'steps': <Object?>[
        for (final step in plan.steps)
          <String, Object?>{
            'id': step.id,
            'operator': step.operator,
            'structuredArgs': <String, Object?>{
              for (final entry in step.structuredArgs.entries)
                entry.key: _encodeArgument(entry.value),
            },
            'inputRefs': <Object?>[
              for (final ref in step.inputRefs)
                <String, Object?>{
                  'kind': switch (ref.kind) {
                    TransformInputKind.source => 'source',
                    TransformInputKind.step => 'step',
                  },
                  'id': ref.id,
                },
            ],
          },
      ],
    };
    final encoded = jsonEncode(json);
    _checkEncodedSize(encoded);
    return encoded;
  }

  static TransformPlan decode(String encoded) {
    _checkEncodedSize(encoded);
    final decoded = _StrictJsonParser(encoded).parse();
    return decodeObject(decoded);
  }

  /// Decode an already parsed StoragePort metadata value. Map keys are still
  /// checked exactly; JSON duplicate-key rejection is performed by [decode].
  static TransformPlan decodeObject(Object? value) {
    final root = _object(value, 'plan');
    _keys(root, const {'schemaVersion', 'revision', 'declaredInputs', 'steps'});
    if (_integer(root['schemaVersion'], 'schemaVersion') != 2) {
      throw const TransformProtocolException('plan.unsupportedVersion');
    }
    final revision = _integer(root['revision'], 'revision');
    if (revision < 0) {
      throw const TransformProtocolException('plan.invalidRevision');
    }
    final declaredInputs = _stringList(
      root['declaredInputs'],
      'declaredInputs',
    );
    if (declaredInputs.length > maxTransformInputs ||
        declaredInputs.toSet().length != declaredInputs.length) {
      throw const TransformProtocolException('plan.invalidDeclaredInputs');
    }
    final rawSteps = _list(root['steps'], 'steps');
    if (rawSteps.length > maxTransformSteps) {
      throw const TransformProtocolException('plan.stepLimit');
    }
    final steps = <TransformStep>[];
    for (final raw in rawSteps) {
      final step = _object(raw, 'step');
      _keys(step, const {'id', 'operator', 'structuredArgs', 'inputRefs'});
      final argsObject = _object(step['structuredArgs'], 'structuredArgs');
      if (argsObject.length > maxTransformArgumentFields) {
        throw const TransformProtocolException('plan.argumentLimit');
      }
      final args = <String, TransformArgument>{
        for (final entry in argsObject.entries)
          entry.key: _decodeArgument(entry.value, 1),
      };
      final refs = <TransformInputRef>[];
      for (final rawRef in _list(step['inputRefs'], 'inputRefs')) {
        final ref = _object(rawRef, 'inputRef');
        _keys(ref, const {'kind', 'id'});
        final kind = switch (_string(ref['kind'], 'inputRef.kind')) {
          'source' => TransformInputKind.source,
          'step' => TransformInputKind.step,
          _ => throw const TransformProtocolException('plan.invalidInputKind'),
        };
        refs.add(
          TransformInputRef(kind: kind, id: _string(ref['id'], 'inputRef.id')),
        );
      }
      if (refs.length > maxTransformInputs) {
        throw const TransformProtocolException('plan.inputLimit');
      }
      steps.add(
        TransformStep.structured(
          id: _string(step['id'], 'step.id'),
          operator: _string(step['operator'], 'step.operator'),
          structuredArgs: args,
          inputRefs: refs,
        ),
      );
    }
    try {
      return TransformPlan(
        schemaVersion: 2,
        revision: revision,
        declaredInputs: declaredInputs,
        steps: steps,
      );
    } on ArgumentError {
      throw const TransformProtocolException('plan.invalidStructure');
    }
  }

  static Object? _encodeArgument(TransformArgument argument) =>
      switch (argument) {
        ScalarTransformArgument(:final value) => <String, Object?>{
          'kind': 'scalar',
          'value': _encodeScalar(value),
        },
        ListTransformArgument(:final values) => <String, Object?>{
          'kind': 'list',
          'items': <Object?>[for (final item in values) _encodeArgument(item)],
        },
        RecordTransformArgument(:final fields) => <String, Object?>{
          'kind': 'record',
          'fields': <String, Object?>{
            for (final entry in fields.entries)
              entry.key: _encodeArgument(entry.value),
          },
        },
      };

  static Object _encodeScalar(TypedValue value) => switch (value) {
    NullValue() => <String, Object?>{'kind': 'null'},
    BooleanValue(:final value) => <String, Object?>{
      'kind': 'boolean',
      'value': value,
    },
    IntegerValue(:final value) => <String, Object?>{
      'kind': 'integer',
      'value': value.toString(),
    },
    DecimalValue(:final value) => <String, Object?>{
      'kind': 'decimal',
      'value': value,
    },
    TextValue(:final value) => <String, Object?>{
      'kind': 'text',
      'value': value,
    },
    DateTimeValue(:final value) => <String, Object?>{
      'kind': 'datetime',
      'value': value.toUtc().toIso8601String(),
    },
    DateOnlyValue(:final value) => <String, Object?>{
      'kind': 'date',
      'value': value,
    },
    TimeOnlyValue(:final value) => <String, Object?>{
      'kind': 'time',
      'value': value,
    },
    BinaryValue() => throw const TransformProtocolException(
      'plan.binaryNotSupported',
    ),
  };

  static TransformArgument _decodeArgument(Object? value, int depth) {
    if (depth > maxTransformArgumentDepth) {
      throw const TransformProtocolException('plan.argumentDepthLimit');
    }
    final object = _object(value, 'argument');
    return switch (_string(object['kind'], 'argument.kind')) {
      'scalar' => _decodeScalarArgument(object),
      'list' => _decodeListArgument(object, depth),
      'record' => _decodeRecordArgument(object, depth),
      _ => throw const TransformProtocolException('plan.unknownArgumentKind'),
    };
  }

  static TransformArgument _decodeScalarArgument(Map<String, Object?> value) {
    _keys(value, const {'kind', 'value'});
    final scalar = _object(value['value'], 'scalar');
    final kind = _string(scalar['kind'], 'scalar.kind');
    final decoded = switch (kind) {
      'null' => _decodeNull(scalar),
      'boolean' => _decodeBoolean(scalar),
      'integer' => _decodeInteger(scalar),
      'decimal' => _decodeDecimal(scalar),
      'text' => _decodeText(scalar),
      'datetime' => _decodeDateTime(scalar),
      'date' => _decodeDateOnly(scalar),
      'time' => _decodeTimeOnly(scalar),
      'binary' => throw const TransformProtocolException(
        'plan.binaryNotSupported',
      ),
      _ => throw const TransformProtocolException('plan.unknownScalarKind'),
    };
    return ScalarTransformArgument(decoded);
  }

  static NullValue _decodeNull(Map<String, Object?> value) {
    _keys(value, const {'kind'});
    return const NullValue();
  }

  static BooleanValue _decodeBoolean(Map<String, Object?> value) {
    _keys(value, const {'kind', 'value'});
    final item = value['value'];
    if (item is! bool) {
      throw const TransformProtocolException('plan.invalidBoolean');
    }
    return BooleanValue(item);
  }

  static IntegerValue _decodeInteger(Map<String, Object?> value) {
    _keys(value, const {'kind', 'value'});
    final text = _string(value['value'], 'integer.value');
    if (!RegExp(r'^(0|-?[1-9][0-9]*)$').hasMatch(text)) {
      throw const TransformProtocolException('plan.nonCanonicalInteger');
    }
    final parsed = int.tryParse(text);
    if (parsed == null) {
      throw const TransformProtocolException('plan.integerOutOfRange');
    }
    return IntegerValue(parsed);
  }

  static DecimalValue _decodeDecimal(Map<String, Object?> value) {
    _keys(value, const {'kind', 'value'});
    final text = _string(value['value'], 'decimal.value');
    if (text.length > 512 ||
        !RegExp(r'^-?(0|[1-9][0-9]*)(\.[0-9]+)?$').hasMatch(text)) {
      throw const TransformProtocolException('plan.nonCanonicalDecimal');
    }
    return DecimalValue(text);
  }

  static TextValue _decodeText(Map<String, Object?> value) {
    _keys(value, const {'kind', 'value'});
    return TextValue(_string(value['value'], 'text.value'));
  }

  static DateTimeValue _decodeDateTime(Map<String, Object?> value) {
    _keys(value, const {'kind', 'value'});
    final text = _string(value['value'], 'datetime.value');
    final parsed = DateTime.tryParse(text);
    if (parsed == null || !text.endsWith('Z')) {
      throw const TransformProtocolException('plan.invalidDateTime');
    }
    return DateTimeValue(parsed.toUtc());
  }

  static DateOnlyValue _decodeDateOnly(Map<String, Object?> value) {
    _keys(value, const {'kind', 'value'});
    try {
      return DateOnlyValue(_string(value['value'], 'date.value'));
    } on ArgumentError {
      throw const TransformProtocolException('plan.invalidDate');
    }
  }

  static TimeOnlyValue _decodeTimeOnly(Map<String, Object?> value) {
    _keys(value, const {'kind', 'value'});
    try {
      return TimeOnlyValue(_string(value['value'], 'time.value'));
    } on ArgumentError {
      throw const TransformProtocolException('plan.invalidTime');
    }
  }

  static TransformArgument _decodeListArgument(
    Map<String, Object?> value,
    int depth,
  ) {
    _keys(value, const {'kind', 'items'});
    final items = _list(value['items'], 'list.items');
    if (items.length > maxTransformArgumentFields) {
      throw const TransformProtocolException('plan.argumentLimit');
    }
    return ListTransformArgument(
      items.map((item) => _decodeArgument(item, depth + 1)),
    );
  }

  static TransformArgument _decodeRecordArgument(
    Map<String, Object?> value,
    int depth,
  ) {
    _keys(value, const {'kind', 'fields'});
    final fields = _object(value['fields'], 'record.fields');
    if (fields.length > maxTransformArgumentFields) {
      throw const TransformProtocolException('plan.argumentLimit');
    }
    return RecordTransformArgument(<String, TransformArgument>{
      for (final entry in fields.entries)
        entry.key: _decodeArgument(entry.value, depth + 1),
    });
  }

  static void _requireV2(TransformPlan plan) {
    if (plan.schemaVersion != 2 ||
        plan.steps.any((step) => !step.isStructured)) {
      throw const TransformProtocolException(
        'plan.legacyVersionNotPersistable',
      );
    }
  }

  static void _checkEncodedSize(String value) {
    // UTF-16 code units never undercount the encoded UTF-8 byte length.
    if (value.length > maxEncodedBytes) {
      throw const TransformProtocolException('plan.encodedByteLimit');
    }
    if (utf8.encode(value).length > maxEncodedBytes) {
      throw const TransformProtocolException('plan.encodedByteLimit');
    }
  }

  static Map<String, Object?> _object(Object? value, String field) {
    if (value is! Map<Object?, Object?> ||
        value.keys.any((key) => key is! String)) {
      throw TransformProtocolException('plan.invalidObject:$field');
    }
    return value.cast<String, Object?>();
  }

  static List<Object?> _list(Object? value, String field) {
    if (value is! List<Object?>) {
      throw TransformProtocolException('plan.invalidList:$field');
    }
    return value;
  }

  static List<String> _stringList(Object? value, String field) =>
      _list(value, field).map((item) => _string(item, field)).toList();

  static String _string(Object? value, String field) {
    if (value is! String || value.isEmpty || value.contains('\u0000')) {
      throw TransformProtocolException('plan.invalidString:$field');
    }
    return value;
  }

  static int _integer(Object? value, String field) {
    if (value is! int) {
      throw TransformProtocolException('plan.invalidInteger:$field');
    }
    return value;
  }

  static void _keys(Map<String, Object?> value, Set<String> expected) {
    if (value.keys.toSet().length != value.length ||
        value.keys.any((key) => !expected.contains(key)) ||
        expected.any((key) => !value.containsKey(key))) {
      throw const TransformProtocolException('plan.invalidFields');
    }
  }
}

final class TransformProtocolException implements Exception {
  const TransformProtocolException(this.code);

  final String code;

  @override
  String toString() => 'TransformProtocolException($code)';
}

/// Bounded per-cell error metadata. The batch cell at this coordinate must be
/// a masked NullValue placeholder; the issue is the only error evidence.
final class TransformCellIssue {
  const TransformCellIssue({
    required this.rowIndex,
    required this.columnId,
    required this.code,
  });

  final int rowIndex;
  final ColumnId columnId;
  final String code;
}

/// Stage-local adapter boundary. The record aliases are structural so W1/W2
/// can implement function adapters without importing this engine-private file.
typedef TransformCellIssueRecord = ({
  int rowIndex,
  String columnId,
  String code,
});
typedef TransformErrorPageRecord = ({
  QueryBatch batch,
  List<TransformCellIssueRecord> issues,
});

final class TransformErrorPage {
  TransformErrorPage({
    required this.batch,
    required List<TransformCellIssue> issues,
  }) : issues = List<TransformCellIssue>.unmodifiable(issues) {
    _validate();
  }

  static const int maxPageRows = 1000;
  static const int maxPageBytes = 2 * 1024 * 1024;
  static const int maxIssues = 4096;
  static const Set<String> safeIssueCodes = {
    'conversion.invalid',
    'conversion.overflow',
    'operator.domain',
    'operator.error',
  };

  final QueryBatch batch;
  final List<TransformCellIssue> issues;

  TransformErrorPageRecord toRecord() => (
    batch: batch,
    issues: List<TransformCellIssueRecord>.unmodifiable([
      for (final issue in issues)
        (rowIndex: issue.rowIndex, columnId: issue.columnId, code: issue.code),
    ]),
  );

  factory TransformErrorPage.fromRecord(TransformErrorPageRecord record) =>
      TransformErrorPage(
        batch: record.batch,
        issues: <TransformCellIssue>[
          for (final issue in record.issues)
            TransformCellIssue(
              rowIndex: issue.rowIndex,
              columnId: issue.columnId,
              code: issue.code,
            ),
        ],
      );

  void _validate() {
    if (batch.rows.length > maxPageRows ||
        batch.columns.length > 1024 ||
        issues.length > maxIssues) {
      throw const TransformProtocolException('transform.errorPageLimit');
    }
    final indexes = <String, int>{};
    for (var index = 0; index < batch.columns.length; index++) {
      final column = batch.columns[index];
      if (column.id.isEmpty || indexes.containsKey(column.id)) {
        throw const TransformProtocolException('transform.errorPageColumn');
      }
      indexes[column.id] = index;
    }
    var bytes = 0;
    for (final column in batch.columns) {
      bytes += utf8.encode(column.id).length;
      bytes += utf8.encode(column.name).length;
      bytes += utf8.encode(column.logicalType).length;
      if (bytes > maxPageBytes) {
        throw const TransformProtocolException('transform.errorPageBytes');
      }
    }
    for (final row in batch.rows) {
      if (row.length != batch.columns.length) {
        throw const TransformProtocolException('transform.errorPageRowShape');
      }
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
        if (bytes > maxPageBytes) {
          throw const TransformProtocolException('transform.errorPageBytes');
        }
      }
    }
    final seen = <String>{};
    for (final issue in issues) {
      final columnIndex = indexes[issue.columnId];
      if (issue.rowIndex < 0 ||
          issue.rowIndex >= batch.rows.length ||
          columnIndex == null ||
          !safeIssueCodes.contains(issue.code)) {
        throw const TransformProtocolException('transform.errorPageIssue');
      }
      final coordinate = '${issue.rowIndex}\u0000${issue.columnId}';
      if (!seen.add(coordinate)) {
        throw const TransformProtocolException(
          'transform.errorPageDuplicateIssue',
        );
      }
      if (batch.rows[issue.rowIndex][columnIndex] is! NullValue) {
        throw const TransformProtocolException('transform.errorCellNotMasked');
      }
    }
  }
}

/// Argument shapes frozen for the D04/S02 operator vocabulary. Descriptors
/// constrain dispatch before a W1/W2 implementation receives a step.
enum TransformArgumentShape {
  scalar,
  nullableScalar,
  text,
  integer,
  nullableInteger,
  boolean,
  textList,
  scalarList,
  textRecord,
  predicate,
  sortKeys,
  conversions,
  outputColumn,
  outputColumns,
  aggregates,
  genericRecord,
}

final class TransformOperatorDescriptor {
  TransformOperatorDescriptor({
    required this.id,
    required Map<String, TransformArgumentShape> requiredFields,
    Map<String, TransformArgumentShape> optionalFields = const {},
    required this.minInputs,
    required this.maxInputs,
  }) : requiredFields = Map.unmodifiable(requiredFields),
       optionalFields = Map.unmodifiable(optionalFields);

  final String id;
  final Map<String, TransformArgumentShape> requiredFields;
  final Map<String, TransformArgumentShape> optionalFields;
  final int minInputs;
  final int maxInputs;

  String? validate(TransformStep step) {
    if (!step.isStructured || step.operator != id) {
      return 'plan.operatorVersionMismatch';
    }
    if (step.inputRefs.length < minInputs ||
        step.inputRefs.length > maxInputs) {
      return 'plan.invalidInputCount';
    }
    final args = step.structuredArgs;
    if (requiredFields.keys.any((key) => !args.containsKey(key)) ||
        args.keys.any(
          (key) =>
              !requiredFields.containsKey(key) &&
              !optionalFields.containsKey(key),
        )) {
      return 'plan.invalidOperatorFields';
    }
    for (final entry in args.entries) {
      final shape = requiredFields[entry.key] ?? optionalFields[entry.key];
      if (shape == null || !_matches(entry.value, shape)) {
        return 'plan.invalidOperatorArgument';
      }
    }
    if (id == 'nestedJoin') {
      final kind = _text(args['kind']);
      if (!const {'inner', 'left', 'right', 'full'}.contains(kind)) {
        return 'plan.unsupportedJoinKind';
      }
    }
    return null;
  }

  bool _matches(TransformArgument value, TransformArgumentShape shape) {
    switch (shape) {
      case TransformArgumentShape.scalar:
        return value is ScalarTransformArgument && value.value is! BinaryValue;
      case TransformArgumentShape.nullableScalar:
        return value is ScalarTransformArgument && value.value is! BinaryValue;
      case TransformArgumentShape.text:
        return value is ScalarTransformArgument && value.value is TextValue;
      case TransformArgumentShape.integer:
        return value is ScalarTransformArgument && value.value is IntegerValue;
      case TransformArgumentShape.nullableInteger:
        return value is ScalarTransformArgument &&
            (value.value is IntegerValue || value.value is NullValue);
      case TransformArgumentShape.boolean:
        return value is ScalarTransformArgument && value.value is BooleanValue;
      case TransformArgumentShape.textList:
        return value is ListTransformArgument &&
            value.values.isNotEmpty &&
            value.values.every(
              (item) =>
                  item is ScalarTransformArgument && item.value is TextValue,
            );
      case TransformArgumentShape.scalarList:
        return value is ListTransformArgument &&
            value.values.every(
              (item) =>
                  item is ScalarTransformArgument &&
                  item.value is! BinaryValue,
            );
      case TransformArgumentShape.textRecord:
        return value is RecordTransformArgument &&
            value.fields.isNotEmpty &&
            value.fields.values.every(
              (item) =>
                  item is ScalarTransformArgument && item.value is TextValue,
            );
      case TransformArgumentShape.predicate:
        return _matchesPredicate(value, 0);
      case TransformArgumentShape.sortKeys:
        return _matchesRecordList(value, const {
          'columnId': TransformArgumentShape.text,
          'ascending': TransformArgumentShape.boolean,
          'nullsFirst': TransformArgumentShape.boolean,
        });
      case TransformArgumentShape.conversions:
        return _matchesRecordList(
          value,
          const {
            'columnId': TransformArgumentShape.text,
            'targetType': TransformArgumentShape.text,
          },
          optionalFields: const {
            'precision': TransformArgumentShape.integer,
            'scale': TransformArgumentShape.integer,
          },
        );
      case TransformArgumentShape.outputColumn:
        return _matchesRecord(value, const {
          'id': TransformArgumentShape.text,
          'name': TransformArgumentShape.text,
          'logicalType': TransformArgumentShape.text,
          'nullable': TransformArgumentShape.boolean,
        });
      case TransformArgumentShape.outputColumns:
        return value is ListTransformArgument &&
            value.values.isNotEmpty &&
            value.values.every(
              (item) => _matches(item, TransformArgumentShape.outputColumn),
            );
      case TransformArgumentShape.aggregates:
        return _matchesRecordList(
          value,
          const {
            'output': TransformArgumentShape.outputColumn,
            'operation': TransformArgumentShape.text,
          },
          optionalFields: const {
            'sourceColumnId': TransformArgumentShape.nullableScalar,
          },
        );
      case TransformArgumentShape.genericRecord:
        return value is RecordTransformArgument;
    }
  }

  bool _matchesPredicate(TransformArgument value, int depth) {
    if (depth > maxTransformArgumentDepth ||
        value is! RecordTransformArgument) {
      return false;
    }
    final fields = value.fields;
    final op = _text(fields['op']);
    if (op == 'and' || op == 'or') {
      final args = fields['args'];
      return fields.keys.toSet().containsAll(const {'op', 'args'}) &&
          fields.length == 2 &&
          args is ListTransformArgument &&
          args.values.isNotEmpty &&
          args.values.every((child) => _matchesPredicate(child, depth + 1));
    }
    if (op == 'not') {
      final arg = fields['arg'];
      return fields.length == 2 && _matchesPredicate(arg!, depth + 1);
    }
    if (op == 'isNull' || op == 'isNotNull') {
      return fields.length == 2 &&
          fields.containsKey('columnId') &&
          _matches(fields['columnId']!, TransformArgumentShape.text);
    }
    const scalarOps = {
      'eq',
      'ne',
      'lt',
      'lte',
      'gt',
      'gte',
      'contains',
      'startsWith',
      'endsWith',
    };
    return scalarOps.contains(op) &&
        fields.length == 3 &&
        _matches(fields['columnId']!, TransformArgumentShape.text) &&
        _matches(fields['value']!, TransformArgumentShape.scalar);
  }

  bool _matchesRecordList(
    TransformArgument value,
    Map<String, TransformArgumentShape> required, {
    Map<String, TransformArgumentShape> optionalFields = const {},
  }) =>
      value is ListTransformArgument &&
      value.values.isNotEmpty &&
      value.values.every(
        (item) =>
            _matchesRecord(item, required, optionalFields: optionalFields),
      );

  bool _matchesRecord(
    TransformArgument? value,
    Map<String, TransformArgumentShape> required, {
    Map<String, TransformArgumentShape> optionalFields = const {},
  }) {
    if (value is! RecordTransformArgument) return false;
    final fields = value.fields;
    if (required.keys.any((key) => !fields.containsKey(key)) ||
        fields.keys.any(
          (key) =>
              !required.containsKey(key) && !optionalFields.containsKey(key),
        )) {
      return false;
    }
    return fields.entries.every((entry) {
      final shape = required[entry.key];
      if (shape != null) return _matches(entry.value, shape);
      final optionalShape = optionalFields[entry.key];
      return optionalShape != null && _matches(entry.value, optionalShape);
    });
  }

  static String? _text(TransformArgument? value) =>
      value is ScalarTransformArgument && value.value is TextValue
      ? (value.value as TextValue).value
      : null;
}

/// Catalog of all source-owned W1/W2 operators. Each handler is wired only by
/// the isolated W1/W2 implementations; this catalog never fabricates output.
abstract final class TransformOperatorCatalog {
  static final Map<String, TransformOperatorDescriptor> _byId = {
    for (final descriptor in _descriptors) descriptor.id: descriptor,
  };

  static TransformOperatorDescriptor? forId(String id) => _byId[id];

  static Iterable<TransformOperatorDescriptor> get all => _byId.values;

  static final _descriptors = <TransformOperatorDescriptor>[
    TransformOperatorDescriptor(
      id: 'selectColumns',
      requiredFields: {'columnIds': TransformArgumentShape.textList},
      minInputs: 1,
      maxInputs: 1,
    ),
    TransformOperatorDescriptor(
      id: 'renameColumns',
      requiredFields: {'renames': TransformArgumentShape.textRecord},
      minInputs: 1,
      maxInputs: 1,
    ),
    TransformOperatorDescriptor(
      id: 'filterRows',
      requiredFields: {'predicate': TransformArgumentShape.predicate},
      minInputs: 1,
      maxInputs: 1,
    ),
    TransformOperatorDescriptor(
      id: 'sortRows',
      requiredFields: {'keys': TransformArgumentShape.sortKeys},
      minInputs: 1,
      maxInputs: 1,
    ),
    TransformOperatorDescriptor(
      id: 'replaceNulls',
      requiredFields: {
        'columnIds': TransformArgumentShape.textList,
        'replacement': TransformArgumentShape.scalar,
      },
      minInputs: 1,
      maxInputs: 1,
    ),
    TransformOperatorDescriptor(
      id: 'removeRowsWithNulls',
      requiredFields: {'columnIds': TransformArgumentShape.textList},
      minInputs: 1,
      maxInputs: 1,
    ),
    TransformOperatorDescriptor(
      id: 'convertTypes',
      requiredFields: {'conversions': TransformArgumentShape.conversions},
      minInputs: 1,
      maxInputs: 1,
    ),
    TransformOperatorDescriptor(
      id: 'distinctRows',
      requiredFields: {'keyColumnIds': TransformArgumentShape.textList},
      minInputs: 1,
      maxInputs: 1,
    ),
    TransformOperatorDescriptor(
      id: 'selectRowsWithErrors',
      requiredFields: const {},
      optionalFields: {'columnIds': TransformArgumentShape.textList},
      minInputs: 1,
      maxInputs: 1,
    ),
    TransformOperatorDescriptor(
      id: 'profile',
      requiredFields: {'columnIds': TransformArgumentShape.textList},
      optionalFields: {
        'maxDistinctValues': TransformArgumentShape.integer,
        'maxIssueRecords': TransformArgumentShape.integer,
      },
      minInputs: 1,
      maxInputs: 1,
    ),
    TransformOperatorDescriptor(
      id: 'splitColumn',
      requiredFields: {
        'sourceColumnId': TransformArgumentShape.text,
        'delimiter': TransformArgumentShape.text,
        'outputs': TransformArgumentShape.outputColumns,
        'missingPart': TransformArgumentShape.text,
        'trimWhitespace': TransformArgumentShape.boolean,
        'removeSource': TransformArgumentShape.boolean,
      },
      optionalFields: {
        'remainderOutputIndex': TransformArgumentShape.nullableInteger,
      },
      minInputs: 1,
      maxInputs: 1,
    ),
    TransformOperatorDescriptor(
      id: 'combineColumns',
      requiredFields: {
        'sourceColumnIds': TransformArgumentShape.textList,
        'output': TransformArgumentShape.outputColumn,
        'delimiter': TransformArgumentShape.text,
        'nullPolicy': TransformArgumentShape.text,
        'removeSources': TransformArgumentShape.boolean,
      },
      minInputs: 1,
      maxInputs: 1,
    ),
    TransformOperatorDescriptor(
      id: 'replaceValue',
      requiredFields: {
        'columnId': TransformArgumentShape.text,
        'match': TransformArgumentShape.scalar,
        'replacement': TransformArgumentShape.scalar,
        'textComparison': TransformArgumentShape.text,
      },
      minInputs: 1,
      maxInputs: 1,
    ),
    TransformOperatorDescriptor(
      id: 'group',
      requiredFields: {
        'keyColumnIds': TransformArgumentShape.textList,
        'aggregates': TransformArgumentShape.aggregates,
      },
      optionalFields: {'maxGroups': TransformArgumentShape.integer},
      minInputs: 1,
      maxInputs: 1,
    ),
    TransformOperatorDescriptor(
      id: 'nestedJoin',
      requiredFields: {
        'leftKeyIds': TransformArgumentShape.textList,
        'rightKeyIds': TransformArgumentShape.textList,
        'kind': TransformArgumentShape.text,
        'maxOutputRows': TransformArgumentShape.integer,
        'maxFanoutPerLeftRow': TransformArgumentShape.integer,
        'nullsEqual': TransformArgumentShape.boolean,
        'rightNamePrefix': TransformArgumentShape.text,
      },
      minInputs: 2,
      maxInputs: 2,
    ),
    TransformOperatorDescriptor(
      id: 'append',
      requiredFields: const {},
      minInputs: 2,
      maxInputs: maxTransformInputs,
    ),
    TransformOperatorDescriptor(
      id: 'pivot',
      requiredFields: {
        'keyColumnIds': TransformArgumentShape.textList,
        'pivotColumnId': TransformArgumentShape.text,
        'valueColumnId': TransformArgumentShape.text,
        'maxPivotColumns': TransformArgumentShape.integer,
      },
      optionalFields: {
        'aggregate': TransformArgumentShape.nullableScalar,
        'pivotValues': TransformArgumentShape.scalarList,
      },
      minInputs: 1,
      maxInputs: 1,
    ),
    TransformOperatorDescriptor(
      id: 'unpivot',
      requiredFields: {
        'keyColumnIds': TransformArgumentShape.textList,
        'valueColumnIds': TransformArgumentShape.textList,
        'attributeOutput': TransformArgumentShape.outputColumn,
        'valueOutput': TransformArgumentShape.outputColumn,
        'includeNulls': TransformArgumentShape.boolean,
      },
      minInputs: 1,
      maxInputs: 1,
    ),
  ];
}

/// Bounded JSON parser that preserves duplicate-key detection before maps are
/// constructed. Dart's default JSON decoder silently keeps the last duplicate.
final class _StrictJsonParser {
  _StrictJsonParser(this.source);

  final String source;
  int _offset = 0;
  int _nodes = 0;

  Object? parse() {
    final result = _value(0);
    _space();
    if (_offset != source.length) {
      throw const TransformProtocolException('plan.trailingData');
    }
    return result;
  }

  Object? _value(int depth) {
    _space();
    if (++_nodes > 16384 || depth > 16 || _offset >= source.length) {
      throw const TransformProtocolException('plan.jsonLimit');
    }
    final character = source[_offset];
    if (character == '{') return _object(depth + 1);
    if (character == '[') return _array(depth + 1);
    if (character == '"') return _string();
    if (character == 't') return _literal('true', true);
    if (character == 'f') return _literal('false', false);
    if (character == 'n') return _literal('null', null);
    return _number();
  }

  Map<String, Object?> _object(int depth) {
    _offset++;
    _space();
    final result = <String, Object?>{};
    if (_take('}')) return result;
    while (true) {
      _space();
      if (_offset >= source.length || source[_offset] != '"') {
        throw const TransformProtocolException('plan.invalidObjectKey');
      }
      final key = _string();
      if (result.containsKey(key)) {
        throw const TransformProtocolException('plan.duplicateObjectKey');
      }
      _space();
      if (!_take(':')) {
        throw const TransformProtocolException('plan.invalidObjectColon');
      }
      result[key] = _value(depth);
      _space();
      if (_take('}')) return result;
      if (!_take(',')) {
        throw const TransformProtocolException('plan.invalidObjectSeparator');
      }
    }
  }

  List<Object?> _array(int depth) {
    _offset++;
    _space();
    final result = <Object?>[];
    if (_take(']')) return result;
    while (true) {
      if (result.length >= 4096) {
        throw const TransformProtocolException('plan.jsonCollectionLimit');
      }
      result.add(_value(depth));
      _space();
      if (_take(']')) return result;
      if (!_take(',')) {
        throw const TransformProtocolException('plan.invalidArraySeparator');
      }
    }
  }

  String _string() {
    final start = _offset;
    _offset++;
    var escaped = false;
    while (_offset < source.length) {
      final unit = source.codeUnitAt(_offset++);
      if (escaped) {
        escaped = false;
      } else if (unit == 0x5c) {
        escaped = true;
      } else if (unit == 0x22) {
        try {
          final decoded = jsonDecode(source.substring(start, _offset));
          if (decoded is! String) {
            throw const TransformProtocolException('plan.invalidJsonString');
          }
          return decoded;
        } on FormatException {
          throw const TransformProtocolException('plan.invalidJsonString');
        }
      }
    }
    throw const TransformProtocolException('plan.unterminatedJsonString');
  }

  Object? _number() {
    final remaining = source.substring(_offset);
    final match = RegExp(r'-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?')
        .matchAsPrefix(remaining);
    if (match == null) {
      throw const TransformProtocolException('plan.invalidJsonValue');
    }
    final token = match.group(0)!;
    _offset += token.length;
    if (_offset < source.length && !' \t\r\n,]}'.contains(source[_offset])) {
      throw const TransformProtocolException('plan.invalidJsonNumber');
    }
    final value = jsonDecode(token);
    if (value is! num || !value.isFinite) {
      throw const TransformProtocolException('plan.invalidJsonNumber');
    }
    return value;
  }

  Object? _literal(String literal, Object? value) {
    if (!source.startsWith(literal, _offset)) {
      throw const TransformProtocolException('plan.invalidJsonLiteral');
    }
    _offset += literal.length;
    return value;
  }

  void _space() {
    while (_offset < source.length && ' \t\r\n'.contains(source[_offset])) {
      _offset++;
    }
  }

  bool _take(String character) {
    if (_offset < source.length && source[_offset] == character) {
      _offset++;
      return true;
    }
    return false;
  }
}

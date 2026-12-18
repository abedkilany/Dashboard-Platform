import 'package:dashboard_contracts/dashboard_contracts.dart';

VisualSpec chartVisualSpec({String type = 'line'}) => VisualSpec(
  id: 'chart-1',
  type: type,
  bindings: const <VisualBinding>[],
  format: FormatSpec(schemaVersion: 1, fields: const <String, Object?>{}),
  style: VisualStyle(schemaVersion: 1, fields: const <String, Object?>{}),
  interaction: VisualInteraction(
    schemaVersion: 1,
    fields: const <String, Object?>{},
  ),
  revision: 1,
);

Map<String, Object?> chartVisualPoint({
  required String category,
  required int sourceRow,
  Object? value = 1.0,
  Object? displayValue = '1',
}) => <String, Object?>{
  'category': category,
  'value': value,
  'displayValue': displayValue,
  'sourceRow': sourceRow,
};

Map<String, Object?> chartVisualSeries({
  required String id,
  required String renderKind,
  required List<Object?> points,
  String axis = 'primary',
}) => <String, Object?>{
  'id': id,
  'label': id,
  'renderKind': renderKind,
  'axis': axis,
  'points': points,
};

VisualData chartVisualData({
  String kind = 'line',
  String state = 'ready',
  List<Object?>? series,
  Map<String, Object?>? options,
  List<Object?> warnings = const <Object?>[],
  Map<String, Object?> extra = const <String, Object?>{},
}) =>
    VisualData(
      schemaVersion: 1,
      fields: <String, Object?>{
        'chartSchema': 1,
        'kind': kind,
        'state': state,
        'series': series ?? <Object?>[
          chartVisualSeries(
            id: 'value',
            renderKind: kind,
            points: <Object?>[
              chartVisualPoint(category: 'A', sourceRow: 0),
            ],
          ),
        ],
        'options': options ?? <String, Object?>{
          'primaryRange': null,
          'secondaryRange': null,
          'gaugeMinimum': null,
          'gaugeMaximum': null,
          'gaugeTarget': null,
        },
        'warnings': warnings,
        ...extra,
      },
    );

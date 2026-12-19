import 'package:dashboard_transformation_engine/src/m_language/m_parser.dart';
import 'package:dashboard_transformation_engine/src/m_language/m_transform_plan_compiler.dart';

const leftColumns = {
  'id': 'left-id',
  'label': 'left-label-id',
};
const rightColumns = {
  'rid': 'right-id',
  'value': 'right-value-id',
  'extra': 'right-extra-id',
};
const leftTypes = {'id': 'integer', 'label': 'text'};
const rightTypes = {'rid': 'decimal', 'value': 'text', 'extra': 'text'};

MPlanCompilationResult compileNestedJoinSource(
  String source, {
  Set<String> sourceNames = const {'Left', 'Right'},
}) {
  final parsed = MParser(sourceNames: sourceNames).parse(source);
  if (!parsed.isSuccess) {
    throw StateError('Invalid M source fixture: ${parsed.diagnostics}');
  }
  return MTransformPlanCompiler(
    columnIdsByName: const {},
    sourceColumnIdsByName: const {
      'Left': leftColumns,
      'Right': rightColumns,
      'Unused': {'unused': 'unused-id'},
    },
    sourceLogicalTypesByName: const {
      'Left': leftTypes,
      'Right': rightTypes,
      'Unused': {'unused': 'text'},
    },
  ).compile(parsed.query!, revision: 3);
}


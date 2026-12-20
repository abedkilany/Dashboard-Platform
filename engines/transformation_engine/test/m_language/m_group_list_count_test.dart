import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_transformation_engine/src/m_language/m_parser.dart';
import 'package:dashboard_transformation_engine/src/m_language/m_transform_plan_compiler.dart';
import 'package:dashboard_transformation_engine/src/pipeline/structured_transformation_engine.dart';
import 'package:dashboard_transformation_engine/src/operator_protocol.dart';
import 'package:test/test.dart';

void main() {
  group('M Group List.Count lowering', () {
    test('lowers List.Count to null-inclusive Group item counting', () async {
      final parsed = MParser().parse(
        'let Output = Table.Group(Source, {"team"}, {{"Items", each List.Count([amount]), Int64.Type}}) in Output',
      );
      final compiled = MTransformPlanCompiler(
        columnIdsByName: const {'team': 'team-id', 'amount': 'amount-id'},
      ).compile(parsed.query!, revision: 1);

      expect(compiled.isSuccess, isTrue);
      final aggregate =
          (compiled.plan!.steps.single.structuredArgs['aggregates']!
                      as ListTransformArgument)
                  .values
                  .single
              as RecordTransformArgument;
      expect(
        (aggregate.fields['operation'] as ScalarTransformArgument).value,
        const TextValue('countListItems'),
      );
      expect(
        (aggregate.fields['sourceColumnId'] as ScalarTransformArgument).value,
        const TextValue('amount-id'),
      );

      final input = QueryBatch(
        partial: false,
        columns: const [
          QueryColumn(
            id: 'team-id',
            name: 'team',
            logicalType: 'text',
            nullable: false,
          ),
          QueryColumn(
            id: 'amount-id',
            name: 'amount',
            logicalType: 'text',
            nullable: true,
          ),
        ],
        rows: const [
          [TextValue('A'), NullValue()],
          [TextValue('A'), TextValue('value')],
        ],
      );
      final results = await StructuredTransformationEngine.withDefaultHandlers()
          .evaluateStructured(
            compiled.plan!,
            {'Source': input},
            OperationContext(
              correlationId: 'm-list-count',
              cancellation: CancellationToken(),
              deadline: DateTime.now().toUtc().add(const Duration(minutes: 1)),
              budget: const ExecutionBudget(
                maxRows: 100,
                maxBytes: 4096,
                timeout: Duration(seconds: 10),
                maxConcurrency: 1,
              ),
            ),
          )
          .toList();

      expect(results.single, isA<EngineSuccess<QueryBatch>>());
      final output = (results.single as EngineSuccess<QueryBatch>).value;
      expect(output.rows.single.last, const IntegerValue(2));
    });
  });
}

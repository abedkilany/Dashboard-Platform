import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_visualization_engine/src/interaction/tooltip_access_policy.dart';
import 'package:test/test.dart';

import '../advanced/advanced_visual_fixtures.dart';

void main() {
  test('projects only bound values and preserves typed null', () {
    final spec = visual(
      type: 'scatter',
      bindings: const <VisualBinding>[VisualBinding(role: 'x', columnId: 'x')],
    );
    final input = batch(
      <QueryColumn>[column('x', 'decimal'), column('secret', 'text')],
      const <List<TypedValue>>[
        <TypedValue>[DecimalValue('1.25'), TextValue('private')],
        <TypedValue>[NullValue(), TextValue('private-2')],
      ],
    );
    final first = TooltipAccessPolicy.projectBoundValues(
      spec: spec,
      batch: input,
      rowIndex: 0,
    );
    expect(first.keys, <String>['x']);
    expect(first['x'], isA<DecimalValue>());
    expect(
      TooltipAccessPolicy.projectBoundValues(
        spec: spec,
        batch: input,
        rowIndex: 1,
      )['x'],
      isA<NullValue>(),
    );
    expect(
      TooltipAccessPolicy.projectBoundValues(
        spec: spec,
        batch: input,
        rowIndex: 2,
      ),
      isEmpty,
    );
  });

  test(
    'rejects duplicate columns and missing binding from tooltip projection',
    () {
      final duplicateSpec = visual(
        type: 'scatter',
        bindings: const <VisualBinding>[
          VisualBinding(role: 'x', columnId: 'x'),
        ],
      );
      final duplicate = batch(
        <QueryColumn>[column('x', 'decimal'), column('x', 'text')],
        const <List<TypedValue>>[
          <TypedValue>[DecimalValue('1'), TextValue('hidden')],
        ],
      );
      expect(
        TooltipAccessPolicy.projectBoundValues(
          spec: duplicateSpec,
          batch: duplicate,
          rowIndex: 0,
        ),
        isEmpty,
      );
      final missing = visual(
        type: 'scatter',
        bindings: const <VisualBinding>[
          VisualBinding(role: 'x', columnId: 'missing'),
        ],
      );
      final validBatch = batch(
        <QueryColumn>[column('x', 'decimal')],
        const <List<TypedValue>>[
          <TypedValue>[DecimalValue('1')],
        ],
      );
      expect(
        TooltipAccessPolicy.projectBoundValues(
          spec: missing,
          batch: validBatch,
          rowIndex: 0,
        ),
        isEmpty,
      );
    },
  );
}

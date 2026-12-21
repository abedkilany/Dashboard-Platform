import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_visualization_engine/src/registry/advanced_visual_registry.dart';
import 'package:dashboard_visualization_engine/src/registry/visual_generation_gate.dart';
import 'package:test/test.dart';

import '../advanced/advanced_visual_fixtures.dart';

void main() {
  group('advanced visual registry', () {
    test(
      'rejects unknown version, missing role, duplicate role and invalid type',
      () {
        final columns = <QueryColumn>[
          column('category', 'text'),
          column('value', 'decimal'),
        ];
        final data = batch(columns, const <List<TypedValue>>[]);

        final unknownVersion = visual(
          type: 'waterfall',
          bindings: const <VisualBinding>[
            VisualBinding(role: 'category', columnId: 'category'),
            VisualBinding(role: 'delta', columnId: 'value'),
          ],
        );
        final versioned = VisualSpec(
          id: unknownVersion.id,
          type: unknownVersion.type,
          bindings: unknownVersion.bindings,
          format: unknownVersion.format,
          style: VisualStyle(
            schemaVersion: 99,
            fields: const <String, Object?>{},
          ),
          interaction: unknownVersion.interaction,
          revision: 1,
        );
        expect(
          AdvancedVisualRegistry.validateShape(versioned, data).isValid,
          isFalse,
        );

        final missing = visual(
          type: 'waterfall',
          bindings: const <VisualBinding>[
            VisualBinding(role: 'category', columnId: 'category'),
          ],
        );
        expect(
          AdvancedVisualRegistry.validateShape(missing, data).isValid,
          isFalse,
        );

        final duplicate = visual(
          type: 'waterfall',
          bindings: const <VisualBinding>[
            VisualBinding(role: 'category', columnId: 'category'),
            VisualBinding(role: 'category', columnId: 'category'),
            VisualBinding(role: 'delta', columnId: 'value'),
          ],
        );
        expect(
          AdvancedVisualRegistry.validateShape(duplicate, data).isValid,
          isFalse,
        );

        final unknown = visual(
          type: 'not_registered',
          bindings: const <VisualBinding>[],
        );
        expect(
          AdvancedVisualRegistry.validateShape(unknown, data).isValid,
          isFalse,
        );
      },
    );

    test('checks optional role types, contiguous tree dimensions and positive budget', () {
      final columns = <QueryColumn>[
        column('x', 'integer'),
        column('y', 'decimal'),
        column('series', 'binary'),
        column('root', 'decimal'),
        column('d1', 'text'),
        column('d3', 'text'),
      ];
      final invalidSeries = visual(
        type: 'scatter',
        bindings: const <VisualBinding>[
          VisualBinding(role: 'x', columnId: 'x'),
          VisualBinding(role: 'y', columnId: 'y'),
          VisualBinding(role: 'series', columnId: 'series'),
        ],
      );
      expect(
        AdvancedVisualRegistry.validateShape(
          invalidSeries,
          batch(columns, const <List<TypedValue>>[]),
        ).isValid,
        isFalse,
      );
      final gap = visual(
        type: 'decomposition_tree',
        bindings: const <VisualBinding>[
          VisualBinding(role: 'root_value', columnId: 'root'),
          VisualBinding(role: 'dimension_1', columnId: 'd1'),
          VisualBinding(role: 'dimension_3', columnId: 'd3'),
        ],
      );
      expect(
        AdvancedVisualRegistry.validateShape(
          gap,
          batch(columns, const <List<TypedValue>>[]),
        ).isValid,
        isFalse,
      );
      expect(
        AdvancedVisualRegistry.validateShape(
          invalidSeries,
          batch(columns, const <List<TypedValue>>[]),
          rowBudget: 0,
        ).isValid,
        isFalse,
      );
    });
  });

  group('visual generation gate', () {
    const current = SourceGenerationStamp(
      projectId: 'p1',
      profileId: 'profile1',
      incarnationId: 'inc-1',
      profileRevision: 4,
      sourceId: 'source1',
    );
    test('rejects absent, unknown and stale generation evidence', () {
      const stale = SourceGenerationStamp(
        projectId: 'p1',
        profileId: 'profile1',
        incarnationId: 'inc-1',
        profileRevision: 3,
        sourceId: 'source1',
      );
      const unknown = SourceGenerationStamp(
        projectId: 'p1',
        profileId: 'profile1',
        incarnationId: '',
        profileRevision: 4,
        sourceId: 'source1',
      );
      expect(VisualGenerationGate.matchesCurrent(null, current), isFalse);
      expect(VisualGenerationGate.matchesCurrent(stale, current), isFalse);
      expect(VisualGenerationGate.matchesCurrent(unknown, current), isFalse);
      expect(VisualGenerationGate.matchesCurrent(current, current), isTrue);
      expect(
        VisualGenerationGate.rejectUnverifiedBatch(),
        isA<EngineFailed<VisualData>>(),
      );
    });
  });
}

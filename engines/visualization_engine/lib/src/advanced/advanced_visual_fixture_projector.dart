import 'package:dashboard_contracts/dashboard_contracts.dart';

import '../interaction/tooltip_access_policy.dart';
import '../registry/advanced_visual_registry.dart';
import '../registry/declarative_visual_validator.dart';
import 'advanced_basic_visual_projector.dart';
import 'advanced_spatial_visual_projector.dart';
import 'advanced_visual_projection_types.dart';
import 'decomposition_visual_projector.dart';

/// Fixture projection only. QueryBatch lacks D03 provenance/generation data;
/// this output is marked fixture and must not be displayed as a live result.
abstract final class AdvancedVisualFixtureProjector {
  static const pointBudget = 2000;

  static EngineResult<VisualData> prepare(VisualSpec spec, QueryBatch batch) {
    final validation = AdvancedVisualRegistry.validateShape(spec, batch);
    if (!validation.isValid) return _failure(validation.issues.first);
    if (batch.rows.length > pointBudget) {
      return _error('limitExceeded', 'Point budget exceeded.');
    }
    final index = <String, int>{
      for (var i = 0; i < batch.columns.length; i++) batch.columns[i].id: i,
    };
    final roles = <String, int>{
      for (final binding in spec.bindings)
        binding.role: index[binding.columnId]!,
    };
    final warnings = <String>[];
    Object? customVisual;
    if (batch.partial) warnings.add('Input batch is partial.');
    final AdvancedProjectionResult projected;

    switch (spec.type) {
      case 'waterfall':
        projected = AdvancedBasicVisualProjector.waterfall(
          batch,
          roles,
          warnings,
        );
        break;
      case 'funnel':
        projected = AdvancedBasicVisualProjector.funnel(
          spec,
          batch,
          roles,
          warnings,
        );
        break;
      case 'scatter':
        projected = AdvancedSpatialVisualProjector.scatter(
          batch,
          roles,
          warnings,
        );
        break;
      case 'treemap':
        projected = AdvancedSpatialVisualProjector.treemap(
          batch,
          roles,
          warnings,
        );
        break;
      case 'map':
        projected = AdvancedSpatialVisualProjector.coordinateMap(
          spec,
          batch,
          roles,
          warnings,
        );
        break;
      case 'decomposition_tree':
        projected = DecompositionVisualProjector.project(
          batch,
          roles,
          warnings,
        );
        break;
      case 'custom_declarative':
        final result = DeclarativeVisualValidator.validate(
          spec.style.fields['customVisual'],
          boundRoles: roles.keys.toSet(),
        );
        if (result.isValid) {
          customVisual = spec.style.fields['customVisual'];
          projected = AdvancedProjectionSuccess(const <Map<String, Object?>>[]);
        } else {
          projected = AdvancedProjectionFailure(
            'unsafeCustomVisual',
            result.issues.first.message,
          );
        }
        break;
      default:
        projected = const AdvancedProjectionFailure(
          'unknownVisualType',
          'Unknown visual type.',
        );
    }
    if (projected is AdvancedProjectionFailure) {
      return _error(projected.code, projected.message);
    }
    final projectedPoints = (projected as AdvancedProjectionSuccess).points;
    final points = projectedPoints
        .map((point) {
          final rowIndex = point['sourceRow'];
          if (rowIndex is! int) return point;
          return <String, Object?>{
            ...point,
            'boundValues': TooltipAccessPolicy.projectBoundValues(
              spec: spec,
              batch: batch,
              rowIndex: rowIndex,
            ),
          };
        })
        .toList(growable: false);
    if (points.isEmpty && customVisual == null) {
      warnings.add('No rows are available for this visual.');
    }
    return EngineResult<VisualData>.success(
      VisualData(
        schemaVersion: 1,
        fields: <String, Object?>{
          'chartSchema': 1,
          'kind': spec.type,
          'state': 'fixture',
          'sourceProvenance': 'unverified-query-batch',
          'partial': batch.partial,
          if (customVisual != null) 'customVisual': customVisual,
          'series': <Map<String, Object?>>[
            <String, Object?>{
              'id': spec.id,
              'label': spec.type,
              'renderKind': spec.type,
              'axis': 'primary',
              'points': points,
            },
          ],
          'warnings': List<String>.unmodifiable(warnings),
        },
      ),
    );
  }

  static EngineResult<VisualData> _failure(AdvancedVisualIssue issue) =>
      _error(issue.code.name, issue.message);

  static EngineResult<VisualData> _error(String code, String message) =>
      EngineResult<VisualData>.failure(
        EngineFailure(code: code, message: message),
      );
}

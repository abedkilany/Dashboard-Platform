import 'package:dashboard_contracts/dashboard_contracts.dart';

import '../advanced/advanced_visual_fixture_projector.dart';

typedef VisualDataProjector = EngineResult<VisualData> Function(
  VisualSpec spec,
  QueryBatch authorizedBatch,
);

/// D08 adapter around the D03 result registry. Projectors are pure adapters
/// from an already-authorized bounded batch to the frozen visual DTO.
final class AuthorizedVisualizationAdapter
    implements AuthorizedVisualizationPort {
  AuthorizedVisualizationAdapter({
    required this.resultsPort,
    required Map<String, VisualDataProjector> projectors,
  }) : projectors = Map<String, VisualDataProjector>.unmodifiable(projectors) {
    if (this.projectors.isEmpty ||
        this.projectors.keys.any((type) => type.isEmpty)) {
      throw ArgumentError('At least one named visual projector is required.');
    }
  }

  /// Creates the W3 projectors and accepts W1/W2 projectors by exact visual
  /// type. Shared composition remains responsible for supplying those maps.
  factory AuthorizedVisualizationAdapter.withAdvancedVisuals({
    required AuthorizedQueryResultsPort resultsPort,
    Map<String, VisualDataProjector> additionalProjectors =
        const <String, VisualDataProjector>{},
  }) {
    const advancedTypes = <String>{
      'waterfall',
      'funnel',
      'scatter',
      'treemap',
      'map',
      'decomposition_tree',
      'custom_declarative',
    };
    final projectors = <String, VisualDataProjector>{
      for (final type in advancedTypes)
        type: AdvancedVisualProjector.prepareAuthorizedBatch,
    };
    for (final entry in additionalProjectors.entries) {
      if (projectors.containsKey(entry.key)) {
        throw ArgumentError('A visual projector is already registered.');
      }
      projectors[entry.key] = entry.value;
    }
    return AuthorizedVisualizationAdapter(
      resultsPort: resultsPort,
      projectors: projectors,
    );
  }

  final AuthorizedQueryResultsPort resultsPort;
  final Map<String, VisualDataProjector> projectors;

  @override
  Future<EngineResult<AuthorizedVisualData>> prepareAuthorized(
    VisualSpec spec,
    Stream<QueryResultRef> results,
    OperationContext context,
  ) async {
    final projector = projectors[spec.type];
    if (projector == null) {
      return _failure('unsupportedVisualType', 'No projector is registered.');
    }
    final refs = <QueryResultRef>[];
    try {
      context.checkActive();
      await for (final ref in results) {
        if (refs.length >= 256 ||
            refs.any((existing) => existing.value == ref.value)) {
          return _failure(
            'invalidResultReferences',
            'Visual result references must be unique and bounded.',
          );
        }
        refs.add(ref);
      }
      if (refs.isEmpty) {
        return _failure('missingResult', 'No authorized result was provided.');
      }

      final leases = <QueryResultLease>[];
      for (final ref in refs) {
        context.checkActive();
        final resolved = await resultsPort.resolveCurrentResult(ref, context);
        if (resolved is! EngineSuccess<QueryResultLease>) {
          return _failure(
            'resultNotAuthorized',
            'The current query result could not be authorized.',
          );
        }
        final lease = resolved.value;
        if (lease.ref.value != ref.value ||
            lease.projectId != context.projectId ||
            lease.principalId != context.principalId ||
            lease.roleId != context.roleId ||
            (context.modelRevision != null &&
                lease.modelRevision != context.modelRevision) ||
            !lease.expiresAt.isAfter(DateTime.now().toUtc()) ||
            lease.measuredBytes > 2 * 1024 * 1024 ||
            spec.bindings.any(
              (binding) =>
                  !lease.authorizedColumnIds.contains(binding.columnId),
            )) {
          return _failure(
            'staleOrUnscopedResult',
            'The result is stale or outside the authorized visual scope.',
          );
        }
        leases.add(lease);
      }

      // Resolve every supplied ref; this schema currently publishes one
      // bounded page per visual, so never merge or silently discard pages.
      if (leases.length != 1) {
        return _failure(
          'multipleResultsUnsupported',
          'A visual requires exactly one registered query result.',
        );
      }
      final lease = leases.single;
      final EngineResult<VisualData> projected;
      try {
        projected = projector(spec, lease.batch);
      } catch (_) {
        return _failure(
          'invalidVisualProjection',
          'The visual projector rejected the authorized result shape.',
        );
      }
      if (projected is! EngineSuccess<VisualData>) {
        final failure = (projected as EngineFailed<VisualData>).failure;
        return EngineResult<AuthorizedVisualData>.failure(failure);
      }
      final data = projected.value;
      final state = data.fields['state'];
      final stateIsSupported =
          state == 'ready' || state == 'partial' || state == 'empty';
      if (data.schemaVersion != 1 ||
          data.fields['kind'] != spec.type ||
          !stateIsSupported ||
          (!lease.complete && state != 'partial') ||
          (lease.complete && lease.batch.rows.isEmpty && state != 'empty')) {
        return _failure(
          'invalidVisualProjection',
          'The projector returned an unsupported or incomplete visual DTO.',
        );
      }

      context.checkActive();
      for (final ref in refs) {
        final current = await resultsPort.revalidateResult(ref, context);
        if (current is! EngineSuccess<void>) {
          return _failure(
            'resultRevoked',
            'Query authorization changed before visual publication.',
          );
        }
      }
      if (!lease.expiresAt.isAfter(DateTime.now().toUtc())) {
        return _failure('resultExpired', 'The authorized result has expired.');
      }
      context.checkActive();
      return EngineResult<AuthorizedVisualData>.success(
        AuthorizedVisualData(data: data, results: refs),
      );
    } on OperationCancelled {
      return _failure('cancelled', 'Visual preparation was cancelled.');
    } on OperationDeadlineExceeded {
      return _failure(
        'deadlineExceeded',
        'Visual preparation exceeded its deadline.',
      );
    } catch (_) {
      return _failure(
        'authorizationUnavailable',
        'The current authorized visualization could not be prepared.',
      );
    }
  }

  static EngineResult<AuthorizedVisualData> _failure(
    String code,
    String message,
  ) => EngineResult<AuthorizedVisualData>.failure(
    EngineFailure(code: code, message: message),
  );
}

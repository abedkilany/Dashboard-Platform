import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import '../advanced/advanced_visual_fixture_projector.dart';
import '../charts/chart_visual_projector.dart';
import '../charts/prepared_chart.dart';
import '../interaction/decomposition_tree_intent.dart';
import '../tabular/error_aware_tabular_projectors.dart';
import '../tabular/metric_card_projector.dart';

typedef RegisteredVisualProjector = EngineResult<VisualData> Function(
  VisualSpec spec,
  QueryBatch batch,
);
typedef CurrentVisualSpecResolver = Future<VisualSpec?> Function(
  VisualId visualId,
  OperationContext context,
);
typedef ResolveVisualResultAncestor =
    Future<EngineResult<ResultPageLease>> Function(
      QueryResultRef ref,
      OperationContext context,
    );
typedef RegisteredPageVisualProjector = EngineResult<VisualData> Function(
  VisualSpec spec,
  List<ResultPageLease> pages, {
  required bool allPagesResolved,
});

/// Process-local R2 registry. Result references are re-resolved through D03
/// for every publication and render lease. A registry reference alone never
/// establishes authority.
final class RegisteredVisualRegistry implements RegisteredVisualizationPort {
  RegisteredVisualRegistry({
    required this.resultsPort,
    required this.currentSpecResolver,
    this.resolveAncestor,
    Map<String, RegisteredVisualProjector> projectors =
        const <String, RegisteredVisualProjector>{},
    this.maxRows = 1000,
    this.maxRevalidation = const Duration(milliseconds: 900),
  }) : projectors = Map<String, RegisteredVisualProjector>.unmodifiable({
         ...defaultProjectors,
         ...projectors,
       }) {
    if (maxRows < 1 ||
        maxRows > 1000 ||
        maxRevalidation.inMicroseconds <= 0 ||
        maxRevalidation > const Duration(seconds: 1) ||
        projectors.keys.any((type) => type == 'table' || type == 'matrix')) {
      throw ArgumentError('Invalid visual registry bounds.');
    }
  }

  static const _advancedTypes = <String>{
    'waterfall',
    'funnel',
    'scatter',
    'treemap',
    'map',
    'decomposition_tree',
    'custom_declarative',
  };
  static const _chartTypes = <String>{
    'column',
    'bar',
    'line',
    'area',
    'pie',
    'donut',
    'combo',
    'gauge',
  };

  /// Standard and advanced projector registrations used by the trusted R2
  /// registry. Table and matrix use their separate page-aware registrations.
  static final Map<String, RegisteredVisualProjector> defaultProjectors =
      Map<String, RegisteredVisualProjector>.unmodifiable({
        for (final type in _advancedTypes)
          type: AdvancedVisualProjector.prepareAuthorizedBatch,
        for (final type in _chartTypes) type: ChartVisualProjector.project,
        'card': MetricCardProjector.project,
        'kpi': MetricCardProjector.project,
      });

  static final Map<String, RegisteredPageVisualProjector>
  defaultPageProjectors =
      Map<String, RegisteredPageVisualProjector>.unmodifiable({
        'table': ErrorAwareTabularProjectors.table,
        'matrix': ErrorAwareTabularProjectors.matrix,
      });

  final ErrorAwareQueryResultsPort resultsPort;
  final CurrentVisualSpecResolver currentSpecResolver;
  final ResolveVisualResultAncestor? resolveAncestor;
  final Random _random = Random.secure();
  final Map<String, RegisteredVisualProjector> projectors;
  final int maxRows;
  final Duration maxRevalidation;
  final Map<String, _VisualEntry> _visuals = <String, _VisualEntry>{};
  final Map<String, _SelectionEntry> _selections = <String, _SelectionEntry>{};
  final Map<String, StreamSubscription<QueryResultRevocation>> _watchers =
      <String, StreamSubscription<QueryResultRevocation>>{};

  @override
  Future<EngineResult<RegisteredVisualRef>> prepareRegistered(
    VisualSpec spec,
    Stream<QueryResultRef> results,
    OperationContext context,
  ) async {
    final retained = <QueryResultOwnershipRef>[];
    var ownershipTransferred = false;
    try {
      _checkContext(context);
      spec = _freezeSpec(spec);
      final currentSpec = await currentSpecResolver(
        spec.id,
        context,
      ).timeout(maxRevalidation);
      if (currentSpec == null || !_sameVisualSpec(spec, currentSpec)) {
        return _failure<RegisteredVisualRef>(
          'visualSpecNotCurrent',
          'The supplied visual does not match the current persisted specification.',
        );
      }
      final projector = projectors[spec.type];
      if (projector == null &&
          spec.type != 'table' &&
          spec.type != 'matrix' &&
          !_chartTypes.contains(spec.type)) {
        return _failure<RegisteredVisualRef>(
          'unsupportedVisualType',
          'No registered projector supports this visual type.',
        );
      }

      final refs = <QueryResultRef>[];
      await for (final ref in results.timeout(maxRevalidation)) {
        _checkContext(context);
        if (refs.length >= 256 || refs.any((item) => item.value == ref.value)) {
          return _failure<RegisteredVisualRef>(
            'invalidResultReferences',
            'Visual result references must be unique and bounded.',
          );
        }
        refs.add(ref);
      }
      if (refs.isEmpty) {
        return _failure<RegisteredVisualRef>(
          'missingResult',
          'A registered result is required.',
        );
      }

      final pages = <ResultPageLease>[];
      for (var index = 0; index < refs.length; index++) {
        final resolved = await resultsPort
            .resolveCurrentResultPage(refs[index], context)
            .timeout(maxRevalidation);
        if (resolved is! EngineSuccess<ResultPageLease>) {
          return _failure<RegisteredVisualRef>(
            'resultNotAuthorized',
            'A result page could not be authorized.',
          );
        }
        final page = resolved.value;
        final batch = page.page.maskedBatchForErrorAwareProcessing;
        if (page.ref.value != refs[index].value ||
            !_leaseMatchesContext(page, context) ||
            page.intent != ResultReadIntent.query ||
            !_hasValidLineage(page) ||
            page.schemas.any(
              (schema) =>
                  !context.sourceScope.contains(schema.generation.sourceId),
            ) ||
            (page.page.hasErrors &&
                spec.type != 'table' &&
                spec.type != 'matrix') ||
            batch.rows.length > maxRows ||
            !page.expiresAt.isAfter(DateTime.now().toUtc()) ||
            spec.bindings.any(
              (binding) => !page.authorizedColumnIds.contains(binding.columnId),
            ) ||
            batch.rows.any((row) => row.length != batch.columns.length)) {
          return _failure<RegisteredVisualRef>(
            page.page.hasErrors && spec.type != 'table' && spec.type != 'matrix'
                ? 'errorBearingPageUnsupported'
                : 'staleOrUnscopedResult',
            page.page.hasErrors && spec.type != 'table' && spec.type != 'matrix'
                ? 'Error-bearing pages are not supported by this visual.'
                : 'A result page is stale or outside the visual authorization scope.',
          );
        }
        pages.add(page);
      }
      if (!_validPageSequence(pages)) {
        return _failure<RegisteredVisualRef>(
          'resultPageChainInvalid',
          'Result pages do not form one authorized continuation chain.',
        );
      }
      final lineagePages = await _resolveLineagePages(refs, pages, context);
      if (lineagePages == null) {
        return _failure<RegisteredVisualRef>(
          'resultLineageInvalid',
          'A result parent is missing, stale, out of scope, or cyclic.',
        );
      }
      final page = pages.first;
      final allPagesResolved = _completePageSequence(pages);
      final cleanBatch = _combineCleanPages(pages);
      if (spec.type != 'table' && spec.type != 'matrix' && cleanBatch == null) {
        return _failure<RegisteredVisualRef>(
          'resultPageSetUnsupported',
          'This visual requires a bounded, clean, schema-consistent result page set.',
        );
      }
      final ChartVisualProjection? chartProjection;
      final EngineResult<VisualData> projected;
      if (_chartTypes.contains(spec.type)) {
        try {
          chartProjection = ChartVisualProjector.prepare(spec, cleanBatch!);
          projected = projector!(spec, cleanBatch);
        } on ChartVisualSpecException catch (error) {
          return _failure<RegisteredVisualRef>(error.code, error.message);
        } on ChartDataException catch (error) {
          return _failure<RegisteredVisualRef>(error.code.name, error.message);
        } on ArgumentError {
          return _failure<RegisteredVisualRef>(
            'invalidChartSpec',
            'The chart specification is invalid.',
          );
        }
      } else {
        chartProjection = null;
        final pageProjector = defaultPageProjectors[spec.type];
        projected = pageProjector != null
            ? pageProjector(
                spec,
                List<ResultPageLease>.unmodifiable(pages),
                allPagesResolved: allPagesResolved,
              )
            : projector!(spec, cleanBatch!);
      }
      if (projected is! EngineSuccess<VisualData>) {
        final failure = (projected as EngineFailed<VisualData>).failure;
        return EngineResult<RegisteredVisualRef>.failure(failure);
      }
      final data = projected.value;
      if (!_validProjectedData(spec, data, pages, allPagesResolved)) {
        return _failure<RegisteredVisualRef>(
          'invalidVisualProjection',
          'The projector returned an unsupported or incomplete visual payload.',
        );
      }

      _checkContext(context);
      final lineageRefs = lineagePages.keys
          .map((value) => QueryResultRef(value))
          .toList(growable: false);
      final revalidated = await Future.wait(
        List<Future<EngineResult<void>>>.generate(
          lineageRefs.length,
          (index) => _withRevalidationLimit(
            _revalidateLineageRef(lineageRefs[index], refs, context),
            lineagePages[lineageRefs[index].value]!.expiresAt,
            context,
          ),
          growable: false,
        ),
      ).timeout(maxRevalidation);
      final publishedSpec = await currentSpecResolver(
        spec.id,
        context,
      ).timeout(maxRevalidation);
      if (revalidated.any((result) => result is! EngineSuccess<void>) ||
          publishedSpec == null ||
          !_sameVisualSpec(spec, publishedSpec)) {
        return _failure<RegisteredVisualRef>(
          'resultRevoked',
          'Query authorization changed before visual publication.',
        );
      }
      var inputExpiry = lineagePages.values.first.expiresAt;
      for (final input in lineagePages.values.skip(1)) {
        inputExpiry = _earliest(inputExpiry, input.expiresAt);
      }
      final expiresAt = _earliest(inputExpiry, context.deadlineUtc);
      if (!expiresAt.isAfter(DateTime.now().toUtc())) {
        return _failure<RegisteredVisualRef>(
          'resultExpired',
          'The visual authorization expired before publication.',
        );
      }

      final visualRef = RegisteredVisualRef(_newRef('v'));
      final handles = <VisualSelectionHandle>[];
      final selectionIntents = <String, FilterIntent>{};
      if (spec.type == 'decomposition_tree' &&
          spec.interaction.fields['selectionEnabled'] == true) {
        _addTreeSelections(spec, data, page, handles, selectionIntents);
      }
      if (chartProjection != null && chartProjection.selectionEnabled) {
        _addChartSelections(
          spec,
          chartProjection,
          page,
          handles,
          selectionIntents,
        );
      }
      for (final ref in refs) {
        final retainedResult = await resultsPort
            .retainResultOwnership(ref, context)
            .timeout(maxRevalidation);
        if (retainedResult is! EngineSuccess<QueryResultOwnershipRef>) {
          return _failure<RegisteredVisualRef>(
            'resultOwnershipUnavailable',
            'The result page ownership could not be retained.',
          );
        }
        retained.add(retainedResult.value);
      }
      final lease = RegisteredVisualLease(
        ref: visualRef,
        visualId: spec.id,
        visualRevision: spec.revision,
        projectId: page.projectId,
        principalId: page.principalId,
        roleId: page.roleId,
        modelRevision: page.modelRevision,
        results: refs,
        data: data,
        selections: handles,
        expiresAt: expiresAt,
      );
      final scope = _scopeKey(context);
      for (final entry in selectionIntents.entries) {
        _selections[entry.key] = _SelectionEntry(
          visualRef: visualRef.value,
          context: _ContextStamp.from(context),
          intent: entry.value,
          expiresAt: expiresAt,
          results: List<QueryResultRef>.unmodifiable(refs),
        );
      }
      _visuals[visualRef.value] = _VisualEntry(
        lease: lease,
        spec: spec,
        context: _ContextStamp.from(context),
        lineageRefs: List<QueryResultRef>.unmodifiable(lineageRefs),
        resultOwnerships: List<QueryResultOwnershipRef>.unmodifiable(retained),
        scopeKey: scope,
      );
      if (!_watchScope(scope, context)) {
        _visuals.remove(visualRef.value);
        for (final selection in selectionIntents.keys) {
          _selections.remove(selection);
        }
        return _failure<RegisteredVisualRef>(
          'revocationWatchUnavailable',
          'Current result revocation could not be observed.',
        );
      }
      if (!_visuals.containsKey(visualRef.value)) {
        return _failure<RegisteredVisualRef>(
          'resultRevoked',
          'A result was revoked during visual publication.',
        );
      }
      ownershipTransferred = true;
      return EngineResult<RegisteredVisualRef>.success(visualRef);
    } on OperationCancelled {
      return _failure<RegisteredVisualRef>(
        'cancelled',
        'Visual preparation was cancelled.',
      );
    } on OperationDeadlineExceeded {
      return _failure<RegisteredVisualRef>(
        'deadlineExceeded',
        'Visual preparation exceeded its deadline.',
      );
    } on TimeoutException {
      return _failure<RegisteredVisualRef>(
        'revalidationTimeout',
        'Visual authorization timed out.',
      );
    } catch (_) {
      return _failure<RegisteredVisualRef>(
        'authorizationUnavailable',
        'The current authorized visualization could not be prepared.',
      );
    } finally {
      if (!ownershipTransferred) {
        await _releaseOwnerships(retained, context);
      }
    }
  }

  @override
  Future<EngineResult<RegisteredVisualLease>> resolveCurrentVisual(
    RegisteredVisualRef ref,
    OperationContext context,
  ) async {
    final entry = _visuals[ref.value];
    if (entry == null || !_sameContext(entry.context, context)) {
      return _failure<RegisteredVisualLease>(
        'visualUnavailable',
        'The registered visual is unavailable in this context.',
      );
    }
    try {
      _checkContext(context);
      if (!_isLive(entry.lease.expiresAt)) {
        await _invalidate(ref.value, context);
        return _failure<RegisteredVisualLease>(
          'visualExpired',
          'Visual authorization expired.',
        );
      }
      final current = await _revalidateAll(entry, context);
      if (!current) {
        await _invalidate(ref.value, context);
        return _failure<RegisteredVisualLease>(
          'visualRevoked',
          'Current visual authorization could not be confirmed.',
        );
      }
      return EngineResult<RegisteredVisualLease>.success(entry.lease);
    } on OperationCancelled {
      await _invalidate(ref.value, context);
      return _failure<RegisteredVisualLease>(
        'cancelled',
        'Visual resolution was cancelled.',
      );
    } on OperationDeadlineExceeded {
      await _invalidate(ref.value, context);
      return _failure<RegisteredVisualLease>(
        'deadlineExceeded',
        'Visual resolution exceeded its deadline.',
      );
    } catch (_) {
      await _invalidate(ref.value, context);
      return _failure<RegisteredVisualLease>(
        'visualRevoked',
        'Current visual authorization could not be confirmed.',
      );
    }
  }

  @override
  Future<EngineResult<FilterIntent>> resolveSelection(
    RegisteredVisualRef visual,
    VisualSelectionRef selection,
    OperationContext context,
  ) async {
    final entry = _visuals[visual.value];
    final selected = _selections[selection.value];
    if (entry == null ||
        selected == null ||
        selected.visualRef != visual.value ||
        !_sameContext(entry.context, context) ||
        !_sameContext(selected.context, context) ||
        !_isLive(selected.expiresAt)) {
      return _failure<FilterIntent>(
        'selectionUnavailable',
        'Visual selection is unavailable.',
      );
    }
    try {
      _checkContext(context);
      if (!await _revalidateAll(entry, context)) {
        await _invalidate(visual.value, context);
        return _failure<FilterIntent>(
          'selectionRevoked',
          'Selection authorization changed.',
        );
      }
      return EngineResult<FilterIntent>.success(selected.intent);
    } on OperationCancelled {
      return _failure<FilterIntent>(
        'cancelled',
        'Selection resolution was cancelled.',
      );
    } on OperationDeadlineExceeded {
      return _failure<FilterIntent>(
        'deadlineExceeded',
        'Selection resolution exceeded its deadline.',
      );
    } catch (_) {
      await _invalidate(visual.value, context);
      return _failure<FilterIntent>(
        'selectionRevoked',
        'Selection authorization changed.',
      );
    }
  }

  @override
  Future<EngineResult<void>> releaseVisual(
    RegisteredVisualRef ref,
    OperationContext context,
  ) async {
    final entry = _visuals[ref.value];
    if (entry == null) return EngineResult<void>.success(null);
    if (!_sameContext(entry.context, context)) {
      return _failure<void>(
        'visualScopeMismatch',
        'Visual scope does not match this context.',
      );
    }
    final releasedOwnership = await _invalidate(ref.value, context);
    if (!releasedOwnership) {
      return _failure<void>(
        'resultOwnershipReleaseFailed',
        'Visual ownership could not be released.',
      );
    }
    return EngineResult<void>.success(null);
  }

  Future<bool> _revalidateAll(
    _VisualEntry entry,
    OperationContext context,
  ) async {
    final now = DateTime.now().toUtc();
    final deadline = _earliest(
      _earliest(entry.lease.expiresAt, context.deadlineUtc),
      now.add(maxRevalidation),
    );
    if (!deadline.isAfter(now)) return false;
    final checks = entry.lineageRefs.map(
      (ref) => _revalidateLineageRef(
        ref,
        entry.lease.results,
        context,
      ).timeout(deadline.difference(now)),
    );
    try {
      final outcomes = await Future.wait(checks)
          .timeout(deadline.difference(now));
      _checkContext(context);
      final currentSpec = await currentSpecResolver(
        entry.spec.id,
        context,
      ).timeout(deadline.difference(DateTime.now().toUtc()));
      return outcomes.every((result) => result is EngineSuccess<void>) &&
          currentSpec != null &&
          _sameVisualSpec(entry.spec, currentSpec) &&
          _isLive(entry.lease.expiresAt);
    } on TimeoutException {
      return false;
    }
  }

  Future<EngineResult<void>> _revalidateLineageRef(
    QueryResultRef ref,
    List<QueryResultRef> roots,
    OperationContext context,
  ) async {
    final resolve = resolveAncestor;
    if (resolve == null || roots.any((root) => root.value == ref.value)) {
      return resultsPort.revalidateResult(ref, context);
    }
    final result = await resolve(ref, context);
    return switch (result) {
      EngineSuccess<ResultPageLease>(:final value)
          when value.ref.value == ref.value &&
              _leaseMatchesContext(value, context) =>
        const EngineResult.success(null),
      _ => _failure(
        'resultLineageInvalid',
        'A visual result parent is unavailable.',
      ),
    };
  }

  Future<EngineResult<void>> _withRevalidationLimit(
    Future<EngineResult<void>> check,
    DateTime resultExpiry,
    OperationContext context,
  ) async {
    final now = DateTime.now().toUtc();
    final deadline = _earliest(
      _earliest(context.deadlineUtc, resultExpiry),
      now.add(maxRevalidation),
    );
    if (!deadline.isAfter(now)) throw const OperationDeadlineExceeded();
    return check.timeout(deadline.difference(now));
  }

  void _addTreeSelections(
    VisualSpec spec,
    VisualData data,
    ResultPageLease page,
    List<VisualSelectionHandle> handles,
    Map<String, FilterIntent> intents,
  ) {
    final series = data.fields['series'];
    if (series is! List || series.length != 1 || series.single is! Map) return;
    final points = (series.single as Map)['points'];
    if (points is! List || points.length > 2000) return;
    final authorized = <String>{
      for (final binding in spec.bindings)
        if (page.authorizedColumnIds.contains(binding.columnId))
          binding.columnId,
    };
    for (final point in points) {
      if (point is! Map || point['nodeKey'] is! String) continue;
      final nodeKey = point['nodeKey'] as String;
      final intent = DecompositionTreeIntent.fromNode(
        visualId: spec.id,
        node: Map<String, Object?>.from(point),
      );
      if (intent == null) continue;
      final filters = intent.fields['filters'];
      if (filters is! List ||
          filters.isEmpty ||
          filters.any(
            (item) =>
                item is! Map ||
                item['columnId'] is! String ||
                !authorized.contains(item['columnId']) ||
                item['value'] is! TypedValue ||
                item['value'] is NullValue ||
                item['value'] is BinaryValue,
          )) {
        continue;
      }
      final elementKey = jsonEncode(<String>['node', nodeKey]);
      if (intents.values.any(
        (existing) => existing.fields['nodeKey'] == nodeKey,
      )) {
        continue;
      }
      final selectionRef = VisualSelectionRef(_newRef('s'));
      handles.add(
        VisualSelectionHandle(elementKey: elementKey, ref: selectionRef),
      );
      intents[selectionRef.value] = intent;
    }
  }

  void _addChartSelections(
    VisualSpec spec,
    ChartVisualProjection projection,
    ResultPageLease page,
    List<VisualSelectionHandle> handles,
    Map<String, FilterIntent> intents,
  ) {
    if (spec.type == 'gauge' ||
        !projection.selectionEnabled ||
        projection.selections.length > 2000) {
      return;
    }
    final categoryBindings = spec.bindings
        .where((binding) => binding.role == 'category')
        .toList(growable: false);
    if (categoryBindings.length != 1) return;
    final categoryColumnId = categoryBindings.single.columnId;
    if (!page.authorizedColumnIds.contains(categoryColumnId)) return;
    final elements = <String>{};
    for (final selection in projection.selections) {
      final valueBindingCount = spec.bindings
          .where((binding) => binding.role == 'value:${selection.seriesId}')
          .length;
      if (valueBindingCount != 1 ||
          selection.categoryColumnId != categoryColumnId ||
          !page.authorizedColumnIds.contains(selection.categoryColumnId) ||
          selection.value is NullValue ||
          selection.value is BinaryValue ||
          selection.pointIndex < 0 ||
          selection.pointIndex >= 2000 ||
          !elements.add(selection.elementKey)) {
        continue;
      }
      final selectionRef = VisualSelectionRef(_newRef('s'));
      handles.add(
        VisualSelectionHandle(
          elementKey: selection.elementKey,
          ref: selectionRef,
        ),
      );
      intents[selectionRef.value] = FilterIntent(
        schemaVersion: 1,
        fields: <String, Object?>{
          'intent': 'visualSelection',
          'visualId': spec.id,
          'nodeKey': selection.elementKey,
          'filters': <Map<String, Object?>>[
            <String, Object?>{
              'columnId': selection.categoryColumnId,
              'operator': 'equals',
              'value': selection.value,
            },
          ],
        },
      );
    }
  }

  bool _validPageSequence(List<ResultPageLease> pages) {
    if (pages.isEmpty ||
        pages.length > ErrorAwareTabularProjectors.maximumPages) {
      return false;
    }
    final first = pages.first;
    if (first.pageOrdinal != 0 ||
        first.requestedCursor != null ||
        !_hasValidLineage(first)) {
      return false;
    }
    if (pages.length > 1 && first.executionId == null) {
      return false;
    }
    for (var index = 0; index < pages.length; index++) {
      final page = pages[index];
      if (page.pageOrdinal != index ||
          !_sameSchemas(page.schemas, first.schemas) ||
          !_sameSet(page.authorizedColumnIds, first.authorizedColumnIds) ||
          (index > 0 &&
              (page.executionId != first.executionId ||
                  page.requestedCursor !=
                      pages[index - 1]
                          .page
                          .maskedBatchForErrorAwareProcessing
                          .continuation ||
                  !_sameQueryPlanIdentity(
                    page.queryPlanIdentity,
                    first.queryPlanIdentity,
                  ) ||
                  !_sameTransformPlanIdentity(
                    page.transformPlanIdentity,
                    first.transformPlanIdentity,
                  ) ||
                  !_sameRefs(page.parentResults, first.parentResults)))) {
        return false;
      }
      if (index > 0 &&
          pages[index - 1]
                  .page
                  .maskedBatchForErrorAwareProcessing
                  .continuation ==
              null) {
        return false;
      }
    }
    return true;
  }

  Future<Map<String, ResultPageLease>?> _resolveLineagePages(
    List<QueryResultRef> refs,
    List<ResultPageLease> pages,
    OperationContext context,
  ) async {
    if (refs.length != pages.length || refs.isEmpty) return null;
    final deadline = _earliest(
      context.deadlineUtc,
      DateTime.now().toUtc().add(maxRevalidation),
    );
    final lineage = <String, ResultPageLease>{
      for (var index = 0; index < refs.length; index++)
        refs[index].value: pages[index],
    };
    final pending = <QueryResultRef>[];
    final queued = <String>{};
    for (final page in pages) {
      for (final parent in page.parentResults) {
        if (!lineage.containsKey(parent.value) && queued.add(parent.value)) {
          if (lineage.length + queued.length > 256) return null;
          pending.add(parent);
        }
      }
    }
    while (pending.isNotEmpty) {
      _checkContext(context);
      final ref = pending.removeLast();
      queued.remove(ref.value);
      if (lineage.containsKey(ref.value)) continue;
      if (lineage.length >= 256) return null;
      final remaining = deadline.difference(DateTime.now().toUtc());
      if (remaining <= Duration.zero) return null;
      final resolve = resolveAncestor ?? resultsPort.resolveCurrentResultPage;
      final resolved = await resolve(ref, context).timeout(remaining);
      if (resolved is! EngineSuccess<ResultPageLease>) return null;
      final page = resolved.value;
      if (page.ref.value != ref.value ||
          !_leaseMatchesContext(page, context) ||
          page.intent != ResultReadIntent.query ||
          !_hasValidLineage(page) ||
          !page.expiresAt.isAfter(DateTime.now().toUtc()) ||
          page.schemas.any(
            (schema) =>
                !context.sourceScope.contains(schema.generation.sourceId),
          )) {
        return null;
      }
      lineage[ref.value] = page;
      for (final parent in page.parentResults) {
        if (!lineage.containsKey(parent.value) && queued.add(parent.value)) {
          if (lineage.length + queued.length > 256) return null;
          pending.add(parent);
        }
      }
    }
    return _hasAcyclicLineage(lineage) ? lineage : null;
  }

  bool _hasAcyclicLineage(Map<String, ResultPageLease> pages) {
    final visiting = <String>{};
    final visited = <String>{};

    bool visit(String ref) {
      if (visiting.contains(ref)) return false;
      if (visited.contains(ref)) return true;
      final page = pages[ref];
      if (page == null) return false;
      visiting.add(ref);
      for (final parent in page.parentResults) {
        if (!visit(parent.value)) return false;
      }
      visiting.remove(ref);
      visited.add(ref);
      return true;
    }

    return pages.keys.every(visit);
  }

  bool _hasValidLineage(ResultPageLease page) {
    final parents = page.parentResults;
    if (parents.isEmpty) {
      return page.queryPlanIdentity != null &&
          page.transformPlanIdentity == null;
    }
    return page.queryPlanIdentity == null &&
        page.transformPlanIdentity != null &&
        parents.length <= ErrorAwareTabularProjectors.maximumPages &&
        parents.map((ref) => ref.value).toSet().length == parents.length &&
        parents.every((ref) => ref.value != page.ref.value);
  }

  bool _sameRefs(List<QueryResultRef> left, List<QueryResultRef> right) =>
      left.length == right.length &&
      List<bool>.generate(
        left.length,
        (index) => left[index].value == right[index].value,
      ).every((same) => same);

  bool _sameQueryPlanIdentity(
    QueryPlanIdentity? left,
    QueryPlanIdentity? right,
  ) =>
      left?.planId == right?.planId &&
      left?.revision == right?.revision &&
      left?.schemaFingerprint == right?.schemaFingerprint;

  bool _sameTransformPlanIdentity(
    TransformPlanIdentity? left,
    TransformPlanIdentity? right,
  ) =>
      left?.pipelineId == right?.pipelineId &&
      left?.revision == right?.revision &&
      left?.schemaVersion == right?.schemaVersion;

  bool _completePageSequence(List<ResultPageLease> pages) =>
      _validPageSequence(pages) && pages.last.page.complete;

  QueryBatch? _combineCleanPages(List<ResultPageLease> pages) {
    if (!_validPageSequence(pages) ||
        pages.any((page) => page.page.hasErrors)) {
      return null;
    }
    final first = pages.first.page.maskedBatchForErrorAwareProcessing;
    var measuredBytes = 0;
    var rowCount = 0;
    final rows = <List<TypedValue>>[];
    final warnings = <String>[];
    for (final lease in pages) {
      final page = lease.page;
      final batch = page.maskedBatchForErrorAwareProcessing;
      if (batch.columns.length != first.columns.length ||
          List<bool>.generate(
            first.columns.length,
            (index) =>
                batch.columns[index].id != first.columns[index].id ||
                batch.columns[index].name != first.columns[index].name ||
                batch.columns[index].logicalType !=
                    first.columns[index].logicalType ||
                batch.columns[index].nullable != first.columns[index].nullable,
          ).contains(true) ||
          batch.rows.any((row) => row.length != batch.columns.length)) {
        return null;
      }
      measuredBytes += page.measuredBytes;
      rowCount += batch.rows.length;
      if (measuredBytes > ErrorAwareTabularProjectors.maximumBytes ||
          rowCount > maxRows) {
        return null;
      }
      rows.addAll(batch.rows);
      for (final warning in batch.warnings) {
        if (warnings.length < 32 && !warnings.contains(warning)) {
          warnings.add(warning);
        }
      }
    }
    final complete = _completePageSequence(pages);
    return QueryBatch(
      columns: first.columns,
      rows: rows,
      continuation: complete
          ? null
          : pages.last.page.maskedBatchForErrorAwareProcessing.continuation,
      partial: !complete,
      warnings: warnings,
    );
  }

  bool _sameSchemas(
    List<ResultSchemaProvenance> left,
    List<ResultSchemaProvenance> right,
  ) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      final a = left[index];
      final b = right[index];
      if (a.session.value != b.session.value ||
          a.generation != b.generation ||
          a.databaseId != b.databaseId ||
          a.schemaRevision != b.schemaRevision ||
          a.schemaFingerprint != b.schemaFingerprint ||
          a.privacy.generation != b.privacy.generation ||
          a.privacy.label != b.privacy.label ||
          a.privacy.policyRevision != b.privacy.policyRevision ||
          a.privacy.labelRevision != b.privacy.labelRevision ||
          a.privacy.purposeId != b.privacy.purposeId ||
          a.privacy.audienceId != b.privacy.audienceId ||
          a.privacy.evidenceId != b.privacy.evidenceId ||
          a.grants.map((grant) => grant.value).join('\u0000') !=
              b.grants.map((grant) => grant.value).join('\u0000')) {
        return false;
      }
    }
    return true;
  }

  bool _sameSet<T>(Set<T> left, Set<T> right) =>
      left.length == right.length && left.containsAll(right);

  bool _validProjectedData(
    VisualSpec spec,
    VisualData data,
    List<ResultPageLease> pages,
    bool allPagesResolved,
  ) {
    final schemaKey = spec.type == 'table' || spec.type == 'matrix'
        ? 'visualSchema'
        : 'chartSchema';
    final state = data.fields['state'];
    final matrixErrorBlank =
        spec.type == 'matrix' &&
        pages.any((page) => page.page.hasErrors) &&
        state == 'partial' &&
        data.fields['complete'] == false &&
        data.fields['sourcePageCount'] == pages.length;
    if (data.schemaVersion != 1 ||
        data.fields['kind'] != spec.type ||
        data.fields[schemaKey] != 1 ||
        (state != 'ready' && state != 'partial' && state != 'empty') ||
        (allPagesResolved && state == 'partial' && !matrixErrorBlank) ||
        (!allPagesResolved && state != 'partial') ||
        ((spec.type == 'table' || spec.type == 'matrix') &&
            data.fields['sourcePageCount'] != pages.length)) {
      return false;
    }
    if (spec.type == 'table' && pages.any((page) => page.page.hasErrors)) {
      if (!_hasSafeTableIssues(data, spec, pages)) return false;
    }
    return true;
  }

  bool _hasSafeTableIssues(
    VisualData data,
    VisualSpec spec,
    List<ResultPageLease> pages,
  ) {
    final rawIssues = data.fields['issues'];
    final rawRows = data.fields['rows'];
    final rawColumns = data.fields['columns'];
    if (rawIssues is! List ||
        rawIssues.length > ErrorAwareResultPage.maxIssues ||
        rawRows is! List ||
        rawColumns is! List) {
      return false;
    }
    final visibleColumns = <String>{
      for (final column in rawColumns)
        if (column is QueryColumn) column.id,
    };
    final allowedColumns = spec.bindings.map((item) => item.columnId).toSet();
    final sourceIssues = <(int, String, String)>{};
    var rowOffset = 0;
    for (final page in pages) {
      for (final issue in page.page.issues) {
        final combinedRow = rowOffset + issue.rowIndex;
        if (combinedRow < rawRows.length &&
            visibleColumns.contains(issue.columnId) &&
            allowedColumns.contains(issue.columnId)) {
          sourceIssues.add((combinedRow, issue.columnId, issue.code));
        }
      }
      rowOffset += page.page.maskedBatchForErrorAwareProcessing.rows.length;
    }
    if (rawIssues.length != sourceIssues.length) return false;
    final seen = <(int, String, String)>{};
    for (final raw in rawIssues) {
      if (raw is! Map ||
          raw.keys.length != 3 ||
          !raw.keys.toSet().containsAll(<String>{
            'rowIndex',
            'columnId',
            'code',
          }) ||
          raw['rowIndex'] is! int ||
          raw['columnId'] is! String ||
          raw['code'] is! String) {
        return false;
      }
      final rowIndex = raw['rowIndex'] as int;
      final columnId = raw['columnId'] as String;
      final code = raw['code'] as String;
      final issue = (rowIndex, columnId, code);
      if (!ErrorAwareResultPage.safeCodes.contains(code) ||
          !sourceIssues.contains(issue) ||
          !seen.add(issue) ||
          !visibleColumns.contains(columnId) ||
          !allowedColumns.contains(columnId) ||
          rowIndex < 0 ||
          rowIndex >= rawRows.length ||
          rawRows[rowIndex] is! List) {
        return false;
      }
      var pageOffset = 0;
      ResultPageLease? sourcePage;
      var sourceRowIndex = -1;
      for (final candidate in pages) {
        final rowCount =
            candidate.page.maskedBatchForErrorAwareProcessing.rows.length;
        if (rowIndex >= pageOffset && rowIndex < pageOffset + rowCount) {
          sourcePage = candidate;
          sourceRowIndex = rowIndex - pageOffset;
          break;
        }
        pageOffset += rowCount;
      }
      final columns =
          sourcePage?.page.maskedBatchForErrorAwareProcessing.columns;
      final sourceColumnIndex =
          columns?.indexWhere((column) => column.id == columnId) ?? -1;
      if (sourcePage == null ||
          sourceColumnIndex < 0 ||
          sourcePage
                  .page
                  .maskedBatchForErrorAwareProcessing
                  .rows[sourceRowIndex][sourceColumnIndex]
              is! NullValue) {
        return false;
      }
    }
    return seen.length == sourceIssues.length;
  }

  bool _leaseMatchesContext(ResultPageLease lease, OperationContext context) =>
      lease.projectId == context.projectId &&
      lease.principalId == context.principalId &&
      lease.roleId == context.roleId &&
      (context.modelRevision == null ||
          lease.modelRevision == context.modelRevision);

  bool _watchScope(String scope, OperationContext context) {
    if (_watchers.containsKey(scope)) return true;
    try {
      _watchers[scope] = resultsPort
          .watchRevocations(context)
          .listen(
            (event) {
              final victims = _visuals.entries
                  .where(
                    (entry) =>
                        entry.value.scopeKey == scope &&
                        entry.value.lineageRefs.any(
                          (ref) => ref.value == event.ref.value,
                        ),
                  )
                  .map((entry) => entry.key)
                  .toList(growable: false);
              for (final victim in victims) {
                unawaited(_invalidate(victim, context).then<void>((_) {}));
              }
            },
            onError: (_) {
              final victims = _visuals.entries
                  .where((entry) => entry.value.scopeKey == scope)
                  .map((entry) => entry.key)
                  .toList(growable: false);
              for (final victim in victims) {
                unawaited(_invalidate(victim, context).then<void>((_) {}));
              }
              _watchers.remove(scope)?.cancel();
            },
          );
      return true;
    } catch (_) {
      _watchers.remove(scope)?.cancel();
      return false;
    }
  }

  Future<bool> _invalidate(String visualRef, OperationContext context) async {
    final removed = _visuals.remove(visualRef);
    if (removed == null) return true;
    final selections = _selections.entries
        .where((entry) => entry.value.visualRef == visualRef)
        .map((entry) => entry.key)
        .toList(growable: false);
    for (final selection in selections) {
      _selections.remove(selection);
    }
    final ownershipReleased = _sameContext(removed.context, context)
        ? await _releaseOwnerships(removed.resultOwnerships, context)
        : false;
    if (!_visuals.values.any((entry) => entry.scopeKey == removed.scopeKey)) {
      _watchers.remove(removed.scopeKey)?.cancel();
    }
    return ownershipReleased;
  }

  String _newRef(String prefix) {
    final bytes = List<int>.generate(32, (_) => _random.nextInt(256));
    return '$prefix-${base64UrlEncode(bytes).replaceAll('=', '')}';
  }

  Future<bool> _releaseOwnerships(
    List<QueryResultOwnershipRef> ownerships,
    OperationContext context,
  ) async {
    var releasedAll = true;
    for (final ownership in ownerships) {
      try {
        final result = await resultsPort
            .releaseResultOwnership(ownership, context)
            .timeout(maxRevalidation);
        if (result is! EngineSuccess<void>) releasedAll = false;
      } on Object {
        // Continue releasing independent consumer handles after one fails.
        releasedAll = false;
      }
    }
    return releasedAll;
  }

  String _scopeKey(OperationContext context) => jsonEncode(<Object?>[
    context.projectId,
    context.principalId,
    context.roleId,
    context.modelRevision,
    context.sourceScope,
  ]);

  void _checkContext(OperationContext context) {
    context.checkActive();
    if (context.projectId == null ||
        context.projectId!.isEmpty ||
        context.principalId == null ||
        context.principalId!.isEmpty ||
        (context.roleId?.isEmpty ?? false) ||
        context.modelRevision == null ||
        context.modelRevision! < 0) {
      throw StateError('A complete visual authorization context is required.');
    }
  }

  static bool _sameContext(_ContextStamp stamp, OperationContext context) =>
      stamp.projectId == context.projectId &&
      stamp.principalId == context.principalId &&
      stamp.roleId == context.roleId &&
      stamp.modelRevision == context.modelRevision &&
      stamp.sourceScope.length == context.sourceScope.length &&
      List<bool>.generate(
        stamp.sourceScope.length,
        (index) => stamp.sourceScope[index] == context.sourceScope[index],
      ).every((same) => same);

  static bool _isLive(DateTime expiry) =>
      expiry.isAfter(DateTime.now().toUtc());
  static DateTime _earliest(DateTime left, DateTime right) =>
      left.isBefore(right) ? left : right;

  static EngineResult<T> _failure<T>(String code, String message) =>
      EngineResult<T>.failure(EngineFailure(code: code, message: message));

  static bool _sameVisualSpec(VisualSpec left, VisualSpec right) =>
      left.id == right.id &&
      left.type == right.type &&
      left.revision == right.revision &&
      left.format.schemaVersion == right.format.schemaVersion &&
      _sameValue(left.format.fields, right.format.fields) &&
      left.style.schemaVersion == right.style.schemaVersion &&
      _sameValue(left.style.fields, right.style.fields) &&
      left.interaction.schemaVersion == right.interaction.schemaVersion &&
      _sameValue(left.interaction.fields, right.interaction.fields) &&
      left.bindings.length == right.bindings.length &&
      List<bool>.generate(
        left.bindings.length,
        (index) =>
            left.bindings[index].role == right.bindings[index].role &&
            left.bindings[index].columnId == right.bindings[index].columnId,
      ).every((equal) => equal);

  static VisualSpec _freezeSpec(VisualSpec source) => VisualSpec(
    id: source.id,
    type: source.type,
    bindings: <VisualBinding>[
      for (final binding in source.bindings)
        VisualBinding(role: binding.role, columnId: binding.columnId),
    ],
    format: FormatSpec(
      schemaVersion: source.format.schemaVersion,
      fields: _freezeMap(source.format.fields),
    ),
    style: VisualStyle(
      schemaVersion: source.style.schemaVersion,
      fields: _freezeMap(source.style.fields),
    ),
    interaction: VisualInteraction(
      schemaVersion: source.interaction.schemaVersion,
      fields: _freezeMap(source.interaction.fields),
    ),
    revision: source.revision,
  );

  static Map<String, Object?> _freezeMap(Map<String, Object?> source) =>
      Map<String, Object?>.unmodifiable(<String, Object?>{
        for (final entry in source.entries)
          entry.key: _freezeValue(entry.value),
      });

  static Object? _freezeValue(Object? value) {
    if (value is Map) {
      final copied = <String, Object?>{};
      for (final entry in value.entries) {
        if (entry.key is! String) {
          throw ArgumentError('Visual specification keys must be strings.');
        }
        copied[entry.key as String] = _freezeValue(entry.value);
      }
      return Map<String, Object?>.unmodifiable(copied);
    }
    if (value is List) {
      return List<Object?>.unmodifiable(value.map(_freezeValue));
    }
    if (value == null ||
        value is String ||
        value is num ||
        value is bool ||
        value is TypedValue) {
      return value;
    }
    throw ArgumentError('Visual specification contains an unsupported value.');
  }

  static bool _sameValue(Object? left, Object? right) {
    if (identical(left, right)) return true;
    if (left == null ||
        right == null ||
        left.runtimeType != right.runtimeType) {
      return false;
    }
    if (left is Map && right is Map) {
      if (left.length != right.length) return false;
      for (final key in left.keys) {
        if (!right.containsKey(key) || !_sameValue(left[key], right[key])) {
          return false;
        }
      }
      return true;
    }
    if (left is List && right is List) {
      if (left.length != right.length) return false;
      for (var index = 0; index < left.length; index++) {
        if (!_sameValue(left[index], right[index])) return false;
      }
      return true;
    }
    if (left is DateTime && right is DateTime) {
      return left.isAtSameMomentAs(right);
    }
    if (left is NullValue && right is NullValue) return true;
    if (left is BooleanValue && right is BooleanValue)
      return left.value == right.value;
    if (left is IntegerValue && right is IntegerValue)
      return left.value == right.value;
    if (left is DecimalValue && right is DecimalValue)
      return left.value == right.value;
    if (left is TextValue && right is TextValue)
      return left.value == right.value;
    if (left is DateTimeValue && right is DateTimeValue) {
      return left.value.isAtSameMomentAs(right.value);
    }
    if (left is DateOnlyValue && right is DateOnlyValue) {
      return left.value == right.value;
    }
    if (left is TimeOnlyValue && right is TimeOnlyValue) {
      return left.compareTo(right) == 0;
    }
    return left == right;
  }
}

final class _VisualEntry {
  const _VisualEntry({
    required this.lease,
    required this.spec,
    required this.context,
    required this.lineageRefs,
    required this.resultOwnerships,
    required this.scopeKey,
  });
  final RegisteredVisualLease lease;
  final VisualSpec spec;
  final _ContextStamp context;
  final List<QueryResultRef> lineageRefs;
  final List<QueryResultOwnershipRef> resultOwnerships;
  final String scopeKey;
}

final class _SelectionEntry {
  const _SelectionEntry({
    required this.visualRef,
    required this.context,
    required this.intent,
    required this.expiresAt,
    required this.results,
  });
  final String visualRef;
  final _ContextStamp context;
  final FilterIntent intent;
  final DateTime expiresAt;
  final List<QueryResultRef> results;
}

final class _ContextStamp {
  const _ContextStamp({
    required this.projectId,
    required this.principalId,
    required this.roleId,
    required this.modelRevision,
    required this.sourceScope,
  });

  factory _ContextStamp.from(OperationContext context) => _ContextStamp(
    projectId: context.projectId,
    principalId: context.principalId,
    roleId: context.roleId,
    modelRevision: context.modelRevision,
    sourceScope: List<String>.unmodifiable(context.sourceScope),
  );

  final String? projectId;
  final String? principalId;
  final String? roleId;
  final int? modelRevision;
  final List<String> sourceScope;
}

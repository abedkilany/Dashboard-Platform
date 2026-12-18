import 'dart:async';
import 'dart:convert';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import '../advanced/advanced_visual_fixture_projector.dart';
import '../charts/chart_visual_projector.dart';
import '../charts/prepared_chart.dart';
import '../interaction/decomposition_tree_intent.dart';
import '../tabular/error_aware_tabular_projectors.dart';

typedef RegisteredVisualProjector = EngineResult<VisualData> Function(
  VisualSpec spec,
  QueryBatch batch,
);
typedef CurrentVisualSpecResolver = Future<VisualSpec?> Function(
  VisualId visualId,
  OperationContext context,
);

/// Process-local R2 registry. Result references are re-resolved through D03
/// for every publication and render lease. A registry reference alone never
/// establishes authority.
final class RegisteredVisualRegistry implements RegisteredVisualizationPort {
  RegisteredVisualRegistry({
    required this.resultsPort,
    required this.currentSpecResolver,
    Map<String, RegisteredVisualProjector> projectors =
        const <String, RegisteredVisualProjector>{},
    this.maxRows = 1000,
    this.maxRevalidation = const Duration(milliseconds: 900),
  }) : projectors = Map<String, RegisteredVisualProjector>.unmodifiable({
         for (final type in _advancedTypes)
           type: AdvancedVisualProjector.prepareAuthorizedBatch,
         ...projectors,
       }) {
    if (maxRows < 1 || maxRows > 1000 || maxRevalidation.inMicroseconds <= 0 ||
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

  final ErrorAwareQueryResultsPort resultsPort;
  final CurrentVisualSpecResolver currentSpecResolver;
  final Map<String, RegisteredVisualProjector> projectors;
  final int maxRows;
  final Duration maxRevalidation;
  final Map<String, _VisualEntry> _visuals = <String, _VisualEntry>{};
  final Map<String, _SelectionEntry> _selections = <String, _SelectionEntry>{};
  final Map<String, StreamSubscription<QueryResultRevocation>> _watchers =
      <String, StreamSubscription<QueryResultRevocation>>{};
  int _nextRef = 0;

  @override
  Future<EngineResult<RegisteredVisualRef>> prepareRegistered(
    VisualSpec spec,
    Stream<QueryResultRef> results,
    OperationContext context,
  ) async {
    try {
      _checkContext(context);
      spec = _freezeSpec(spec);
      final currentSpec = await currentSpecResolver(spec.id, context)
          .timeout(maxRevalidation);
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
      // R2 explicitly rejects unimplemented multi-page/multi-result shapes.
      if (refs.length != 1) {
        return _failure<RegisteredVisualRef>(
          refs.isEmpty ? 'missingResult' : 'multipleResultsUnsupported',
          refs.isEmpty
              ? 'A registered result is required.'
              : 'This visual registry requires one bounded result page.',
        );
      }

      final resolved = await resultsPort
          .resolveCurrentResultPage(refs.single, context)
          .timeout(maxRevalidation);
      if (resolved is! EngineSuccess<ResultPageLease>) {
        return _failure<RegisteredVisualRef>(
          'resultNotAuthorized',
          'The result page could not be authorized.',
        );
      }
      final page = resolved.value;
      final batch = page.page.maskedBatchForErrorAwareProcessing;
      if (page.ref.value != refs.single.value ||
          !_leaseMatchesContext(page, context) ||
          page.intent != ResultReadIntent.query ||
          (page.page.hasErrors &&
              spec.type != 'table' &&
              spec.type != 'matrix') ||
          batch.rows.length > maxRows ||
          !page.expiresAt.isAfter(DateTime.now().toUtc()) ||
          spec.bindings.any(
            (binding) => !page.authorizedColumnIds.contains(binding.columnId),
          )) {
        return _failure<RegisteredVisualRef>(
          page.page.hasErrors && spec.type != 'table' && spec.type != 'matrix'
              ? 'errorBearingPageUnsupported'
              : 'staleOrUnscopedResult',
          page.page.hasErrors && spec.type != 'table' && spec.type != 'matrix'
              ? 'Error-bearing pages are not supported by this visual.'
              : 'The result is stale or outside the visual authorization scope.',
        );
      }
      if (batch.rows.any((row) => row.length != batch.columns.length)) {
        return _failure<RegisteredVisualRef>(
          'malformedResult',
          'The result page has invalid row dimensions.',
        );
      }
      final ChartVisualProjection? chartProjection;
      final EngineResult<VisualData> projected;
      if (_chartTypes.contains(spec.type)) {
        try {
          chartProjection = ChartVisualProjector.prepare(
            spec,
            page.page.requireCleanBatch(),
          );
          projected = EngineResult<VisualData>.success(
            chartProjection.toVisualData(),
          );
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
        projected = switch (spec.type) {
        // These page-aware projections preserve issue metadata. The D08
        // registry currently resolves one page and explicitly marks a cursor
        // chain incomplete; it never treats one page as a complete total.
        'table' => ErrorAwareTabularProjectors.table(
          spec,
          <ResultPageLease>[page],
          allPagesResolved: page.page.complete,
        ),
        'matrix' => ErrorAwareTabularProjectors.matrix(
          spec,
          <ResultPageLease>[page],
          allPagesResolved: page.page.complete,
        ),
          _ => projector!(spec, page.page.requireCleanBatch()),
        };
      }
      if (projected is! EngineSuccess<VisualData>) {
        final failure = (projected as EngineFailed<VisualData>).failure;
        return EngineResult<RegisteredVisualRef>.failure(failure);
      }
      final data = projected.value;
      if (!_validProjectedData(spec, data, page)) {
        return _failure<RegisteredVisualRef>(
          'invalidVisualProjection',
          'The projector returned an unsupported or incomplete visual payload.',
        );
      }

      _checkContext(context);
      final revalidated = await _withRevalidationLimit(
        resultsPort.revalidateResult(refs.single, context),
        page.expiresAt,
        context,
      );
      final publishedSpec = await currentSpecResolver(spec.id, context)
          .timeout(maxRevalidation);
      if (revalidated is! EngineSuccess<void> ||
          publishedSpec == null ||
          !_sameVisualSpec(spec, publishedSpec)) {
        return _failure<RegisteredVisualRef>(
          'resultRevoked',
          'Query authorization changed before visual publication.',
        );
      }
      final expiresAt = _earliest(page.expiresAt, context.deadlineUtc);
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
        _addTreeSelections(
          spec,
          data,
          page,
          handles,
          selectionIntents,
        );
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
        resultRefs: List<QueryResultRef>.unmodifiable(refs),
        scopeKey: scope,
      );
      _watchScope(scope, context);
      return EngineResult<RegisteredVisualRef>.success(visualRef);
    } on OperationCancelled {
      return _failure<RegisteredVisualRef>('cancelled', 'Visual preparation was cancelled.');
    } on OperationDeadlineExceeded {
      return _failure<RegisteredVisualRef>('deadlineExceeded', 'Visual preparation exceeded its deadline.');
    } on TimeoutException {
      return _failure<RegisteredVisualRef>('revalidationTimeout', 'Visual authorization timed out.');
    } catch (_) {
      return _failure<RegisteredVisualRef>(
        'authorizationUnavailable',
        'The current authorized visualization could not be prepared.',
      );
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
        _invalidate(ref.value);
        return _failure<RegisteredVisualLease>('visualExpired', 'Visual authorization expired.');
      }
      final current = await _revalidateAll(entry, context);
      if (!current) {
        _invalidate(ref.value);
        return _failure<RegisteredVisualLease>(
          'visualRevoked',
          'Current visual authorization could not be confirmed.',
        );
      }
      return EngineResult<RegisteredVisualLease>.success(entry.lease);
    } on OperationCancelled {
      _invalidate(ref.value);
      return _failure<RegisteredVisualLease>('cancelled', 'Visual resolution was cancelled.');
    } on OperationDeadlineExceeded {
      _invalidate(ref.value);
      return _failure<RegisteredVisualLease>('deadlineExceeded', 'Visual resolution exceeded its deadline.');
    } catch (_) {
      _invalidate(ref.value);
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
      return _failure<FilterIntent>('selectionUnavailable', 'Visual selection is unavailable.');
    }
    try {
      _checkContext(context);
      if (!await _revalidateAll(entry, context)) {
        _invalidate(visual.value);
        return _failure<FilterIntent>('selectionRevoked', 'Selection authorization changed.');
      }
      return EngineResult<FilterIntent>.success(selected.intent);
    } on OperationCancelled {
      return _failure<FilterIntent>('cancelled', 'Selection resolution was cancelled.');
    } on OperationDeadlineExceeded {
      return _failure<FilterIntent>('deadlineExceeded', 'Selection resolution exceeded its deadline.');
    } catch (_) {
      _invalidate(visual.value);
      return _failure<FilterIntent>('selectionRevoked', 'Selection authorization changed.');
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
      return _failure<void>('visualScopeMismatch', 'Visual scope does not match this context.');
    }
    _invalidate(ref.value);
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
    final checks = entry.resultRefs.map(
      (ref) => resultsPort
          .revalidateResult(ref, context)
          .timeout(deadline.difference(now)),
    );
    try {
      final outcomes = await Future.wait(checks).timeout(deadline.difference(now));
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
        if (page.authorizedColumnIds.contains(binding.columnId)) binding.columnId,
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
      if (filters is! List || filters.isEmpty ||
          filters.any((item) => item is! Map ||
              item['columnId'] is! String ||
              !authorized.contains(item['columnId']) ||
              item['value'] is! TypedValue ||
              item['value'] is NullValue ||
              item['value'] is BinaryValue)) {
        continue;
      }
      final elementKey = jsonEncode(<String>['node', nodeKey]);
      if (intents.values.any((existing) => existing.fields['nodeKey'] == nodeKey)) {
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

  bool _validProjectedData(VisualSpec spec, VisualData data, ResultPageLease page) {
    final schemaKey = spec.type == 'table' || spec.type == 'matrix'
        ? 'visualSchema'
        : 'chartSchema';
    final state = data.fields['state'];
    final matrixErrorBlank = spec.type == 'matrix' &&
        page.page.hasErrors &&
        state == 'partial' &&
        data.fields['complete'] == false &&
        data.fields['sourcePageCount'] == 1;
    if (data.schemaVersion != 1 ||
        data.fields['kind'] != spec.type ||
        data.fields[schemaKey] != 1 ||
        (state != 'ready' && state != 'partial' && state != 'empty') ||
        (page.page.complete && state == 'partial' && !matrixErrorBlank) ||
        (!page.page.complete && state != 'partial')) {
      return false;
    }
    if (spec.type == 'table' && page.page.hasErrors) {
      if (!_hasSafeTableIssues(data, spec, page)) return false;
    }
    return true;
  }

  bool _hasSafeTableIssues(
    VisualData data,
    VisualSpec spec,
    ResultPageLease page,
  ) {
    final rawIssues = data.fields['issues'];
    final rawRows = data.fields['rows'];
    final rawColumns = data.fields['columns'];
    if (rawIssues is! List ||
        rawIssues.length != page.page.issues.length ||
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
    final sourceIssues = page.page.issues
        .map((issue) => (issue.rowIndex, issue.columnId, issue.code))
        .toSet();
    final seen = <(int, String, String)>{};
    for (final raw in rawIssues) {
      if (raw is! Map ||
          raw.keys.length != 3 ||
          !raw.keys.toSet().containsAll(<String>{'rowIndex', 'columnId', 'code'}) ||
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
      final columns = page.page.maskedBatchForErrorAwareProcessing.columns;
      final sourceColumnIndex = columns.indexWhere((column) => column.id == columnId);
      final sourceRowIndex = rowIndex;
      if (sourceColumnIndex < 0 ||
          sourceRowIndex >= page.page.maskedBatchForErrorAwareProcessing.rows.length ||
          page.page.maskedBatchForErrorAwareProcessing.rows[sourceRowIndex]
              [sourceColumnIndex] is! NullValue) {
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

  void _watchScope(String scope, OperationContext context) {
    if (_watchers.containsKey(scope)) return;
    try {
      _watchers[scope] = resultsPort.watchRevocations(context).listen(
        (event) {
          final victims = _visuals.entries
              .where((entry) => entry.value.scopeKey == scope &&
                  entry.value.resultRefs.any((ref) => ref.value == event.ref.value))
              .map((entry) => entry.key)
              .toList(growable: false);
          for (final victim in victims) {
            _invalidate(victim);
          }
        },
        onError: (_) {
          final victims = _visuals.entries
              .where((entry) => entry.value.scopeKey == scope)
              .map((entry) => entry.key)
              .toList(growable: false);
          for (final victim in victims) {
            _invalidate(victim);
          }
          _watchers.remove(scope)?.cancel();
        },
      );
    } catch (_) {
      final victims = _visuals.entries
          .where((entry) => entry.value.scopeKey == scope)
          .map((entry) => entry.key)
          .toList(growable: false);
      for (final victim in victims) {
        _invalidate(victim);
      }
    }
  }

  void _invalidate(String visualRef) {
    final removed = _visuals.remove(visualRef);
    if (removed == null) return;
    final selections = _selections.entries
        .where((entry) => entry.value.visualRef == visualRef)
        .map((entry) => entry.key)
        .toList(growable: false);
    for (final selection in selections) {
      _selections.remove(selection);
    }
    if (!_visuals.values.any((entry) => entry.scopeKey == removed.scopeKey)) {
      _watchers.remove(removed.scopeKey)?.cancel();
    }
  }

  String _newRef(String prefix) {
    _nextRef++;
    return '$prefix-${DateTime.now().toUtc().microsecondsSinceEpoch.toRadixString(36)}-${_nextRef.toRadixString(36)}';
  }

  String _scopeKey(OperationContext context) =>
      '${context.projectId!.length}:${context.projectId}|${context.principalId!.length}:${context.principalId}|${context.roleId?.length ?? -1}:${context.roleId}|${context.modelRevision}';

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
      stamp.modelRevision == context.modelRevision;

  static bool _isLive(DateTime expiry) => expiry.isAfter(DateTime.now().toUtc());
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
        (index) => left.bindings[index].role == right.bindings[index].role &&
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
    if (value == null || value is String || value is num || value is bool || value is TypedValue) {
      return value;
    }
    throw ArgumentError('Visual specification contains an unsupported value.');
  }

  static bool _sameValue(Object? left, Object? right) {
    if (identical(left, right)) return true;
    if (left == null || right == null || left.runtimeType != right.runtimeType) {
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
    if (left is BooleanValue && right is BooleanValue) return left.value == right.value;
    if (left is IntegerValue && right is IntegerValue) return left.value == right.value;
    if (left is DecimalValue && right is DecimalValue) return left.value == right.value;
    if (left is TextValue && right is TextValue) return left.value == right.value;
    if (left is DateTimeValue && right is DateTimeValue) {
      return left.value.isAtSameMomentAs(right.value);
    }
    return left == right;
  }
}

final class _VisualEntry {
  const _VisualEntry({
    required this.lease,
    required this.spec,
    required this.context,
    required this.resultRefs,
    required this.scopeKey,
  });
  final RegisteredVisualLease lease;
  final VisualSpec spec;
  final _ContextStamp context;
  final List<QueryResultRef> resultRefs;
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
  });

  factory _ContextStamp.from(OperationContext context) => _ContextStamp(
    projectId: context.projectId,
    principalId: context.principalId,
    roleId: context.roleId,
    modelRevision: context.modelRevision,
  );

  final String? projectId;
  final String? principalId;
  final String? roleId;
  final int? modelRevision;
}

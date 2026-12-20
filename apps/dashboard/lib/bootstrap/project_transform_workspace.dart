import 'dart:async';

import 'package:dashboard_contracts/dashboard_contracts.dart';
import 'package:dashboard_query_engine/query_engine.dart';
import 'package:material_ui/material_ui.dart' hide Page;

/// Loads project metadata and asks the existing R2 registry to replay a saved
/// plan. The registry re-resolves the plan and authorizes each input before
/// issuing a derived result reference.
final class ProjectTransformReplay {
  const ProjectTransformReplay({
    required this.pipelines,
    required this.results,
  });

  final TransformPipelineRepositoryPort pipelines;
  final ErrorAwareQueryResultsPort results;

  Future<EngineResult<StoredTransformPipeline>> load(
    String pipelineId,
    OperationContext context,
  ) => pipelines.loadPipeline(pipelineId, context);

  Stream<EngineResult<QueryResultRef>> replay({
    required StoredTransformPipeline pipeline,
    required Map<String, List<QueryResultRef>> declaredInputs,
    required OperationContext context,
  }) => results.deriveAuthorized(
    pipeline.identity,
    pipeline.plan,
    declaredInputs,
    context,
  );

  Future<EngineResult<ResultPageLease>> resolveOutput(
    QueryResultRef ref,
    OperationContext context,
  ) async {
    final resolved = await results.resolveCurrentResultPage(ref, context);
    if (resolved case EngineSuccess<ResultPageLease>(:final value)) {
      if (value.ref.value != ref.value) {
        return const EngineResult.failure(
          EngineFailure(
            code: 'result.reference_unavailable',
            message: 'Current registered output is unavailable.',
          ),
        );
      }
    }
    return resolved;
  }
}

typedef ResolveTransformInputs =
    Future<Map<String, List<QueryResultRef>>?> Function(
      StoredTransformPipeline pipeline,
      OperationContext context,
    );

/// Minimal project workspace for reopening and replaying a persisted pipeline.
/// A host callback resolves user-selected inputs into current authorized
/// registry references; opaque references are never entered or displayed.
final class ProjectTransformWorkspace extends StatefulWidget {
  const ProjectTransformWorkspace({
    super.key,
    required this.replay,
    required this.newContext,
    required this.resolveInputs,
  });

  final ProjectTransformReplay replay;
  final OperationContext Function() newContext;
  final ResolveTransformInputs resolveInputs;

  @override
  State<ProjectTransformWorkspace> createState() =>
      _ProjectTransformWorkspaceState();
}

final class _ProjectTransformWorkspaceState
    extends State<ProjectTransformWorkspace> {
  final _pipelineId = TextEditingController();
  StoredTransformPipeline? _pipeline;
  final _derived = <QueryResultRef>[];
  final _outputPages = <ResultPageLease>[];
  int _outputPageStart = 0;
  OperationContext? _derivedContext;
  StreamSubscription<QueryResultRevocation>? _revocations;
  Timer? _expiryTimer;
  bool _busy = false;
  bool _revoked = false;
  String? _error;

  @override
  void dispose() {
    _pipelineId.dispose();
    unawaited(_revocations?.cancel());
    _releaseDerived();
    super.dispose();
  }

  void _releaseDerived() {
    final context = _derivedContext;
    final refs = List<QueryResultRef>.of(_derived);
    _derived.clear();
    _outputPages.clear();
    _outputPageStart = 0;
    _derivedContext = null;
    _expiryTimer?.cancel();
    _expiryTimer = null;
    unawaited(_revocations?.cancel());
    _revocations = null;
    if (context != null) {
      for (final ref in refs) {
        unawaited(_releaseSafely(ref, context));
      }
    }
  }

  Future<void> _releaseSafely(
    QueryResultRef ref,
    OperationContext context,
  ) async {
    try {
      await widget.replay.results.releaseResult(ref, context);
    } on Object {
      // A revoked or expired result has already been hidden by the registry.
    }
  }

  void _armExpiry(OperationContext context) {
    _expiryTimer?.cancel();
    final expiries = _outputPages.map((page) => page.expiresAt).toList();
    expiries.add(context.deadline);
    expiries.sort();
    final delay = expiries.first.difference(DateTime.now().toUtc());
    _expiryTimer = Timer(delay.isNegative ? Duration.zero : delay, () {
      if (!mounted) return;
      _releaseDerived();
      setState(() => _error = 'Replay access expired.');
    });
  }

  void _watchRevocations(OperationContext context) {
    unawaited(_revocations?.cancel());
    _revocations = widget.replay.results.watchRevocations(context).listen((
      event,
    ) {
      if (_derived.any((ref) => ref.value == event.ref.value)) {
        _revoked = true;
        _releaseDerived();
        if (mounted) setState(() => _error = 'Replay access was revoked.');
      }
    });
  }

  Future<void> _load() async {
    final id = _pipelineId.text.trim();
    if (id.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
      _pipeline = null;
      _releaseDerived();
    });
    try {
      final result = await widget.replay.load(id, widget.newContext());
      if (!mounted) return;
      setState(() {
        _busy = false;
        if (result is EngineSuccess<StoredTransformPipeline>) {
          _pipeline = result.value;
        } else {
          _error = 'Saved transformation is unavailable.';
        }
      });
    } on Object {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Saved transformation is unavailable.';
        });
      }
    }
  }

  Future<void> _replay() async {
    final pipeline = _pipeline;
    if (pipeline == null) return;
    if (!mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    OperationContext? context;
    Map<String, List<QueryResultRef>>? declaredInputs;
    try {
      context = widget.newContext();
      declaredInputs = await widget.resolveInputs(pipeline, context);
    } on Object {
      declaredInputs = null;
    }
    if (!mounted) return;
    if (context == null || declaredInputs == null) {
      setState(() {
        _busy = false;
        _error = 'Authorized input selection is unavailable.';
      });
      return;
    }
    final operation = context;
    _releaseDerived();
    _revoked = false;
    _watchRevocations(operation);
    try {
      var received = false;
      await for (final result in widget.replay.replay(
        pipeline: pipeline,
        declaredInputs: declaredInputs,
        context: operation,
      )) {
        if (!mounted) {
          if (result case EngineSuccess<QueryResultRef>(:final value)) {
            unawaited(_releaseSafely(value, operation));
          }
          continue;
        }
        if (result is EngineSuccess<QueryResultRef>) {
          if (_revoked) {
            unawaited(_releaseSafely(result.value, operation));
            return;
          }
          EngineResult<ResultPageLease> resolved;
          try {
            resolved = await widget.replay.resolveOutput(
              result.value,
              operation,
            );
          } on Object {
            unawaited(_releaseSafely(result.value, operation));
            rethrow;
          }
          if (!mounted) {
            unawaited(_releaseSafely(result.value, operation));
            continue;
          }
          if (_revoked ||
              resolved is! EngineSuccess<ResultPageLease> ||
              resolved.value.ref.value != result.value.value ||
              resolved.value.transformPlanIdentity?.pipelineId !=
                  pipeline.identity.pipelineId ||
              resolved.value.transformPlanIdentity?.revision !=
                  pipeline.identity.revision) {
            unawaited(_releaseSafely(result.value, operation));
            _releaseDerived();
            setState(() {
              _busy = false;
              _error = 'Replayed output is no longer authorized.';
            });
            return;
          }
          received = true;
          _derived.add(result.value);
          _outputPages.add(resolved.value);
          _derivedContext = operation;
          _armExpiry(operation);
        } else {
          _releaseDerived();
          setState(() {
            _busy = false;
            _error = 'Saved transformation could not be replayed.';
          });
          return;
        }
      }
      if (mounted && received) {
        for (final ref in List<QueryResultRef>.of(_derived)) {
          final current = await widget.replay.results.revalidateResult(
            ref,
            operation,
          );
          if (!mounted) return;
          if (current is! EngineSuccess<void>) {
            _releaseDerived();
            setState(() {
              _busy = false;
              _error = 'Replayed output is no longer authorized.';
            });
            return;
          }
        }
      }
      if (mounted) {
        if (!received) _releaseDerived();
        setState(() {
          _busy = false;
          if (!received) _error = 'Saved transformation could not be replayed.';
        });
      }
    } on Object {
      _releaseDerived();
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Saved transformation could not be replayed.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Saved transformations')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        TextField(
          controller: _pipelineId,
          decoration: const InputDecoration(labelText: 'Pipeline ID'),
          enabled: !_busy,
        ),
        const SizedBox(height: 8),
        FilledButton(
          onPressed: _busy ? null : _load,
          child: const Text('Open saved transformation'),
        ),
        if (_pipeline case final pipeline?) ...[
          const SizedBox(height: 16),
          Text('Revision ${pipeline.plan.revision}'),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: _busy ? null : _replay,
            child: const Text('Replay saved transformation'),
          ),
        ],
        if (_busy) const Center(child: CircularProgressIndicator()),
        if (_outputPages.isNotEmpty) ...[
          const Text('Authorized transformation output'),
          Text(
            'Output pages ${_outputPageStart + 1}–'
            '${(_outputPageStart + 5).clamp(0, _outputPages.length)} '
            'of ${_outputPages.length}',
          ),
          if (_outputPages.length > 5)
            Wrap(
              children: [
                TextButton(
                  onPressed: _outputPageStart == 0
                      ? null
                      : () => setState(() => _outputPageStart -= 5),
                  child: const Text('Previous output pages'),
                ),
                TextButton(
                  onPressed: _outputPageStart + 5 >= _outputPages.length
                      ? null
                      : () => setState(() => _outputPageStart += 5),
                  child: const Text('Next output pages'),
                ),
              ],
            ),
          for (final output in _outputPages.skip(_outputPageStart).take(5))
            _TransformOutputPage(lease: output),
        ],
        if (_error case final error?)
          Text(error, style: const TextStyle(color: Colors.red)),
      ],
    ),
  );
}

final class _TransformOutputPage extends StatefulWidget {
  const _TransformOutputPage({required this.lease});
  final ResultPageLease lease;

  @override
  State<_TransformOutputPage> createState() => _TransformOutputPageState();
}

final class _TransformOutputPageState extends State<_TransformOutputPage> {
  static const _pageRows = 50;
  static const _pageColumns = 32;
  int _rowStart = 0;
  int _columnStart = 0;

  @override
  Widget build(BuildContext context) {
    final lease = widget.lease;
    final page = lease.page;
    final batch = page.maskedBatchForErrorAwareProcessing;
    final columns = batch.columns
        .skip(_columnStart)
        .take(_pageColumns)
        .toList();
    final rows = batch.rows.skip(_rowStart).take(_pageRows).toList();
    final partial = !page.complete;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Output page ${lease.pageOrdinal + 1}'),
            Text(
              'Rows ${batch.rows.isEmpty ? 0 : _rowStart + 1}–'
              '${(_rowStart + rows.length).clamp(0, batch.rows.length)} '
              'of ${batch.rows.length}; columns '
              '${batch.columns.isEmpty ? 0 : _columnStart + 1}–'
              '${(_columnStart + columns.length).clamp(0, batch.columns.length)} '
              'of ${batch.columns.length}.'
              '${partial ? ' More rows may be available.' : ''}',
            ),
            if (page.hasErrors)
              Text('${page.issues.length} output cells contain masked errors.'),
            if (rows.isEmpty)
              const Text('No rows in this output page.')
            else
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  columns: columns
                      .map((column) => DataColumn(label: Text(column.name)))
                      .toList(growable: false),
                  rows: rows
                      .map(
                        (row) => DataRow(
                          cells: [
                            for (final value
                                in row.skip(_columnStart).take(_pageColumns))
                              DataCell(Text(_valueText(value))),
                          ],
                        ),
                      )
                      .toList(growable: false),
                ),
              ),
            Wrap(
              children: [
                TextButton(
                  onPressed: _rowStart == 0
                      ? null
                      : () => setState(() => _rowStart -= _pageRows),
                  child: const Text('Previous rows'),
                ),
                TextButton(
                  onPressed: _rowStart + _pageRows >= batch.rows.length
                      ? null
                      : () => setState(() => _rowStart += _pageRows),
                  child: const Text('Next rows'),
                ),
                TextButton(
                  onPressed: _columnStart == 0
                      ? null
                      : () => setState(() => _columnStart -= _pageColumns),
                  child: const Text('Previous columns'),
                ),
                TextButton(
                  onPressed: _columnStart + _pageColumns >= batch.columns.length
                      ? null
                      : () => setState(() => _columnStart += _pageColumns),
                  child: const Text('Next columns'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _valueText(TypedValue value) => switch (value) {
    NullValue() => 'NULL',
    BooleanValue(:final value) => value.toString(),
    IntegerValue(:final value) => value.toString(),
    DecimalValue(:final value) => value,
    TextValue(:final value) => value,
    DateTimeValue(:final value) => value.toIso8601String(),
    DateOnlyValue(:final value) => value,
    TimeOnlyValue(:final value) => value,
    BinaryValue(:final value) => '[${value.length} bytes]',
  };
}

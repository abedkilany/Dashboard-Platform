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
  OperationContext? _derivedContext;
  StreamSubscription<QueryResultRevocation>? _revocations;
  bool _busy = false;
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
    _derivedContext = null;
    unawaited(_revocations?.cancel());
    _revocations = null;
    if (context != null) {
      for (final ref in refs) {
        unawaited(widget.replay.results.releaseResult(ref, context));
      }
    }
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
    try {
      var received = false;
      await for (final result in widget.replay.replay(
        pipeline: pipeline,
        declaredInputs: declaredInputs,
        context: operation,
      )) {
        if (!mounted) {
          if (result case EngineSuccess<QueryResultRef>(:final value)) {
            unawaited(widget.replay.results.releaseResult(value, operation));
          }
          continue;
        }
        if (result is EngineSuccess<QueryResultRef>) {
          received = true;
          _derived.add(result.value);
          _derivedContext = operation;
        } else {
          _releaseDerived();
          setState(() {
            _busy = false;
            _error = 'Saved transformation could not be replayed.';
          });
          return;
        }
      }
      if (mounted) {
        if (received) {
          _revocations = widget.replay.results
              .watchRevocations(operation)
              .listen((event) {
                if (_derived.any((ref) => ref.value == event.ref.value)) {
                  _releaseDerived();
                  if (mounted)
                    setState(() => _error = 'Replay access was revoked.');
                }
              });
        }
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
        if (_derived.isNotEmpty)
          const Text('Transformation replayed and registered.'),
        if (_error case final error?)
          Text(error, style: const TextStyle(color: Colors.red)),
      ],
    ),
  );
}

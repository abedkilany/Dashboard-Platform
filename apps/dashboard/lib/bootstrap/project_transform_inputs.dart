import 'package:dashboard_query_engine/query_engine.dart';
import 'package:dashboard_transformation_engine/transformation_engine.dart'
    show MSourceCompiler;

/// Project-owned selection of complete registered input pages. No rows or
/// credentials are cached here; the query registry owns and reauthorizes them.
final class ProjectTransformInputs {
  ProjectTransformInputs({required this.results, required this.permissions});
  final ErrorAwareQueryResultsPort results;
  final PermissionAuthorizationPort permissions;
  final _inputs = <String, _SelectedInput>{};
  bool _closed = false;

  Map<String, String> get aliases => {
    for (final entry in _ordered.indexed)
      _alias(entry.$1): entry.$2.id,
  };

  List<_SelectedInput> get _ordered =>
      _inputs.values.toList()..sort((a, b) => a.id.compareTo(b.id));

  static String _alias(int index) => index == 0 ? 'Source' : 'Source${index + 1}';

  /// Transfers ownership only after proving the input ID is a current table
  /// grant on this exact page. Truncated inputs cannot enter a composite.
  Future<bool> adopt(
    String inputId, QueryResultRef ref, OperationContext context,
  ) async {
    if (_closed || inputId.isEmpty ||
        (_inputs.length >= 64 && !_inputs.containsKey(inputId)) ||
        context.sourceScope.length != 1) return false;
    final current = await results.resolveCurrentResultPage(ref, context);
    if (current is! EngineSuccess<ResultPageLease>) return false;
    final lease = current.value;
    if (!lease.page.complete ||
        lease.schemas.length != 1 ||
        (lease.intent != ResultReadIntent.query &&
            lease.intent != ResultReadIntent.importData)) return false;
    final schema = lease.schemas.single;
    final sourceId = schema.generation.sourceId;
    if (sourceId == null || sourceId != context.sourceScope.single) return false;
    final operation = lease.intent == ResultReadIntent.importData
        ? ReadPermissionOperations.importRead
        : ReadPermissionOperations.queryRead;
    var matched = false;
    for (final reference in schema.grants) {
      final result = await permissions.resolveCurrentGrant(
        reference, context,
      );
      context.checkActive();
      if (result is! EngineSuccess<PermissionGrantSnapshot>) return false;
      final grant = result.value;
      if (grant.ref.value != reference.value ||
          grant.session.value != schema.session.value ||
          grant.generation != schema.generation ||
          grant.principalId != context.principalId ||
          grant.roleId != context.roleId ||
          !grant.expiresAt.isAfter(DateTime.now().toUtc())) return false;
      if (grant.scope.resource.kind == ReadPermissionOperations.tableResource &&
          grant.scope.resource.id == inputId &&
          grant.scope.operations.length == 1 &&
          grant.scope.operations.single == operation) matched = true;
    }
    if (!matched || _closed ||
        await results.revalidateResult(ref, context) is! EngineSuccess<void>) {
      return false;
    }
    context.checkActive();
    if (_closed) return false;
    final columns = lease.page.maskedBatchForErrorAwareProcessing.columns;
    if (columns.isEmpty ||
        columns.map((c) => c.name).toSet().length != columns.length) return false;
    final previous = _inputs[inputId];
    if (previous != null && previous.sourceId != sourceId) return false;
    _inputs[inputId] = _SelectedInput(
      inputId, sourceId, ref, context, List<QueryColumn>.unmodifiable(columns),
    );
    if (previous != null && previous.ref.value != ref.value) {
      await _release(previous);
    }
    return true;
  }

  /// Fresh project context narrowed to the exact inputs named by the plan.
  /// A source selection never creates privileges absent in the parent scope.
  OperationContext operationFor(
    StoredTransformPipeline pipeline, OperationContext parent,
  ) {
    final sources = <String>{};
    for (final id in pipeline.plan.declaredInputs) {
      final selected = _inputs[id];
      if (selected == null || !_sameOwner(selected, parent)) {
        throw StateError('Current transformation input is unavailable.');
      }
      sources.add(selected.sourceId);
    }
    if (sources.isEmpty) throw StateError('No transformation inputs selected.');
    return _scoped(parent, sources.toList()..sort());
  }

  Future<MSourceCompiler?> compiler(OperationContext parent) async {
    final selected = _ordered;
    if (_closed || selected.isEmpty) return null;
    final columns = <String, Map<String, ColumnId>>{};
    final types = <String, Map<String, String>>{};
    final ids = <String, String>{};
    for (final entry in selected.indexed) {
      final input = entry.$2;
      if (!await _isCurrent(input, parent)) return null;
      final alias = _alias(entry.$1);
      columns[alias] = {for (final c in input.columns) c.name: c.id};
      types[alias] = {for (final c in input.columns) c.name: c.logicalType};
      ids[alias] = input.id;
    }
    return MSourceCompiler(
      columnIdsByName: columns.values.first,
      logicalTypesByName: types.values.first,
      sourceColumnIdsByName: columns,
      sourceLogicalTypesByName: types,
      sourceIdsByName: ids,
    );
  }

  Future<Map<String, List<QueryResultRef>>?> resolve(
    StoredTransformPipeline pipeline, OperationContext context,
  ) async {
    if (_closed) return null;
    final inputs = <String, List<QueryResultRef>>{};
    for (final id in pipeline.plan.declaredInputs) {
      final input = _inputs[id];
      if (input == null || !_sameOwner(input, context)) return null;
      // Do not fetch page payload here. RegisteredQueryDerivation performs
      // its row-free composite privacy/grant preflight before opening any
      // input. This resolver only returns opaque project-owned references.
      inputs[id] = [input.ref];
    }
    return inputs;
  }

  bool _sameOwner(_SelectedInput input, OperationContext parent) =>
      !_closed &&
      parent.projectId == input.owner.projectId &&
      parent.principalId == input.owner.principalId &&
      parent.roleId == input.owner.roleId &&
      parent.modelRevision == input.owner.modelRevision &&
      parent.sourceScope.contains(input.sourceId);

  Future<bool> _isCurrent(_SelectedInput input, OperationContext parent) async {
    if (!_sameOwner(input, parent)) return false;
    final result = await results.revalidateResult(
      input.ref, _scoped(parent, [input.sourceId]),
    );
    parent.checkActive();
    return result is EngineSuccess<void> && identical(_inputs[input.id], input);
  }

  Future<void> close() async {
    _closed = true;
    final inputs = _inputs.values.toList();
    _inputs.clear();
    for (final input in inputs) {
      await _release(input);
    }
  }

  Future<void> _release(_SelectedInput input) async {
    // Release never reads payloads and the original context proves ownership.
    try {
      await results.releaseResult(input.ref, input.owner);
    } on Object {
      // The registry still bounds retention by the original lease expiry.
    }
  }

  static OperationContext _scoped(OperationContext parent, List<String> sources) {
    parent.checkActive();
    if (!parent.sourceScope.toSet().containsAll(sources)) {
      throw StateError('Source scope is unavailable.');
    }
    return OperationContext(
      correlationId: parent.correlationId,
      requestId: parent.requestId,
      cancellation: parent.cancellation,
      deadline: parent.deadline,
      projectId: parent.projectId,
      principalId: parent.principalId,
      roleId: parent.roleId,
      sourceScope: List.unmodifiable(sources),
      budget: parent.budget,
      modelRevision: parent.modelRevision,
    );
  }
}

final class _SelectedInput {
  const _SelectedInput(this.id, this.sourceId, this.ref, this.owner, this.columns);
  final String id;
  final String sourceId;
  final QueryResultRef ref;
  final OperationContext owner;
  final List<QueryColumn> columns;
}

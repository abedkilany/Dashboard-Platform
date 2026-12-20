import 'dart:convert';
import 'dart:math';

import 'package:dashboard_contracts/dashboard_contracts.dart';

final class ResultOwnershipRegistry {
  final Random _random = Random.secure();
  final Map<String, _Ownership> _values = {};

  String newKey() {
    String key;
    do {
      key = base64UrlEncode(List<int>.generate(32, (_) => _random.nextInt(256)))
          .replaceAll('=', '');
    } while (_values.containsKey(key));
    return key;
  }

  EngineResult<QueryResultOwnershipRef> retain(
    ResultPageLease page,
    OperationContext context,
    String Function() newKey,
  ) {
    _values.removeWhere(
      (_, value) => !value.expiresAt.isAfter(DateTime.now().toUtc()),
    );
    if (_values.length >= 4096 ||
        context.projectId == null ||
        context.principalId == null ||
        context.modelRevision == null) {
      return _denied('result.ownership_capacity_exceeded');
    }
    final key = newKey();
    _values[key] = _Ownership(
      resultRef: page.ref.value,
      projectId: context.projectId!,
      principalId: context.principalId!,
      roleId: context.roleId,
      modelRevision: context.modelRevision!,
      sourceScope: List<String>.unmodifiable(context.sourceScope),
      expiresAt: page.expiresAt,
    );
    return EngineResult.success(QueryResultOwnershipRef(key));
  }

  EngineResult<void> release(
    QueryResultOwnershipRef ref,
    OperationContext context,
    bool Function(List<String>, List<String>) sameStrings,
  ) {
    final retained = _values[ref.value];
    if (retained == null) return const EngineResult.success(null);
    if (retained.projectId != context.projectId ||
        retained.principalId != context.principalId ||
        retained.roleId != context.roleId ||
        retained.modelRevision != context.modelRevision ||
        !sameStrings(retained.sourceScope, context.sourceScope)) {
      return _denied('result.ownership_scope_mismatch');
    }
    _values.remove(ref.value);
    return const EngineResult.success(null);
  }

  void removeForResult(String ref) =>
      _values.removeWhere((_, ownership) => ownership.resultRef == ref);

  EngineResult<T> _denied<T>(String code) => EngineResult.failure(
    EngineFailure(
      code: code,
      message: 'Current query result ownership is unavailable.',
    ),
  );
}

mixin ResultOwnershipOperations implements ErrorAwareQueryResultsPort {
  ResultOwnershipRegistry get ownershipRegistry;

  @override
  Future<EngineResult<QueryResultOwnershipRef>> retainResultOwnership(
    QueryResultRef ref,
    OperationContext context,
  ) async {
    final resolved = await resolveCurrentResultPage(ref, context);
    if (resolved is! EngineSuccess<ResultPageLease>) {
      return EngineResult<QueryResultOwnershipRef>.failure(
        (resolved as EngineFailed<ResultPageLease>).failure,
      );
    }
    return ownershipRegistry.retain(
      resolved.value,
      context,
      ownershipRegistry.newKey,
    );
  }

  @override
  Future<EngineResult<void>> releaseResultOwnership(
    QueryResultOwnershipRef ownership,
    OperationContext context,
  ) async => ownershipRegistry.release(
    ownership,
    context,
    (left, right) =>
        left.length == right.length &&
        List<bool>.generate(
          left.length,
          (i) => left[i] == right[i],
        ).every((same) => same),
  );
}

final class _Ownership {
  const _Ownership({
    required this.resultRef,
    required this.projectId,
    required this.principalId,
    required this.roleId,
    required this.modelRevision,
    required this.sourceScope,
    required this.expiresAt,
  });

  final String resultRef;
  final String projectId;
  final String principalId;
  final String? roleId;
  final int modelRevision;
  final List<String> sourceScope;
  final DateTime expiresAt;
}

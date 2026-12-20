import 'dart:async';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'catalog_access_guard.dart';
import 'catalog_discovery_service.dart';
import 'catalog_preview_guard.dart';
import 'catalog_preview_result_handoff.dart';

/// Structural injection supplied by D03's trusted query-plan registry.
typedef AuthorizeCatalogPreview =
    Future<EngineResult<AuthorizedPlan>> Function({
      required SessionRef session,
      required SourceGenerationStamp generation,
      required DatabaseId databaseId,
      required TableId tableId,
      required Projection projection,
      required PageRequest page,
      required OperationContext context,
    });

/// Bounded, single-table preview through D03's registered query-result path.
/// The raw DiscoveryPort.preview API remains fixture-only and is never used
/// here to produce a production preview result.
final class CatalogPreviewService {
  CatalogPreviewService({
    required ResolveCurrentCatalogSchema? resolveCurrentSchema,
    required CatalogAccessGuard access,
    required AuthorizeCatalogPreview? authorizeCatalogPreview,
    required ErrorAwareQueryResultsPort? queryResults,
  }) : _resolveCurrentSchema = resolveCurrentSchema,
       _access = access,
       _authorizeCatalogPreview = authorizeCatalogPreview,
       _queryResults = queryResults;

  final ResolveCurrentCatalogSchema? _resolveCurrentSchema;
  final CatalogAccessGuard _access;
  final AuthorizeCatalogPreview? _authorizeCatalogPreview;
  final ErrorAwareQueryResultsPort? _queryResults;

  CatalogPreviewGuard get _guard => CatalogPreviewGuard(
    access: _access,
    resolveCurrentSchema: _resolveCurrentSchema,
  );

  late final CatalogPreviewResultHandoff? _handoff = _queryResults == null
      ? null
      : CatalogPreviewResultHandoff(
          guard: _guard,
          queryResults: _queryResults!,
        );

  /// Authorizes and executes at most one bounded preview page, yielding its
  /// registered opaque result reference. The consumer must resolve it again
  /// at the render boundary and release it when finished.
  Stream<EngineResult<QueryResultRef>> previewAuthorized({
    required String profileId,
    required SourceGenerationStamp generation,
    required SessionRef session,
    required DatabaseId databaseId,
    required TableId tableId,
    required Projection projection,
    required PageRequest page,
    required OperationContext context,
  }) async* {
    final guard = _guard;
    final invalid = guard.validateRequest<QueryResultRef>(
      profileId: profileId,
      generation: generation,
      databaseId: databaseId,
      tableId: tableId,
      projection: projection,
      page: page,
      context: context,
    );
    if (invalid != null) {
      yield invalid;
      return;
    }
    final resolveSchema = _resolveCurrentSchema;
    final authorize = _authorizeCatalogPreview;
    final results = _queryResults;
    if (resolveSchema == null || authorize == null || results == null) {
      yield _access.rejected<QueryResultRef>('preview.authority.unavailable');
      return;
    }
    if (!await _access.currentGenerationMatches(
      profileId,
      generation,
      session,
      context,
    )) {
      yield _access.rejected<QueryResultRef>('preview.source.stale');
      return;
    }
    final grants = await guard.readPreviewGrants(
      session: session,
      generation: generation,
      databaseId: databaseId,
      tableId: tableId,
      context: context,
    );
    if (grants == null) {
      yield _access.rejected<QueryResultRef>('preview.authorization.unknown');
      return;
    }
    final schema = await guard.resolveSelectedTable(
      generation: generation,
      session: session,
      databaseId: databaseId,
      tableId: tableId,
      projection: projection,
      context: context,
    );
    if (schema == null) {
      yield _access.rejected<QueryResultRef>('preview.schema.stale');
      return;
    }
    if (!await guard.currentBindings(
      session: session,
      generation: generation,
      profileId: profileId,
      databaseId: databaseId,
      tableId: tableId,
      sourceGrant: grants.$1,
      catalogGrant: grants.$2,
      previewGrant: grants.$3,
      context: context,
    )) {
      yield _access.rejected<QueryResultRef>('preview.source.stale');
      return;
    }

    final authorized = await _safeAuthorize(
      authorize,
      session: session,
      generation: generation,
      databaseId: databaseId,
      tableId: tableId,
      projection: projection,
      page: page,
      context: context,
    );
    if (authorized is! EngineSuccess<AuthorizedPlan> ||
        authorized.value.schemaVersion != 2 ||
        authorized.value.fields.keys.toSet().difference(const <String>{
          'authorizationRef',
        }).isNotEmpty ||
        authorized.value.fields['authorizationRef'] is! String ||
        (authorized.value.fields['authorizationRef'] as String).isEmpty) {
      yield _access.rejected<QueryResultRef>('preview.authorization.unknown');
      return;
    }

    final iterator = StreamIterator<EngineResult<QueryResultRef>>(
      results.executeWithProvenance(authorized.value, context),
    );
    void cancel() => unawaited(iterator.cancel());
    context.cancellation.addListener(cancel);
    QueryResultRef? produced;
    try {
      context.checkActive();
      if (!await iterator.moveNext()) {
        yield _access.rejected<QueryResultRef>('preview.provider.failed');
        return;
      }
      context.checkActive();
      final item = iterator.current;
      if (item is EngineFailed<QueryResultRef>) {
        yield _access.rejected<QueryResultRef>('preview.provider.failed');
        return;
      }
      final ref = (item as EngineSuccess<QueryResultRef>).value;
      produced = ref;
      final lease = await _handoff!.resolveAndValidate(
        ref: ref,
        session: session,
        generation: generation,
        profileId: profileId,
        databaseId: databaseId,
        tableId: tableId,
        projection: projection,
        page: page,
        requestedCursor: page.cursor,
        schemaRevision: schema.revision,
        sourceGrant: grants.$1,
        catalogGrant: grants.$2,
        previewGrant: grants.$3,
        context: context,
      );
      if (lease == null) {
        await results.releaseResult(ref, context);
        produced = null;
        yield _access.rejected<QueryResultRef>('preview.result.invalid');
        return;
      }
      yield EngineResult<QueryResultRef>.success(ref);
      produced = null; // Ownership transfers to the render boundary.
    } on OperationCancelled {
      yield _access.rejected<QueryResultRef>('operation.cancelled');
    } on OperationDeadlineExceeded {
      yield _access.rejected<QueryResultRef>('operation.deadline');
    } catch (_) {
      yield _access.rejected<QueryResultRef>('preview.provider.failed');
    } finally {
      context.cancellation.removeListener(cancel);
      await iterator.cancel();
      if (produced != null) {
        await results.releaseResult(produced!, context);
      }
    }
  }

  /// Trusted render-boundary lookup, with current grants/schema rechecked.
  Future<EngineResult<ResultPageLease>> resolvePreviewResult({
    required QueryResultRef ref,
    required String profileId,
    required SourceGenerationStamp generation,
    required SessionRef session,
    required DatabaseId databaseId,
    required TableId tableId,
    required Projection projection,
    required PageRequest page,
    required OperationContext context,
  }) async {
    final invalid = _guard.validateRequest<ResultPageLease>(
      profileId: profileId,
      generation: generation,
      databaseId: databaseId,
      tableId: tableId,
      projection: projection,
      page: page,
      context: context,
    );
    if (invalid != null) return invalid;
    final handoff = _handoff;
    if (handoff == null) {
      return _access.rejected<ResultPageLease>('preview.authority.unavailable');
    }
    final grants = await _guard.readPreviewGrants(
      session: session,
      generation: generation,
      databaseId: databaseId,
      tableId: tableId,
      context: context,
    );
    if (grants == null) {
      await handoff.release(ref, context);
      return _access.rejected<ResultPageLease>('preview.authorization.unknown');
    }
    final schema = await _guard.resolveSelectedTable(
      generation: generation,
      session: session,
      databaseId: databaseId,
      tableId: tableId,
      projection: projection,
      context: context,
    );
    if (schema == null) {
      await handoff.release(ref, context);
      return _access.rejected<ResultPageLease>('preview.schema.stale');
    }
    final lease = await handoff.resolveAndValidate(
      ref: ref,
      session: session,
      generation: generation,
      profileId: profileId,
      databaseId: databaseId,
      tableId: tableId,
      projection: projection,
      page: page,
      requestedCursor: page.cursor,
      schemaRevision: schema.revision,
      sourceGrant: grants.$1,
      catalogGrant: grants.$2,
      previewGrant: grants.$3,
      context: context,
    );
    if (lease == null) {
      await handoff.release(ref, context);
      return _access.rejected<ResultPageLease>('preview.result.invalid');
    }
    return EngineResult<ResultPageLease>.success(lease);
  }

  Stream<QueryResultRevocation> watchPreviewRevocations(
    QueryResultRef ref,
    OperationContext context,
  ) async* {
    final handoff = _handoff;
    if (handoff == null) return;
    yield* handoff.watchRevocations(ref, context);
  }

  Future<EngineResult<void>> releasePreviewResult(
    QueryResultRef ref,
    OperationContext context,
  ) async =>
      _handoff?.release(ref, context) ??
      _access.rejected<void>('preview.authority.unavailable');

  /// Legacy raw batches are fixture-only and fail closed in production.
  Stream<EngineResult<QueryBatch>> preview({
    required String profileId,
    required SourceGenerationStamp generation,
    required SessionRef session,
    required DatabaseId databaseId,
    required TableId tableId,
    required Projection projection,
    required PageRequest page,
    required OperationContext context,
  }) async* {
    final invalid = _guard.validateRequest<QueryBatch>(
      profileId: profileId,
      generation: generation,
      databaseId: databaseId,
      tableId: tableId,
      projection: projection,
      page: page,
      context: context,
    );
    if (invalid != null) {
      yield invalid;
      return;
    }
    yield _access.rejected<QueryBatch>('preview.authority.unavailable');
  }

  Future<EngineResult<AuthorizedPlan>> _safeAuthorize(
    AuthorizeCatalogPreview authorize, {
    required SessionRef session,
    required SourceGenerationStamp generation,
    required DatabaseId databaseId,
    required TableId tableId,
    required Projection projection,
    required PageRequest page,
    required OperationContext context,
  }) async {
    try {
      context.checkActive();
      return await authorize(
        session: session,
        generation: generation,
        databaseId: databaseId,
        tableId: tableId,
        projection: projection,
        page: page,
        context: context,
      );
    } catch (_) {
      return _access.rejected<AuthorizedPlan>('preview.authorization.unknown');
    }
  }
}

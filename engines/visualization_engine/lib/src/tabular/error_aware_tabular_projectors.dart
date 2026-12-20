import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'tabular_visual_projectors.dart';

/// Pure projections over pages already resolved by the injected D03 registry.
/// This helper does not grant authority or prove that callers revalidated refs.
abstract final class ErrorAwareTabularProjectors {
  static const maximumPages = 256;
  static const maximumRows = 1000;
  static const maximumColumns = ErrorAwareResultPage.maxColumns;
  static const maximumBytes = 2 * 1024 * 1024;
  static const maximumIssues = 4096;

  /// Combines a bounded page set without losing conversion/operator issues.
  /// [allPagesResolved] must come from the trusted pagination flow. Only a
  /// cursor chain with continuation on every predecessor and a complete last
  /// page may claim complete; false always forces a partial visual state.
  static EngineResult<VisualData> table(
    VisualSpec spec,
    List<ResultPageLease> pages, {
    required bool allPagesResolved,
  }) {
    final failure = _validate(spec, pages);
    if (failure != null) return EngineResult<VisualData>.failure(failure);

    final columnIds = spec.bindings.map((binding) => binding.columnId).toSet();
    if (columnIds.length != spec.bindings.length || columnIds.isEmpty) {
      return _visualFailure(
        'invalid_table_bindings',
        'Table bindings are invalid.',
      );
    }
    final combined = _combine(pages, columnIds);
    if (combined is EngineFailed<_CombinedPages>) {
      return EngineResult<VisualData>.failure(combined.failure);
    }
    final pageSet = (combined as EngineSuccess<_CombinedPages>).value;
    final result = TabularVisualProjectors.table(spec, pageSet.batch);
    if (result is! EngineSuccess<VisualData>) return result;

    final complete =
        allPagesResolved && pageSet.completePageChain && !pageSet.wasCapped;
    final fields = Map<String, Object?>.of(result.value.fields)
      ..['state'] = complete
          ? (pageSet.batch.rows.isEmpty ? 'empty' : 'ready')
          : 'partial'
      ..['complete'] = complete
      ..['wasCapped'] = pageSet.wasCapped
      ..['sourcePageCount'] = pageSet.pages.length
      ..['issues'] = pageSet.issues;
    return EngineResult<VisualData>.success(
      VisualData(schemaVersion: 1, fields: Map.unmodifiable(fields)),
    );
  }

  /// Matrix totals are never published from an incomplete page set or a page
  /// with masked errors. Such cases return a blank, explicit partial DTO.
  static EngineResult<VisualData> matrix(
    VisualSpec spec,
    List<ResultPageLease> pages, {
    required bool allPagesResolved,
  }) {
    final failure = _validate(spec, pages);
    if (failure != null) return EngineResult<VisualData>.failure(failure);

    final columnIds = spec.bindings.map((binding) => binding.columnId).toSet();
    if (columnIds.length != spec.bindings.length || columnIds.isEmpty) {
      return _visualFailure(
        'invalid_matrix_bindings',
        'Matrix bindings are invalid.',
      );
    }
    final combined = _combine(pages, columnIds);
    if (combined is EngineFailed<_CombinedPages>) {
      return EngineResult<VisualData>.failure(combined.failure);
    }
    final pageSet = (combined as EngineSuccess<_CombinedPages>).value;
    final complete =
        allPagesResolved &&
        pageSet.completePageChain &&
        !pageSet.wasCapped &&
        pageSet.issues.isEmpty;
    if (!complete) {
      return EngineResult<VisualData>.success(
        VisualData(
          schemaVersion: 1,
          fields: Map<String, Object?>.unmodifiable(<String, Object?>{
            'visualSchema': 1,
            'kind': 'matrix',
            'state': 'partial',
            'complete': false,
            'issues': pageSet.issues,
            'sourcePageCount': pageSet.pages.length,
          }),
        ),
      );
    }
    final result = TabularVisualProjectors.matrix(spec, pageSet.batch);
    if (result is! EngineSuccess<VisualData>) return result;
    final fields = Map<String, Object?>.of(result.value.fields)
      ..['issues'] = const <Object?>[]
      ..['sourcePageCount'] = pageSet.pages.length;
    return EngineResult<VisualData>.success(
      VisualData(schemaVersion: 1, fields: Map.unmodifiable(fields)),
    );
  }

  static EngineFailure? _validate(
    VisualSpec spec,
    List<ResultPageLease> pages,
  ) {
    if (pages.isEmpty || pages.length > maximumPages) {
      return EngineFailure(
        code: 'invalid_page_count',
        message: 'Tabular page count is invalid.',
      );
    }
    if (spec.type != 'table' && spec.type != 'matrix') {
      return EngineFailure(
        code: 'invalid_visual_type',
        message: 'Expected table or matrix.',
      );
    }
    final first = pages.first;
    final isDerived = first.parentResults.isNotEmpty;
    if ((isDerived && first.transformPlanIdentity == null) ||
        (!isDerived && first.queryPlanIdentity == null)) {
      return EngineFailure(
        code: 'missing_page_plan_identity',
        message: 'Pages require a registered query or transform identity.',
      );
    }
    final refs = <String>{};
    for (var index = 0; index < pages.length; index++) {
      final lease = pages[index];
      if (!refs.add(lease.ref.value) ||
          lease.projectId != first.projectId ||
          lease.principalId != first.principalId ||
          lease.roleId != first.roleId ||
          lease.modelRevision != first.modelRevision ||
          lease.intent != ResultReadIntent.query ||
          lease.intent != first.intent ||
          lease.queryPlanIdentity?.planId != first.queryPlanIdentity?.planId ||
          lease.queryPlanIdentity?.revision !=
              first.queryPlanIdentity?.revision ||
          lease.queryPlanIdentity?.schemaFingerprint !=
              first.queryPlanIdentity?.schemaFingerprint ||
          lease.transformPlanIdentity?.pipelineId !=
              first.transformPlanIdentity?.pipelineId ||
          lease.transformPlanIdentity?.revision !=
              first.transformPlanIdentity?.revision ||
          lease.transformPlanIdentity?.schemaVersion !=
              first.transformPlanIdentity?.schemaVersion ||
          !_sameParentResults(lease.parentResults, first.parentResults) ||
          lease.pageOrdinal != index ||
          (index > 0 &&
              (first.executionId == null ||
                  lease.executionId != first.executionId ||
                  lease.requestedCursor !=
                      pages[index - 1]
                          .page
                          .maskedBatchForErrorAwareProcessing
                          .continuation)) ||
          (pages.length > 1 &&
              (first.executionId == null ||
                  lease.executionId != first.executionId)) ||
          !_sameSchemas(lease.schemas, first.schemas) ||
          lease.page.maskedBatchForErrorAwareProcessing.columns.any(
            (column) => !lease.authorizedColumnIds.contains(column.id),
          )) {
        return EngineFailure(
          code: 'incompatible_page_lease',
          message:
              'Pages must be unique, scoped and bound to authorized columns.',
        );
      }
    }
    return null;
  }

  static bool _sameParentResults(
    List<QueryResultRef> left,
    List<QueryResultRef> right,
  ) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      if (left[index].value != right[index].value) return false;
    }
    return true;
  }

  static EngineResult<_CombinedPages> _combine(
    List<ResultPageLease> pages,
    Set<ColumnId> bindingIds,
  ) {
    final firstBatch = pages.first.page.maskedBatchForErrorAwareProcessing;
    if (firstBatch.columns.isEmpty ||
        firstBatch.columns.length > maximumColumns ||
        bindingIds.any(
          (id) =>
              !pages.first.authorizedColumnIds.contains(id) ||
              !firstBatch.columns.any((column) => column.id == id),
        )) {
      return _failure(
        'invalid_page_columns',
        'Page columns exceed table scope.',
      );
    }
    final expectedSchema = firstBatch.columns
        .map((column) => (column.id, column.name, column.logicalType))
        .toList(growable: false);
    var totalBytes = 0;
    var totalRows = 0;
    final rows = <List<TypedValue>>[];
    final issues = <Object?>[];
    final warnings = <String>[];
    var capped = false;
    for (final lease in pages) {
      final page = lease.page;
      final batch = page.maskedBatchForErrorAwareProcessing;
      final schema = batch.columns
          .map((column) => (column.id, column.name, column.logicalType))
          .toList(growable: false);
      if (schema.length != expectedSchema.length ||
          List<bool>.generate(
            schema.length,
            (index) => schema[index] != expectedSchema[index],
          ).contains(true) ||
          bindingIds.any((id) => !lease.authorizedColumnIds.contains(id))) {
        return _failure('page_schema_changed', 'Page schemas do not match.');
      }
      totalBytes += page.measuredBytes;
      if (totalBytes > maximumBytes) {
        return _failure(
          'page_set_too_large',
          'Combined page byte budget exceeded.',
        );
      }
      totalRows += batch.rows.length;
      if (totalRows > maximumRows) capped = true;
      final keep = (maximumRows - rows.length)
          .clamp(0, batch.rows.length)
          .toInt();
      rows.addAll(batch.rows.take(keep));
      for (final issue in page.issues) {
        if (issues.length == maximumIssues) {
          return _failure(
            'too_many_cell_issues',
            'Combined issue limit exceeded.',
          );
        }
        if (issue.rowIndex < keep && bindingIds.contains(issue.columnId)) {
          issues.add(
            Map<String, Object?>.unmodifiable(<String, Object?>{
              'rowIndex': rows.length - keep + issue.rowIndex,
              'columnId': issue.columnId,
              'code': issue.code,
            }),
          );
        }
      }
      for (final warning in batch.warnings) {
        if (warnings.length < 32 && !warnings.contains(warning)) {
          warnings.add(warning);
        }
      }
    }
    final completePageChain = _completePageChain(pages);
    final incomplete = !completePageChain || capped;
    final batch = QueryBatch(
      columns: firstBatch.columns,
      rows: rows,
      partial: incomplete,
      warnings: warnings,
    );
    return EngineResult<_CombinedPages>.success(
      _CombinedPages(
        pages: List<ResultPageLease>.unmodifiable(pages),
        batch: batch,
        issues: List<Object?>.unmodifiable(issues),
        wasCapped: capped,
        completePageChain: completePageChain,
      ),
    );
  }

  static EngineResult<_CombinedPages> _failure(String code, String message) =>
      EngineResult<_CombinedPages>.failure(
        EngineFailure(code: code, message: message),
      );

  static EngineResult<VisualData> _visualFailure(String code, String message) =>
      EngineResult<VisualData>.failure(
        EngineFailure(code: code, message: message),
      );

  static bool _completePageChain(List<ResultPageLease> pages) {
    for (var index = 0; index < pages.length - 1; index++) {
      final batch = pages[index].page.maskedBatchForErrorAwareProcessing;
      if (batch.continuation == null ||
          pages[index + 1].requestedCursor != batch.continuation ||
          pages[index + 1].pageOrdinal != index + 1 ||
          pages[index + 1].executionId != pages.first.executionId) {
        return false;
      }
    }
    return pages.last.page.complete;
  }

  static bool _sameSchemas(
    List<ResultSchemaProvenance> left,
    List<ResultSchemaProvenance> right,
  ) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      final a = left[index];
      final b = right[index];
      if (a.session.value != b.session.value ||
          a.generation.projectId != b.generation.projectId ||
          a.generation.profileId != b.generation.profileId ||
          a.generation.incarnationId != b.generation.incarnationId ||
          a.generation.profileRevision != b.generation.profileRevision ||
          a.generation.sourceId != b.generation.sourceId ||
          a.databaseId != b.databaseId ||
          a.schemaRevision != b.schemaRevision ||
          a.schemaFingerprint != b.schemaFingerprint ||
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
}

final class _CombinedPages {
  const _CombinedPages({
    required this.pages,
    required this.batch,
    required this.issues,
    required this.wasCapped,
    required this.completePageChain,
  });

  final List<ResultPageLease> pages;
  final QueryBatch batch;
  final List<Object?> issues;
  final bool wasCapped;
  final bool completePageChain;
}

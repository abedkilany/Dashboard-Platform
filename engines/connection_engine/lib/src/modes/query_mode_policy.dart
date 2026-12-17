/// Execution mode is explicit so import and live query cannot share policy by
/// accident. Composite mode is a coordinator over separately authorized sources.
enum QueryExecutionMode { import, directQuery, composite }

final class ModeRequest {
  const ModeRequest({required this.mode, required this.readOnly,
    required this.grantActive, required this.generationCurrent,
    required this.privacyApproved, required this.sourceCount});
  final QueryExecutionMode mode;
  final bool readOnly, grantActive, generationCurrent, privacyApproved;
  final int sourceCount;
}

/// Fail-closed checks that are common to source execution modes.
final class QueryModePolicy {
  const QueryModePolicy();

  void validate(ModeRequest request) {
    if (!request.readOnly || !request.grantActive ||
        !request.generationCurrent || request.sourceCount < 1) {
      throw const ModeDenied('Source access is not currently authorized.');
    }
    switch (request.mode) {
      case QueryExecutionMode.import:
      case QueryExecutionMode.directQuery:
        if (request.sourceCount != 1) {
          throw const ModeDenied('Single-source mode requires one source.');
        }
      case QueryExecutionMode.composite:
        if (request.sourceCount < 2 || !request.privacyApproved) {
          throw const ModeDenied('Composite privacy scope is not approved.');
        }
    }
  }
}

final class ModeDenied implements Exception {
  const ModeDenied(this.safeMessage);
  final String safeMessage;
  @override
  String toString() => safeMessage;
}

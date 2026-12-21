import 'package:dashboard_contracts/dashboard_contracts.dart';

/// D08 can compare the D01 generation stamps, but cannot establish query
/// authorization. That is reserved for D03's public bounded-result handoff.
abstract final class VisualGenerationGate {
  static bool matchesCurrent(
    SourceGenerationStamp? observed,
    SourceGenerationStamp? current,
  ) {
    if (observed == null || current == null) return false;
    if (observed.projectId.isEmpty ||
        observed.profileId.isEmpty ||
        observed.incarnationId.isEmpty ||
        observed.profileRevision < 1) {
      return false;
    }
    return observed == current;
  }

  /// Fail closed until D03 supplies its frozen authorization/provenance handoff.
  static EngineResult<VisualData>
  rejectUnverifiedBatch() => const EngineResult<VisualData>.failure(
    EngineFailure(
      code: 'authorizedBatchRequired',
      message:
          'D08 requires the D03 current-generation authorized batch handoff.',
    ),
  );
}

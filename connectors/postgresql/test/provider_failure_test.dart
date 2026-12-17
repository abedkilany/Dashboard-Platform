import 'package:flutter_test/flutter_test.dart';

import '../lib/src/provider_failure.dart';

void main() {
  test('failure code is stable and excludes untrusted provider text', () {
    const failure = ProviderFailure(ProviderFailureKind.tlsCertificate);

    expect(failure.code, 'postgresql.tlsCertificate');
    expect(failure.retryable, isFalse);
  });

  test('cancellation and deadline remain distinct categories', () {
    const cancelled = ProviderFailure(ProviderFailureKind.cancelled);
    const expired = ProviderFailure(ProviderFailureKind.deadlineExceeded);

    expect(cancelled.code, isNot(expired.code));
  });
}

typedef CancellationListener = void Function();

/// Cooperative cancellation signal for an in-flight operation.
final class CancellationToken {
  bool _isCancelled = false;
  final Set<CancellationListener> _listeners = <CancellationListener>{};

  bool get isCancelled => _isCancelled;

  void throwIfCancelled() {
    if (_isCancelled) throw const OperationCancelled();
  }

  void addListener(CancellationListener listener) {
    if (_isCancelled) {
      listener();
    } else {
      _listeners.add(listener);
    }
  }

  void removeListener(CancellationListener listener) =>
      _listeners.remove(listener);

  void cancel() {
    if (_isCancelled) return;
    _isCancelled = true;
    final listeners = List<CancellationListener>.of(_listeners);
    _listeners.clear();
    for (final listener in listeners) {
      listener();
    }
  }
}

final class OperationCancelled implements Exception {
  const OperationCancelled();
  @override
  String toString() => 'Operation cancelled';
}

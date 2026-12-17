final class MatrixProjectionException implements Exception {
  const MatrixProjectionException(this.message);

  final String message;

  @override
  String toString() => 'MatrixProjectionException: $message';
}

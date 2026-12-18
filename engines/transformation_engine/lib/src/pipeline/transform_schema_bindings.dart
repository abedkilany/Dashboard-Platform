import 'package:dashboard_contracts/dashboard_contracts.dart';

/// Fail-closed source schema binding checks shared by validation and folding.
abstract final class TransformSchemaBindings {
  static String? validate(
    TransformPlan plan,
    Map<String, SchemaSnapshot> declaredInputSchemas,
    OperationContext context,
  ) {
    final expected = plan.declaredInputs.toSet();
    final actual = declaredInputSchemas.keys.toSet();
    if (expected.length != plan.declaredInputs.length ||
        actual.length != declaredInputSchemas.length ||
        expected.length != actual.length ||
        !expected.containsAll(actual)) {
      return 'transform.inputSchemaMismatch';
    }
    for (final entry in declaredInputSchemas.entries) {
      context.checkActive();
      final snapshot = entry.value;
      if (snapshot.columns.length > 10000 ||
          snapshot.tables.length > 10000 ||
          snapshot.nextCursor != null) {
        return 'transform.schemaIncomplete';
      }
      final seen = <String>{};
      for (final column in snapshot.columns) {
        if (column.id.isEmpty || !seen.add(column.id)) {
          return 'transform.schemaInvalid';
        }
      }
    }
    return null;
  }
}

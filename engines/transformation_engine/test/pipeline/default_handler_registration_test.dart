import 'package:dashboard_transformation_engine/src/pipeline/structured_transformation_engine.dart';
import 'package:test/test.dart';

void main() {
  test('default composition registers page-producing handlers', () {
    final engine = StructuredTransformationEngine.withDefaultHandlers();

    expect(engine.handlers, contains('selectColumns'));
    expect(engine.handlers, contains('splitColumn'));
    expect(engine.handlers, isNot(contains('profile')));
  });
}

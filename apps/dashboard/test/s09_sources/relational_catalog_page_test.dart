// Authored boundary tests for the provider-host catalog page decoder.
import 'package:dashboard_app/bootstrap/project_relational_source.dart';
import 'package:test/test.dart';

void main() {
  const codec = RelationalCatalogHostPageCodec();
  const fingerprint =
      'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

  test('accepts a bounded page with a contiguous continuation offset', () {
    final page = codec.decode(
      _response(
        objects: const [
          {'name': 'orders', 'kind': 'table'},
          {'name': 'regions', 'kind': 'table'},
        ],
        nextOffset: 2,
      ),
      offset: 0,
      limit: 2,
    );

    expect(page, isNotNull);
    expect(page!.objects.map((object) => object.name), ['orders', 'regions']);
    expect(page.nextOffset, 2);
    expect(page.fingerprint, fingerprint);
  });

  test('rejects repeated, malformed and over-limit objects', () {
    final duplicate = codec.decode(
      _response(
        objects: const [
          {'name': 'orders', 'kind': 'table'},
          {'name': 'orders', 'kind': 'table'},
        ],
        nextOffset: 2,
      ),
      offset: 0,
      limit: 2,
    );
    final malformed = codec.decode(
      _response(
        objects: const [
          {'name': 'bad\nname', 'kind': 'table'},
        ],
        nextOffset: null,
        total: 1,
      ),
      offset: 0,
      limit: 2,
    );
    final tooMany = codec.decode(
      _response(
        objects: const [
          {'name': 'orders', 'kind': 'table'},
          {'name': 'regions', 'kind': 'table'},
        ],
        nextOffset: 2,
      ),
      offset: 0,
      limit: 1,
    );

    expect(duplicate, isNull);
    expect(malformed, isNull);
    expect(tooMany, isNull);
  });

  test('rejects discontinuous or inconsistent continuation values', () {
    final offsetMismatch = codec.decode(
      _response(
        objects: const [
          {'name': 'orders', 'kind': 'table'},
        ],
        nextOffset: 3,
      ),
      offset: 0,
      limit: 2,
    );
    final earlyEnd = codec.decode(
      _response(
        objects: const [
          {'name': 'orders', 'kind': 'table'},
        ],
        nextOffset: null,
        total: 2,
      ),
      offset: 0,
      limit: 2,
    );

    expect(offsetMismatch, isNull);
    expect(earlyEnd, isNull);
  });
}

Map<String, Object?> _response({
  required List<Object?> objects,
  required int? nextOffset,
  int total = 4,
}) => {
  'schemaVersion': 1,
  'fingerprint':
      'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
  'total': total,
  'objects': objects,
  'nextOffset': nextOffset,
};

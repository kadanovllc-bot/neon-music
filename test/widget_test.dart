import 'package:flutter_test/flutter_test.dart';
import '../lib/music_catalog.dart';

void main() {
  test('music catalog starts with no unconfigured providers', () {
    final catalog = MusicCatalogRepository();
    expect(catalog.sources, isEmpty);
  });

  test('empty catalog search returns no tracks', () async {
    final catalog = MusicCatalogRepository();
    final results = await catalog.search(
      const MusicSearchQuery(text: 'test'),
    );
    expect(results, isEmpty);
  });
}

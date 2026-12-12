import 'package:campus_vault/features/pdf_tools/pdf_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PdfService.parsePageRanges', () {
    List<int> parse(String s, int count) =>
        PdfService.parsePageRanges(s, pageCount: count);

    test('single pages and ranges, converted to 0-based', () {
      expect(parse('1-3, 5', 10), [0, 1, 2, 4]);
    });

    test('preserves input order across tokens', () {
      expect(parse('5, 1-2', 10), [4, 0, 1]);
    });

    test('de-duplicates overlapping selections', () {
      expect(parse('1-3, 2-4', 10), [0, 1, 2, 3]);
    });

    test('clamps out-of-range pages to the document', () {
      expect(parse('8-12', 10), [7, 8, 9]);
    });

    test('handles reversed ranges', () {
      expect(parse('3-1', 10), [0, 1, 2]);
    });

    test('ignores garbage tokens', () {
      expect(parse('abc, 2, ??', 10), [1]);
    });

    test('returns empty when nothing valid', () {
      expect(parse('', 10), isEmpty);
      expect(parse('99', 10), isEmpty);
    });

    test('accepts spaces and typographic dashes inside ranges', () {
      expect(parse('1 - 3, 5 – 6, 8—9', 10), [0, 1, 2, 4, 5, 7, 8]);
    });

    test('large ranges are bounded before iterating', () {
      expect(parse('1-999999999999', 3), [0, 1, 2]);
      expect(parse('999999999999-9999999999999', 3), isEmpty);
    });

    test('overflowing numbers and empty documents do not throw', () {
      expect(parse('999999999999999999999999999999, 2', 3), [1]);
      expect(parse('1-3', 0), isEmpty);
      expect(parse('0, 0-0', 3), isEmpty);
    });

    test('accepts space- and comma-separated input', () {
      expect(parse('1 2   4', 10), [0, 1, 3]);
    });
  });
}

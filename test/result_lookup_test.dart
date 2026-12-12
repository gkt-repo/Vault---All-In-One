import 'package:campus_vault/features/college/college_models.dart';
import 'package:campus_vault/features/college/result_lookup.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('accepts a supported NIT Hamirpur roll-number prefix', () {
    for (final (input, expectedYear, expectedRoll) in [
      (' 24bcs001 ', '24', '24BCS001'),
      ('26bcs001', '26', '26BCS001'),
      ('27bma005', '27', '27BMA005'),
    ]) {
      final result = resolveNithResult(input);
      expect(result.status, ResultLookupStatus.yearLink);
      expect(result.officialUrl, 'http://results.nith.ac.in/');
      expect(result.year, expectedYear);
      expect(result.rollNumber, expectedRoll);
    }
  });

  test('rejects a missing or unsupported roll-number prefix', () {
    expect(
      resolveNithResult('xyz').status,
      ResultLookupStatus.invalidRollNumber,
    );
    expect(
      resolveNithResult('17bcs001').status,
      ResultLookupStatus.invalidRollNumber,
    );
  });
}

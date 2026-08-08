import 'package:campus_vault/features/college/college_models.dart';
import 'package:campus_vault/features/college/result_lookup.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('accepts a supported NIT Hamirpur roll-number prefix', () {
    final result = resolveNithResult(' 24bcs001 ');
    expect(result.status, ResultLookupStatus.yearLink);
    expect(
      result.officialUrl,
      'http://results.nith.ac.in/',
    );
    expect(result.year, '24');
    expect(result.rollNumber, '24BCS001');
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

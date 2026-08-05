import 'college_models.dart';

/// Resolves a roll number to the year link on the official results portal.
ResultLookupResponse resolveNithResult(String rawRollNumber) {
  final rollNumber = rawRollNumber.replaceAll(RegExp(r'\s+'), '').toUpperCase();
  if (rollNumber.length < 4 ||
      !nitHamirpur.resultRoute.validPrefixes.any(rollNumber.startsWith)) {
    return ResultLookupResponse(
      status: ResultLookupStatus.invalidRollNumber,
      officialUrl: nitHamirpur.resultRoute.officialUrl,
      year: '',
      rollNumber: rollNumber,
      message: 'Enter a valid NIT Hamirpur roll number to continue.',
    );
  }
  return ResultLookupResponse(
    status: ResultLookupStatus.yearLink,
    officialUrl: nitHamirpur.resultRoute.urlForYear(rollNumber.substring(0, 2)),
    year: rollNumber.substring(0, 2),
    rollNumber: rollNumber,
    message: 'Opening the result link for batch ${rollNumber.substring(0, 2)}…',
  );
}

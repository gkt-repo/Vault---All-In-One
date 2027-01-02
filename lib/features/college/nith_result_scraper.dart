import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'college_models.dart';

enum NithScrapeStatus { found, notFound, parseError, networkError }

class ParsedNithResult {
  final String rollNo;
  final String name;
  final double cgpa;
  final double sgpa;
  final int semester;
  final List<SubjectGrade> subjects;
  final List<SemesterResult> pastSemesters;

  const ParsedNithResult({
    required this.rollNo,
    required this.name,
    required this.cgpa,
    required this.sgpa,
    required this.semester,
    required this.subjects,
    required this.pastSemesters,
  });

  Map<String, dynamic> toCachePayload() => {
    'rollNo': rollNo,
    'name': name,
    'cgpa': cgpa,
    'sgpa': sgpa,
    'semester': semester,
    'subjects': subjects.map((s) => s.toJson()).toList(),
    'pastSemesters': pastSemesters.map((s) => s.toJson()).toList(),
  };

  CachedStudentResult toCachedStudentResult({
    ResultRanking rankings = const ResultRanking(branchRank: 0, yearRank: 0),
    String? branch,
    String? programme,
    String? batch,
  }) {
    final inferred = inferNithRollMeta(rollNo);
    return CachedStudentResult(
      rollNo: rollNo,
      name: name,
      branch: branch ?? inferred.branch,
      programme: programme ?? inferred.programme,
      batch: batch ?? inferred.batch,
      latestSemester: semester,
      cgpa: cgpa,
      sgpa: sgpa,
      rankings: rankings,
      semesterResults: pastSemesters,
    );
  }
}

class NithScrapeOutcome {
  final NithScrapeStatus status;
  final ParsedNithResult? result;
  final String? message;
  final String? rawHtml;
  final String? baseUrl;

  const NithScrapeOutcome._({
    required this.status,
    this.result,
    this.message,
    this.rawHtml,
    this.baseUrl,
  });

  const NithScrapeOutcome.found(
    ParsedNithResult result, {
    String? rawHtml,
    String? baseUrl,
  }) : this._(
         status: NithScrapeStatus.found,
         result: result,
         rawHtml: rawHtml,
         baseUrl: baseUrl,
       );

  NithScrapeOutcome withSource({String? rawHtml, String? baseUrl}) =>
      NithScrapeOutcome._(
        status: status,
        result: result,
        message: message,
        rawHtml: rawHtml ?? this.rawHtml,
        baseUrl: baseUrl ?? this.baseUrl,
      );

  const NithScrapeOutcome.notFound([String? message])
    : this._(status: NithScrapeStatus.notFound, message: message);

  const NithScrapeOutcome.parseError([String? message])
    : this._(status: NithScrapeStatus.parseError, message: message);

  const NithScrapeOutcome.networkError([String? message])
    : this._(status: NithScrapeStatus.networkError, message: message);
}

class NithRollMeta {
  final String batch;
  final String programme;
  final String branch;

  const NithRollMeta({
    required this.batch,
    required this.programme,
    required this.branch,
  });
}

const List<({String code, String programme, String branch})> _nithBranchMap = [
  (code: 'BCHE', programme: 'B.Tech', branch: 'Chemical Engineering'),
  (code: 'MECS', programme: 'M.Tech', branch: 'Computer Science & Engineering'),
  (
    code: 'MECE',
    programme: 'M.Tech',
    branch: 'Electronics & Communication Engineering',
  ),
  (code: 'BCE', programme: 'B.Tech', branch: 'Civil Engineering'),
  (code: 'BEE', programme: 'B.Tech', branch: 'Electrical Engineering'),
  (code: 'BME', programme: 'B.Tech', branch: 'Mechanical Engineering'),
  (code: 'BCS', programme: 'B.Tech', branch: 'Computer Science & Engineering'),
  (
    code: 'BEC',
    programme: 'B.Tech',
    branch: 'Electronics & Communication Engineering',
  ),
  (
    code: 'ECE',
    programme: 'B.Tech',
    branch: 'Electronics & Communication Engineering',
  ),
  (code: 'BCH', programme: 'B.Tech', branch: 'Chemical Engineering'),
  (code: 'BIT', programme: 'B.Tech', branch: 'Information Technology'),
  (code: 'BAR', programme: 'B.Arch', branch: 'Architecture'),
  (
    code: 'BMA',
    programme: 'B.Tech',
    branch: 'Mathematics & Scientific Computing',
  ),
  (
    code: 'BMS',
    programme: 'B.Tech',
    branch: 'Material Science & Engineering',
  ),
  (code: 'BPH', programme: 'B.Tech', branch: 'Engineering Physics'),
  (
    code: 'DCS',
    programme: 'Dual Degree',
    branch: 'Computer Science & Engineering',
  ),
  (
    code: 'DEC',
    programme: 'Dual Degree',
    branch: 'Electronics & Communication Engineering',
  ),
  (code: 'MCE', programme: 'M.Tech', branch: 'Civil Engineering'),
  (code: 'MEE', programme: 'M.Tech', branch: 'Electrical Engineering'),
  (code: 'MME', programme: 'M.Tech', branch: 'Mechanical Engineering'),
  (code: 'MCS', programme: 'M.Tech', branch: 'Computer Science & Engineering'),
  (code: 'MCA', programme: 'MCA', branch: 'Computer Applications'),
  (code: 'MBA', programme: 'MBA', branch: 'Management'),
  (code: 'MSC', programme: 'M.Sc', branch: 'Sciences'),
  (code: 'MCY', programme: 'M.Sc', branch: 'Chemistry'),
  (code: 'MMA', programme: 'M.Sc', branch: 'Mathematics'),
  (code: 'MPH', programme: 'M.Sc', branch: 'Physics'),
  (code: 'PHD', programme: 'Ph.D', branch: 'Research'),
  (code: 'MB', programme: 'MBA', branch: 'Management'),
  (code: 'MP', programme: 'M.Sc', branch: 'Physics'),
];

NithRollMeta inferNithRollMeta(String rawRollNo) {
  final rollNo = rawRollNo.toUpperCase().replaceAll(RegExp(r'\s+'), '');
  if (rollNo.length < 3) {
    return const NithRollMeta(
      batch: '',
      programme: 'Unknown',
      branch: 'Unknown',
    );
  }
  final batch = rollNo.substring(0, 2);
  final suffix = rollNo.substring(2);
  for (final entry in _nithBranchMap) {
    if (suffix.startsWith(entry.code)) {
      return NithRollMeta(
        batch: batch,
        programme: entry.programme,
        branch: entry.branch,
      );
    }
  }
  return NithRollMeta(batch: batch, programme: 'Unknown', branch: 'Unknown');
}

/// Fetches and parses NIT Hamirpur results directly over HTTP without a WebView.
class NithResultScraper {
  static const String invalidRollNumberMessage =
      'Invalid roll number or roll number does not exist.';
  static const Duration _timeout = Duration(seconds: 12);

  @visibleForTesting
  static Future<NithScrapeOutcome> Function(String rollNumber, String year)?
  testFetchOverride;

  @visibleForTesting
  static http.Client Function()? testClientFactory;

  /// Returns candidate sub-portal folders on `results.nith.ac.in` in priority order.
  static List<String> candidateFolders(String rawRollNumber, String year) {
    final roll = rawRollNumber.replaceAll(RegExp(r'\s+'), '').toUpperCase();
    final suffix = roll.length > 2 ? roll.substring(2) : '';

    if (suffix.startsWith('MB')) {
      return ['mba$year', 'scheme$year'];
    }
    if (suffix.startsWith('MSC') ||
        suffix.startsWith('MP') ||
        suffix.startsWith('MCY') ||
        suffix.startsWith('MMA')) {
      return ['msc$year', 'mtech$year', 'scheme$year'];
    }
    if (suffix.startsWith('M')) {
      return ['mtech$year', 'msc$year', 'scheme$year'];
    }
    if (suffix.startsWith('D')) {
      return ['scheme$year', 'dualdegree$year'];
    }
    return ['scheme$year', 'dualdegree$year'];
  }

  /// Fetches the latest result page from the official NITH portal and parses it.
  static Future<NithScrapeOutcome> fetchResult(
    String rollNumber,
    String year, {
    http.Client? client,
  }) async {
    if (testFetchOverride != null) {
      return testFetchOverride!(rollNumber, year);
    }

    final normalizedRoll = rollNumber
        .replaceAll(RegExp(r'\s+'), '')
        .toUpperCase();
    final ownsClient = client == null;
    final httpClient =
        client ?? (testClientFactory != null ? testClientFactory!() : http.Client());

    var sawNotFound = false;
    var sawParseError = false;
    var sawNetworkError = false;
    String? notFoundMessage;

    try {
      for (final folder in candidateFolders(normalizedRoll, year)) {
        final indexUri = Uri.parse(
          'http://results.nith.ac.in/$folder/studentresult/index.asp',
        );
        final postUri = Uri.parse(
          'http://results.nith.ac.in/$folder/studentresult/result.asp',
        );

        try {
          final indexResp = await httpClient
              .get(indexUri, headers: const {'User-Agent': 'Mozilla/5.0'})
              .timeout(_timeout);

          if (indexResp.statusCode != 200) {
            if (indexResp.statusCode >= 500) sawNetworkError = true;
            continue;
          }

          var cookies = _extractCookieHeader(indexResp.headers);
          final formFields = _extractFormFields(indexResp.body);
          formFields['RollNumber'] = normalizedRoll;
          formFields.putIfAbsent('B1', () => 'Submit');

          final encodedBody = formFields.entries
              .map(
                (e) =>
                    '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}',
              )
              .join('&');

          final postHeaders = <String, String>{
            'Content-Type': 'application/x-www-form-urlencoded',
            'Referer': indexUri.toString(),
            'Origin': 'http://results.nith.ac.in',
            'User-Agent': 'Mozilla/5.0',
            if (cookies.isNotEmpty) 'Cookie': cookies,
          };

          var resultResp = await httpClient
              .post(
                postUri,
                headers: postHeaders,
                body: encodedBody,
                encoding: utf8,
              )
              .timeout(_timeout);

          // `dart:io` does not automatically follow 302 redirects on POST,
          // and NITH's `result.asp` responds with `302 Location: ../rnf.asp`
          // for invalid/missing roll numbers. Follow same-host GET redirects.
          var currentUri = postUri;
          for (
            var hop = 0;
            hop < 3 && _isRedirectStatus(resultResp.statusCode);
            hop++
          ) {
            final location = resultResp.headers['location']?.trim();
            if (location == null || location.isEmpty) break;
            final nextUri = currentUri.resolve(location);
            if ((nextUri.scheme != 'http' && nextUri.scheme != 'https') ||
                nextUri.host.toLowerCase() != postUri.host.toLowerCase()) {
              break;
            }
            cookies = _mergeCookieHeader(cookies, resultResp.headers);
            final redirectHeaders = <String, String>{
              'Referer': currentUri.toString(),
              'User-Agent': 'Mozilla/5.0',
              if (cookies.isNotEmpty) 'Cookie': cookies,
            };
            resultResp = await httpClient
                .get(nextUri, headers: redirectHeaders)
                .timeout(_timeout);
            currentUri = nextUri;
          }

          if (resultResp.statusCode != 200) {
            sawNetworkError = true;
            continue;
          }

          final outcome = parseResultPage(normalizedRoll, resultResp.body);
          if (outcome.status == NithScrapeStatus.found) {
            return outcome.withSource(
              rawHtml: resultResp.body,
              baseUrl: currentUri.resolve('./').toString(),
            );
          }
          if (outcome.status == NithScrapeStatus.notFound) {
            sawNotFound = true;
            if (notFoundMessage == null ||
                outcome.message == invalidRollNumberMessage) {
              notFoundMessage = outcome.message;
            }
            continue;
          }
          sawParseError = true;
        } catch (_) {
          sawNetworkError = true;
        }
      }
    } finally {
      if (ownsClient) {
        httpClient.close();
      }
    }

    if (sawNotFound && !sawParseError && !sawNetworkError) {
      return NithScrapeOutcome.notFound(
        notFoundMessage ?? 'No result found on NITH portal for $normalizedRoll.',
      );
    }
    if (sawParseError) {
      return const NithScrapeOutcome.parseError(
        'Could not parse the official result page.',
      );
    }
    if (sawNotFound) {
      return NithScrapeOutcome.notFound(
        notFoundMessage ?? 'No result found on NITH portal for $normalizedRoll.',
      );
    }
    return const NithScrapeOutcome.networkError(
      'Could not reach the official NITH result portal.',
    );
  }

  /// Parses an HTML response returned by NITH's `result.asp` endpoint.
  static NithScrapeOutcome parseResultPage(String rollNumber, String html) {
    final normalizedRoll = rollNumber
        .replaceAll(RegExp(r'\s+'), '')
        .toUpperCase();
    final cleanHtml = _stripNoiseTags(html);
    final pageTextWithLineBreaks = _htmlToText(
      cleanHtml,
      preserveLineBreaks: true,
    );
    final normalizedText = pageTextWithLineBreaks
        .replaceAll(RegExp(r'\s+'), ' ')
        .toLowerCase();
    if (normalizedText.contains('kindly check the roll number') ||
        normalizedText.contains('try again with correct roll number')) {
      return const NithScrapeOutcome.notFound(invalidRollNumberMessage);
    }
    if (normalizedText.contains('roll number problem') ||
        normalizedText.contains('no record found')) {
      return NithScrapeOutcome.notFound(
        'No result found on NITH portal for $normalizedRoll.',
      );
    }

    final rows = _extractRows(cleanHtml);
    final name = _extractStudentName(cleanHtml, rows);
    final pageSemester = _extractHighestSemesterFromText(
      pageTextWithLineBreaks,
    );

    final headerIndices = <int>[];
    for (var i = 0; i < rows.length; i++) {
      final hasHeader = rows[i].cells.any((cell) {
        final t = cell.text.toLowerCase();
        return t.contains('subject code') ||
            t.contains('course code') ||
            t.contains('course no') ||
            t.contains('sub. code');
      });
      if (hasHeader) {
        headerIndices.add(i);
      }
    }

    final pastSemesters = <SemesterResult>[];

    for (var idx = 0; idx < headerIndices.length; idx++) {
      final startIdx = headerIndices[idx];
      final endIdx = idx + 1 < headerIndices.length
          ? headerIndices[idx + 1]
          : rows.length;
      final prevHeaderIdx = idx > 0 ? headerIndices[idx - 1] : -1;

      var lastSem = 0;
      for (var i = startIdx - 1; i > prevHeaderIdx; i--) {
        final match = RegExp(
          r'Sem(?:ester)?[\s\n:-]*(?:S0?)?(\d+)',
          caseSensitive: false,
        ).firstMatch(rows[i].fullText);
        if (match != null) {
          lastSem = int.tryParse(match.group(1) ?? '') ?? 0;
          break;
        }
      }

      final hdrs = rows[startIdx].cells
          .map((c) => c.text.toLowerCase())
          .toList();
      final ci = max(
        0,
        hdrs.indexWhere(
          (h) =>
              h.contains('sub. code') ||
              h.contains('course code') ||
              h.contains('subject code'),
        ),
      );
      final ni = max(
        0,
        hdrs.indexWhere(
          (h) =>
              h == 'subject' ||
              h.contains('subject name') ||
              h.contains('course name'),
        ),
      );
      final pi = max(
        0,
        hdrs.indexWhere(
          (h) =>
              h == 'sub point' ||
              h.contains('credit') ||
              (h.contains('point') && !h.contains('grade')),
        ),
      );
      final gi = max(0, hdrs.indexWhere((h) => h == 'grade'));
      final gpi = max(
        0,
        hdrs.indexWhere(
          (h) =>
              h == 'sub gp' ||
              h == 'grade point' ||
              (h.contains('gp') && !h.contains('cgp')),
        ),
      );

      var tableSgpa = 0.0;
      var tableCgpa = 0.0;
      final tableSubjects = <SubjectGrade>[];

      for (var i = startIdx + 1; i < endIdx; i++) {
        final row = rows[i];
        final upperRow = row.fullText.toUpperCase();

        if (upperRow.contains('SGP') || upperRow.contains('CGP')) {
          final cells = row.cells.map((c) => c.text.toUpperCase()).toList();
          final sIdx = cells.indexWhere(
            (c) => c.contains('SGP') && !c.contains('TOTAL'),
          );
          if (sIdx != -1) {
            final parsed = _extractGpaFromCells(cells, sIdx);
            if (parsed != null) tableSgpa = parsed;
          }

          final cIdx = cells.indexWhere(
            (c) => c.contains('CGP') && !c.contains('TOTAL'),
          );
          if (cIdx != -1) {
            final parsed = _extractGpaFromCells(cells, cIdx);
            if (parsed != null) tableCgpa = parsed;
          }
          continue;
        }

        final tdCells = row.cells;
        if (tdCells.every((c) => c.isHeader)) continue;
        if (tdCells.length <= max(ci, max(ni, gi))) continue;

        final code = _clampString(tdCells[ci].text, 20);
        final subjectName = _clampString(tdCells[ni].text, 300);
        if (code.isEmpty ||
            subjectName.isEmpty ||
            RegExp(
              r'^(subject|course|#|sl\.?\s*no|sr)',
              caseSensitive: false,
            ).hasMatch(code)) {
          continue;
        }

        final credits = pi < tdCells.length
            ? (double.tryParse(tdCells[pi].text) ?? 0.0).clamp(0.0, 20.0)
            : 0.0;
        final rawGrade = gi < tdCells.length ? tdCells[gi].text.trim() : '';
        final grade = _clampString(rawGrade.isEmpty ? 'N/A' : rawGrade, 5);
        final gradePoints = gpi < tdCells.length
            ? (double.tryParse(tdCells[gpi].text) ?? 0.0).clamp(0.0, 200.0)
            : 0.0;

        if (tableSubjects.length < 30) {
          tableSubjects.add(
            SubjectGrade(
              subjectCode: code,
              subjectName: subjectName,
              credits: credits.toDouble(),
              grade: grade,
              gradePoints: gradePoints.toDouble(),
            ),
          );
        }
      }

      if (tableSgpa == 0.0 && tableSubjects.isNotEmpty) {
        var totalCredits = 0.0;
        var totalPoints = 0.0;
        for (final sub in tableSubjects) {
          totalCredits += sub.credits;
          totalPoints += sub.gradePoints;
        }
        if (totalCredits > 0) {
          tableSgpa = double.parse((totalPoints / totalCredits).toStringAsFixed(2));
        }
      }

      final semNumber = (lastSem > 0 ? lastSem : (idx + 1)).clamp(1, 12);
      pastSemesters.add(
        SemesterResult(
          semester: semNumber,
          sgpa: tableSgpa,
          cgpa: tableCgpa,
          subjects: tableSubjects,
        ),
      );
    }

    if (name.isEmpty || pastSemesters.isEmpty) {
      return const NithScrapeOutcome.parseError(
        'Result layout was not recognized.',
      );
    }

    pastSemesters.sort((a, b) => a.semester.compareTo(b.semester));
    final latestSemData = pastSemesters.last;
    if (latestSemData.subjects.isEmpty) {
      return const NithScrapeOutcome.parseError(
        'No subject rows were found on the result page.',
      );
    }

    final resolvedSemester = latestSemData.semester > 0
        ? latestSemData.semester
        : pageSemester.clamp(0, 12);

    return NithScrapeOutcome.found(
      ParsedNithResult(
        rollNo: normalizedRoll,
        name: _clampString(name, 200),
        cgpa: latestSemData.cgpa.clamp(0.0, 10.0),
        sgpa: latestSemData.sgpa.clamp(0.0, 10.0),
        semester: resolvedSemester,
        subjects: latestSemData.subjects,
        pastSemesters: pastSemesters,
      ),
    );
  }

  /// Returns `true` when the freshly parsed result differs from [existing].
  static bool hasResultChanged(
    CachedStudentResult existing,
    ParsedNithResult fresh,
  ) {
    if (_normText(existing.name) != _normText(fresh.name)) return true;
    if (existing.latestSemester != fresh.semester) return true;
    if ((existing.cgpa - fresh.cgpa).abs() > 0.001) return true;
    if ((existing.sgpa - fresh.sgpa).abs() > 0.001) return true;

    final oldSems = [...existing.semesterResults]
      ..sort((a, b) => a.semester.compareTo(b.semester));
    final newSems = [...fresh.pastSemesters]
      ..sort((a, b) => a.semester.compareTo(b.semester));

    if (oldSems.length != newSems.length) return true;

    for (var i = 0; i < oldSems.length; i++) {
      final a = oldSems[i];
      final b = newSems[i];
      if (a.semester != b.semester) return true;
      if ((a.sgpa - b.sgpa).abs() > 0.001) return true;
      if ((a.cgpa - b.cgpa).abs() > 0.001) return true;

      final oldSubs = _sortedSubjects(a.subjects);
      final newSubs = _sortedSubjects(b.subjects);
      if (oldSubs.length != newSubs.length) return true;

      for (var j = 0; j < oldSubs.length; j++) {
        final s1 = oldSubs[j];
        final s2 = newSubs[j];
        if (_normText(s1.subjectCode) != _normText(s2.subjectCode)) return true;
        if (_normText(s1.subjectName) != _normText(s2.subjectName)) return true;
        if ((s1.credits - s2.credits).abs() > 0.001) return true;
        if (_normText(s1.grade) != _normText(s2.grade)) return true;
        if ((s1.gradePoints - s2.gradePoints).abs() > 0.001) return true;
      }
    }

    return false;
  }

  static List<SubjectGrade> _sortedSubjects(List<SubjectGrade> items) {
    final copy = [...items];
    copy.sort((a, b) {
      final byCode = _normText(a.subjectCode).compareTo(_normText(b.subjectCode));
      if (byCode != 0) return byCode;
      return _normText(a.subjectName).compareTo(_normText(b.subjectName));
    });
    return copy;
  }

  static String _normText(String value) =>
      value.trim().replaceAll(RegExp(r'\s+'), ' ').toUpperCase();

  static double? _extractGpaFromCells(List<String> cells, int startIdx) {
    var valCell = '';
    final limit = min(startIdx + 3, cells.length);
    for (var j = startIdx; j < limit; j++) {
      if (RegExp(r'[0-9]').hasMatch(cells[j])) {
        valCell = cells[j];
        break;
      }
    }
    if (valCell.isEmpty) return null;
    final matches = RegExp(r'([0-9]+(?:\.[0-9]+)?)').allMatches(valCell).toList();
    if (matches.isEmpty) return null;
    final v = double.tryParse(matches.last.group(1) ?? '');
    if (v != null && v >= 0 && v <= 10) return v;
    return null;
  }

  static bool _isRedirectStatus(int statusCode) =>
      statusCode == 301 || statusCode == 302 || statusCode == 303;

  static String _mergeCookieHeader(
    String existing,
    Map<String, String> headers,
  ) {
    final incoming = _extractCookieHeader(headers);
    if (incoming.isEmpty) return existing;
    if (existing.isEmpty) return incoming;
    final merged = <String, String>{};
    for (final header in [existing, incoming]) {
      for (final part in header.split(';')) {
        final trimmed = part.trim();
        final eq = trimmed.indexOf('=');
        if (eq > 0) {
          merged[trimmed.substring(0, eq).trim()] = trimmed
              .substring(eq + 1)
              .trim();
        }
      }
    }
    return merged.entries.map((e) => '${e.key}=${e.value}').join('; ');
  }

  static String _extractCookieHeader(Map<String, String> headers) {
    final rawSetCookie = headers['set-cookie'];
    if (rawSetCookie == null || rawSetCookie.trim().isEmpty) return '';

    // `package:http` joins multiple Set-Cookie headers with `, `. Avoid
    // splitting inside cookie attributes like `Expires=Sat, 12-Dec-...`.
    final segments = rawSetCookie.split(
      RegExp(r',(?=\s*[A-Za-z0-9_!#$%&*+\-.^`|~]+=)'),
    );
    final pairs = <String>[];
    for (final segment in segments) {
      final kv = segment.split(';').first.trim();
      if (kv.contains('=')) {
        pairs.add(kv);
      }
    }
    return pairs.join('; ');
  }

  static Map<String, String> _extractFormFields(String html) {
    final fields = <String, String>{};
    final inputRegex = RegExp(
      r'<input\b([^>]*)>',
      caseSensitive: false,
      dotAll: true,
    );
    final attrRegex = RegExp(
      '''([A-Za-z_:][-A-Za-z0-9_:.]*)\\s*=\\s*(?:"([^"]*)"|'([^']*)'|([^\\s"'>]+))''',
      caseSensitive: false,
      dotAll: true,
    );

    for (final match in inputRegex.allMatches(html)) {
      final attrsRaw = match.group(1) ?? '';
      final attrs = <String, String>{};
      for (final a in attrRegex.allMatches(attrsRaw)) {
        final key = (a.group(1) ?? '').toLowerCase();
        final value = a.group(2) ?? a.group(3) ?? a.group(4) ?? '';
        attrs[key] = _decodeHtmlEntities(value);
      }
      final name = attrs['name'];
      final type = (attrs['type'] ?? 'text').toLowerCase();
      if (name != null && name.isNotEmpty && type == 'hidden') {
        fields[name] = attrs['value'] ?? '';
      }
    }
    return fields;
  }

  static String _stripNoiseTags(String html) {
    return html
        .replaceAll(
          RegExp(r'<!--[\s\S]*?-->', caseSensitive: false),
          '',
        )
        .replaceAll(
          RegExp(r'<script\b[^>]*>[\s\S]*?</script>', caseSensitive: false),
          '',
        )
        .replaceAll(
          RegExp(r'<style\b[^>]*>[\s\S]*?</style>', caseSensitive: false),
          '',
        );
  }

  static List<_TableRow> _extractRows(String html) {
    final rowRegex = RegExp(
      r'<tr\b[^>]*>([\s\S]*?)</tr>',
      caseSensitive: false,
    );
    final cellRegex = RegExp(
      r'<(t[hd])\b[^>]*>([\s\S]*?)</\1>',
      caseSensitive: false,
    );

    final rows = <_TableRow>[];
    for (final rowMatch in rowRegex.allMatches(html)) {
      final inner = rowMatch.group(1) ?? '';
      if (RegExp(r'<tr\b', caseSensitive: false).hasMatch(inner)) {
        continue;
      }
      final cells = <_TableCell>[];
      for (final cellMatch in cellRegex.allMatches(inner)) {
        final tag = (cellMatch.group(1) ?? 'td').toLowerCase();
        final cellHtml = cellMatch.group(2) ?? '';
        final text = _htmlToText(cellHtml, preserveLineBreaks: false);
        cells.add(_TableCell(isHeader: tag == 'th', text: text));
      }
      final fullText = _htmlToText(inner, preserveLineBreaks: false);
      rows.add(_TableRow(cells: cells, fullText: fullText));
    }
    return rows;
  }

  static String _extractStudentName(String cleanHtml, List<_TableRow> rows) {
    final lines = _htmlToText(cleanHtml, preserveLineBreaks: true)
        .split('\n')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();

    for (var i = 0; i < lines.length; i++) {
      final upper = lines[i].toUpperCase();
      if (upper.startsWith('STUDENT NAME') ||
          upper.startsWith('NAME OF STUDENT')) {
        final colonIdx = lines[i].indexOf(':');
        if (colonIdx != -1) {
          final afterColon = lines[i].substring(colonIdx + 1).trim();
          if (afterColon.isNotEmpty) return afterColon;
        }
        if (i + 1 < lines.length) {
          final nextUpper = lines[i + 1].toUpperCase();
          if (!RegExp(
            r'^(FATHER|MOTHER|ROLL|SEMESTER|BRANCH|PROGRAMME|SUBJECT|COURSE)',
          ).hasMatch(nextUpper)) {
            return lines[i + 1];
          }
        }
      }
    }

    for (final row in rows) {
      for (var i = 0; i + 1 < row.cells.length; i++) {
        final label = row.cells[i].text.toLowerCase();
        if (label == 'name' ||
            label == 'name:' ||
            label == 'student name' ||
            label == 'student name:') {
          final candidate = row.cells[i + 1].text.trim();
          if (candidate.isNotEmpty) return candidate;
        }
      }
    }

    return '';
  }

  static int _extractHighestSemesterFromText(String text) {
    var semester = 0;
    final matches = RegExp(
      r'Semester[\s\n:-]*(?:S0?)?(\d+)',
      caseSensitive: false,
    ).allMatches(text);
    for (final m in matches) {
      final val = int.tryParse(m.group(1) ?? '');
      if (val != null && val > semester) {
        semester = val;
      }
    }
    return semester;
  }

  static String _htmlToText(
    String html, {
    required bool preserveLineBreaks,
  }) {
    var s = html;
    if (preserveLineBreaks) {
      s = s.replaceAll(
        RegExp(
          r'<br\s*/?>|</(?:p|div|tr|td|th|li|h[1-6])>',
          caseSensitive: false,
        ),
        '\n',
      );
    } else {
      s = s.replaceAll(
        RegExp(r'<br\s*/?>|</(?:p|div|li)>', caseSensitive: false),
        ' ',
      );
    }
    s = s.replaceAll(RegExp(r'<[^>]+>'), '');
    s = _decodeHtmlEntities(s);

    if (preserveLineBreaks) {
      return s
          .split('\n')
          .map((line) => line.replaceAll(RegExp(r'\s+'), ' ').trim())
          .where((line) => line.isNotEmpty)
          .join('\n');
    }
    return s.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static String _decodeHtmlEntities(String input) {
    var s = input
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'");

    s = s.replaceAllMapped(RegExp(r'&#(\d+);'), (m) {
      final code = int.tryParse(m.group(1) ?? '');
      return code != null ? String.fromCharCode(code) : m.group(0)!;
    });
    s = s.replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (m) {
      final code = int.tryParse(m.group(1) ?? '', radix: 16);
      return code != null ? String.fromCharCode(code) : m.group(0)!;
    });
    return s;
  }

  static String _clampString(String value, int maxLen) {
    final trimmed = value.trim();
    if (trimmed.length <= maxLen) return trimmed;
    return trimmed.substring(0, maxLen).trim();
  }
}

class _TableCell {
  final bool isHeader;
  final String text;

  const _TableCell({required this.isHeader, required this.text});
}

class _TableRow {
  final List<_TableCell> cells;
  final String fullText;

  const _TableRow({required this.cells, required this.fullText});
}

class College {
  final String id;
  final String name;
  final List<String> approvedDomains;
  final List<CollegeSource> featuredSources;
  final CollegeResultRoute resultRoute;

  const College({
    required this.id,
    required this.name,
    required this.approvedDomains,
    required this.featuredSources,
    required this.resultRoute,
  });
}

class CollegeSource {
  final String title;
  final String url;

  const CollegeSource({required this.title, required this.url});

  factory CollegeSource.fromJson(Map<String, dynamic> json) => CollegeSource(
    title: json['title'] as String? ?? 'Official source',
    url: json['url'] as String? ?? '',
  );
}

class CollegeResultRoute {
  final String officialUrl;
  final List<String> validPrefixes;
  final Map<String, String> yearUrls;

  const CollegeResultRoute({
    required this.officialUrl,
    required this.validPrefixes,
    this.yearUrls = const {},
  });

  String urlForYear(String year) => yearUrls[year] ?? officialUrl;
}

class CollegeSearchRequest {
  final String collegeId;
  final String question;

  const CollegeSearchRequest({required this.collegeId, required this.question});
}

class CollegeAnswer {
  final String text;
  final List<CollegeSource> sources;
  final bool notFound;

  const CollegeAnswer({
    required this.text,
    required this.sources,
    required this.notFound,
  });

  factory CollegeAnswer.fromJson(Map<String, dynamic> json) {
    final rawSources = (json['sources'] as List<dynamic>? ?? const [])
        .whereType<Map>()
        .map(
          (source) => CollegeSource.fromJson(Map<String, dynamic>.from(source)),
        )
        .where((source) => source.url.isNotEmpty)
        .toList();
    return CollegeAnswer(
      text: json['text'] as String? ?? 'No answer was returned.',
      sources: rawSources,
      notFound: json['notFound'] as bool? ?? rawSources.isEmpty,
    );
  }
}

enum ResultLookupStatus { yearLink, invalidRollNumber, unavailable }

class ResultLookupResponse {
  final ResultLookupStatus status;
  final String officialUrl;
  final String year;
  final String rollNumber;
  final String message;

  const ResultLookupResponse({
    required this.status,
    required this.officialUrl,
    required this.year,
    required this.rollNumber,
    required this.message,
  });
}

const nitHamirpur = College(
  id: 'nit-hamirpur',
  name: 'NIT Hamirpur',
  approvedDomains: ['nith.ac.in', 'web.nith.ac.in', 'results.nith.ac.in'],
  featuredSources: [
    CollegeSource(title: 'Official website', url: 'https://nith.ac.in/home'),
    CollegeSource(
      title: 'Academic results',
      // The NIT results server currently serves this legacy portal over HTTP
      // and refuses HTTPS connections. Keep this URL aligned with the
      // working official portal shown in a browser.
      url: 'http://results.nith.ac.in/',
    ),
    CollegeSource(
      title: 'Notices & office orders',
      url: 'https://nith.ac.in/notices-office-orders',
    ),
    CollegeSource(
      title: 'Course structure & syllabus',
      url: 'https://nith.ac.in/index.php/bachelor-course-structure-syllabus',
    ),
  ],
  resultRoute: CollegeResultRoute(
    officialUrl: 'http://results.nith.ac.in/',
    validPrefixes: ['18', '19', '20', '21', '22', '23', '24', '25', '26', '27'],
  ),
);

// ─── Result Caching API Models ────────────────────────────────────────────────

class SubjectGrade {
  final String subjectCode;
  final String subjectName;
  final double credits;
  final String grade;
  final double gradePoints;

  const SubjectGrade({
    required this.subjectCode,
    required this.subjectName,
    required this.credits,
    required this.grade,
    required this.gradePoints,
  });

  factory SubjectGrade.fromJson(Map<String, dynamic> json) {
    return SubjectGrade(
      subjectCode: json['subjectCode'] as String? ?? '',
      subjectName: json['subjectName'] as String? ?? '',
      credits: (json['credits'] as num?)?.toDouble() ?? 0.0,
      grade: json['grade'] as String? ?? '',
      gradePoints: (json['gradePoints'] as num?)?.toDouble() ?? 0.0,
    );
  }

  Map<String, dynamic> toJson() => {
    'subjectCode': subjectCode,
    'subjectName': subjectName,
    'credits': credits,
    'grade': grade,
    'gradePoints': gradePoints,
  };
}

class SemesterResult {
  final int semester;
  final double sgpa;
  final double cgpa;
  final List<SubjectGrade> subjects;

  const SemesterResult({
    required this.semester,
    required this.sgpa,
    required this.cgpa,
    required this.subjects,
  });

  factory SemesterResult.fromJson(Map<String, dynamic> json) {
    return SemesterResult(
      semester: json['semester'] as int? ?? 0,
      sgpa: (json['sgpa'] as num?)?.toDouble() ?? 0.0,
      cgpa: (json['cgpa'] as num?)?.toDouble() ?? 0.0,
      subjects: (json['subjects'] as List<dynamic>?)
              ?.map((e) => SubjectGrade.fromJson(e as Map<String, dynamic>))
              .toList() ??
          const [],
    );
  }

  Map<String, dynamic> toJson() => {
    'semester': semester,
    'sgpa': sgpa,
    'cgpa': cgpa,
    'subjects': subjects.map((e) => e.toJson()).toList(),
  };
}

class ResultRanking {
  final int branchRank;
  final int yearRank;

  const ResultRanking({
    required this.branchRank,
    required this.yearRank,
  });

  factory ResultRanking.fromJson(Map<String, dynamic> json) {
    return ResultRanking(
      branchRank: json['branchRank'] as int? ?? 0,
      yearRank:   json['yearRank']   as int? ?? 0,
    );
  }
}

enum RankingListScope {
  branch,
  year;

  String get apiValue => this == RankingListScope.branch ? 'branch' : 'year';
}

class RankingEntry {
  final int rank;
  final String rollNo;
  final String name;
  final String branch;
  final String programme;
  final int latestSemester;
  final double cgpa;
  final double sgpa;

  const RankingEntry({
    required this.rank,
    required this.rollNo,
    required this.name,
    required this.branch,
    required this.programme,
    required this.latestSemester,
    required this.cgpa,
    required this.sgpa,
  });

  factory RankingEntry.fromJson(Map<String, dynamic> json) {
    return RankingEntry(
      rank: (json['rank'] as num?)?.toInt() ?? 0,
      rollNo: json['rollNo'] as String? ?? '',
      name: json['name'] as String? ?? '',
      branch: json['branch'] as String? ?? '',
      programme: json['programme'] as String? ?? '',
      latestSemester: (json['latestSemester'] as num?)?.toInt() ?? 0,
      cgpa: (json['cgpa'] as num?)?.toDouble() ?? 0.0,
      sgpa: (json['sgpa'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class RankingsListData {
  final RankingListScope scope;
  final String batch;
  final String? branch;
  final String? programme;
  final int total;
  final List<RankingEntry> entries;

  const RankingsListData({
    required this.scope,
    required this.batch,
    this.branch,
    this.programme,
    required this.total,
    required this.entries,
  });
}

class CachedStudentResult {
  final String rollNo;
  final String name;
  final String branch;
  final String programme;
  final String batch;
  final int latestSemester;
  final double cgpa;
  final double sgpa;
  final ResultRanking rankings;
  final List<SemesterResult> semesterResults;

  const CachedStudentResult({
    required this.rollNo,
    required this.name,
    required this.branch,
    required this.programme,
    required this.batch,
    required this.latestSemester,
    required this.cgpa,
    required this.sgpa,
    required this.rankings,
    required this.semesterResults,
  });

  factory CachedStudentResult.fromJson(Map<String, dynamic> json) {
    return CachedStudentResult(
      rollNo: json['rollNo'] as String? ?? '',
      name: json['name'] as String? ?? '',
      branch: json['branch'] as String? ?? '',
      programme: json['programme'] as String? ?? '',
      batch: json['batch'] as String? ?? '',
      latestSemester: json['latestSemester'] as int? ?? 0,
      cgpa: (json['cgpa'] as num?)?.toDouble() ?? 0.0,
      sgpa: (json['sgpa'] as num?)?.toDouble() ?? 0.0,
      rankings: json['rankings'] != null 
          ? ResultRanking.fromJson(json['rankings'] as Map<String, dynamic>)
          : const ResultRanking(branchRank: 0, yearRank: 0),
      semesterResults: (json['semesterResults'] as List<dynamic>?)
              ?.map((e) => SemesterResult.fromJson(e as Map<String, dynamic>))
              .toList() ??
          const [],
    );
  }
}

class ResultApiResponse {
  final bool cached;
  final String source;
  final CachedStudentResult? data;

  const ResultApiResponse({
    required this.cached,
    required this.source,
    this.data,
  });

  factory ResultApiResponse.fromJson(Map<String, dynamic> json) {
    return ResultApiResponse(
      cached: json['cached'] as bool? ?? false,
      source: json['source'] as String? ?? 'UNKNOWN',
      data: json['data'] != null ? CachedStudentResult.fromJson(json['data'] as Map<String, dynamic>) : null,
    );
  }
}

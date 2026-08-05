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
    validPrefixes: ['18', '19', '20', '21', '22', '23', '24', '25'],
  ),
);

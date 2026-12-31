import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'college_models.dart';

enum CacheSubmitStatus { saved, rateLimited, unauthorized, rejected, error }

enum CachedRollsLookupStatus { ok, rateLimited, unsupported, error }

enum RankingsLookupStatus { ok, rateLimited, unsupported, error }

class RankingsLookupResult {
  final RankingsLookupStatus status;
  final RankingsListData? data;

  const RankingsLookupResult({required this.status, this.data});
}

class CachedRollsLookupResult {
  final CachedRollsLookupStatus status;
  final Set<String> cachedRolls;

  const CachedRollsLookupResult({
    required this.status,
    this.cachedRolls = const {},
  });
}

class ResultApiService {
  // Production backend URL deployed on Oracle Cloud Infrastructure (OCI)
  static const String _baseUrl = String.fromEnvironment(
    'BACKEND_API_URL',
    defaultValue: 'http://132.226.186.196:3001/api/results',
  );
  static const String _apiKey = String.fromEnvironment('BACKEND_API_KEY');

  static Map<String, String> _headers({bool jsonBody = false}) => {
    if (jsonBody) 'Content-Type': 'application/json',
    if (_apiKey.isNotEmpty) 'x-api-key': _apiKey,
  };

  @visibleForTesting
  static Future<ResultApiResponse> Function(String rollNo)?
  testCheckCacheOverride;

  @visibleForTesting
  static Future<CachedRollsLookupResult> Function(String prefix, int after)?
  testFetchCachedRollsOverride;

  @visibleForTesting
  static Future<bool> Function(Map<String, dynamic> parsedResult)?
  testSubmitToCacheOverride;

  @visibleForTesting
  static Future<void> Function(String rollNo)? testRefreshResultOverride;

  @visibleForTesting
  static Future<RankingsLookupResult> Function({
    required RankingListScope scope,
    required String batch,
    String? branch,
    String? programme,
  })? testFetchRankingsOverride;

  /// Checks the cache for a given roll number.
  /// Returns a ResultApiResponse. If the network request fails, returns
  /// a graceful fallback indicating a cache miss.
  static Future<ResultApiResponse> checkCache(String rollNo) async {
    if (testCheckCacheOverride != null) {
      return testCheckCacheOverride!(rollNo);
    }
    try {
      final response = await http
          .get(Uri.parse('$_baseUrl/$rollNo'))
          .timeout(const Duration(seconds: 5));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        return ResultApiResponse.fromJson(data);
      }
      if (response.statusCode == 429) {
        return const ResultApiResponse(cached: false, source: 'RATE_LIMITED');
      }
      if (kDebugMode) {
        debugPrint(
          'ResultApiService.checkCache HTTP ${response.statusCode} for $rollNo',
        );
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('ResultApiService.checkCache error: $e');
      }
      // Network error, timeout, or server down.
      // Fail gracefully so the app falls back to the WebView.
    }

    return const ResultApiResponse(cached: false, source: 'ERROR');
  }

  /// Fetches all cached roll numbers matching [prefix] with serial > [after]
  /// in a single request to avoid one GET per candidate roll number.
  /// When [freshDays] is provided, only records updated within that window
  /// are treated as cached so stale semester rows get refreshed.
  static Future<CachedRollsLookupResult> fetchCachedRolls({
    required String prefix,
    required int after,
    int? freshDays,
  }) async {
    if (testFetchCachedRollsOverride != null) {
      return testFetchCachedRollsOverride!(prefix, after);
    }
    if (testCheckCacheOverride != null) {
      // Existing unit tests override checkCache without mocking bulk lookup.
      return const CachedRollsLookupResult(
        status: CachedRollsLookupStatus.unsupported,
      );
    }
    try {
      final queryParams = <String, String>{
        'prefix': prefix,
        'after': after.toString(),
        if (freshDays != null && freshDays > 0)
          'freshDays': freshDays.toString(),
      };
      final uri = Uri.parse('$_baseUrl/cached-rolls').replace(
        queryParameters: queryParams,
      );
      final response = await http
          .get(uri)
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final rawRolls = data['cachedRolls'] as List<dynamic>? ?? const [];
        return CachedRollsLookupResult(
          status: CachedRollsLookupStatus.ok,
          cachedRolls: rawRolls
              .whereType<String>()
              .map((r) => r.trim().toUpperCase())
              .toSet(),
        );
      }
      if (response.statusCode == 429) {
        return const CachedRollsLookupResult(
          status: CachedRollsLookupStatus.rateLimited,
        );
      }
      if (response.statusCode == 400 || response.statusCode == 404) {
        return const CachedRollsLookupResult(
          status: CachedRollsLookupStatus.unsupported,
        );
      }
      if (kDebugMode) {
        debugPrint(
          'ResultApiService.fetchCachedRolls HTTP ${response.statusCode} '
          'for $prefix (after=$after)',
        );
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('ResultApiService.fetchCachedRolls error: $e');
      }
    }
    return const CachedRollsLookupResult(status: CachedRollsLookupStatus.error);
  }

  /// Submits parsed result data to the backend cache with failure status detail.
  static Future<CacheSubmitStatus> submitToCacheDetailed(
    Map<String, dynamic> parsedResult,
  ) async {
    if (testSubmitToCacheOverride != null) {
      final ok = await testSubmitToCacheOverride!(parsedResult);
      return ok ? CacheSubmitStatus.saved : CacheSubmitStatus.error;
    }
    try {
      final response = await http
          .post(
            Uri.parse('$_baseUrl/cache'),
            headers: _headers(jsonBody: true),
            body: jsonEncode(parsedResult),
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode == 200 || response.statusCode == 201) {
        return CacheSubmitStatus.saved;
      }
      if (response.statusCode == 429) {
        return CacheSubmitStatus.rateLimited;
      }
      if (response.statusCode == 401 || response.statusCode == 403) {
        return CacheSubmitStatus.unauthorized;
      }
      if (response.statusCode == 400 || response.statusCode == 422) {
        if (kDebugMode) {
          debugPrint(
            'ResultApiService.submitToCache rejected HTTP ${response.statusCode}: ${response.body}',
          );
        }
        return CacheSubmitStatus.rejected;
      }
      if (kDebugMode) {
        debugPrint(
          'ResultApiService.submitToCache HTTP ${response.statusCode}: ${response.body}',
        );
      }
      return CacheSubmitStatus.error;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('ResultApiService.submitToCache error: $e');
      }
      return CacheSubmitStatus.error;
    }
  }

  /// Submits parsed result data to the backend cache.
  /// Returns `true` if the server accepted and stored the record.
  static Future<bool> submitToCache(Map<String, dynamic> parsedResult) async {
    return (await submitToCacheDetailed(parsedResult)) ==
        CacheSubmitStatus.saved;
  }

  /// Fetches the full ranked leaderboard for either a branch cohort
  /// (`batch` + `branch` + `programme`) or a batch year (`batch`, plus
  /// optional `programme` — backend groups B.Tech/Dual Degree/B.Arch together
  /// and keeps M.Tech separate).
  static Future<RankingsLookupResult> fetchRankings({
    required RankingListScope scope,
    required String batch,
    String? branch,
    String? programme,
  }) async {
    if (testFetchRankingsOverride != null) {
      return testFetchRankingsOverride!(
        scope: scope,
        batch: batch,
        branch: branch,
        programme: programme,
      );
    }
    try {
      final trimmedProgramme = (programme ?? '').trim();
      final queryParams = <String, String>{
        'scope': scope.apiValue,
        'batch': batch.trim(),
        if (scope == RankingListScope.branch) ...{
          'branch': (branch ?? '').trim(),
          'programme': trimmedProgramme,
        } else if (trimmedProgramme.isNotEmpty)
          'programme': trimmedProgramme,
      };
      final uri = Uri.parse('$_baseUrl/rankings').replace(
        queryParameters: queryParams,
      );
      final response = await http
          .get(uri)
          .timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is! Map<String, dynamic> || decoded['entries'] is! List) {
          // Older backend deployments match `GET /:rollNo` with rollNo=RANKINGS
          // and return `{ cached: false, source: 'NITH' }`.
          return const RankingsLookupResult(
            status: RankingsLookupStatus.unsupported,
          );
        }
        final rawEntries = decoded['entries'] as List<dynamic>;
        final entries = rawEntries
            .whereType<Map>()
            .map((e) => RankingEntry.fromJson(Map<String, dynamic>.from(e)))
            .toList();
        final total = (decoded['total'] as num?)?.toInt() ?? entries.length;
        return RankingsLookupResult(
          status: RankingsLookupStatus.ok,
          data: RankingsListData(
            scope: scope,
            batch: decoded['batch'] as String? ?? batch.trim(),
            branch: decoded['branch'] as String? ?? branch?.trim(),
            programme: scope == RankingListScope.branch
                ? (decoded['programme'] as String? ?? programme?.trim())
                : decoded['programme'] as String?,
            total: total,
            entries: entries,
          ),
        );
      }
      if (response.statusCode == 429) {
        return const RankingsLookupResult(
          status: RankingsLookupStatus.rateLimited,
        );
      }
      if (response.statusCode == 400 || response.statusCode == 404) {
        return const RankingsLookupResult(
          status: RankingsLookupStatus.unsupported,
        );
      }
      if (kDebugMode) {
        debugPrint(
          'ResultApiService.fetchRankings HTTP ${response.statusCode} '
          'for scope=${scope.apiValue}, batch=$batch',
        );
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('ResultApiService.fetchRankings error: $e');
      }
    }
    return const RankingsLookupResult(status: RankingsLookupStatus.error);
  }

  /// Forces the backend to clear the cached result for a roll number.
  static Future<void> refreshResult(String rollNo) async {
    if (testRefreshResultOverride != null) {
      return testRefreshResultOverride!(rollNo);
    }
    try {
      await http
          .post(Uri.parse('$_baseUrl/$rollNo/refresh'), headers: _headers())
          .timeout(const Duration(seconds: 5));
    } catch (_) {
      // Ignore errors for refresh
    }
  }
}

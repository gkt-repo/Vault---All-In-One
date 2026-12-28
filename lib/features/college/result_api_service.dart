import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'college_models.dart';

enum CacheSubmitStatus { saved, rateLimited, unauthorized, error }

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
  static Future<bool> Function(Map<String, dynamic> parsedResult)?
  testSubmitToCacheOverride;

  @visibleForTesting
  static Future<void> Function(String rollNo)? testRefreshResultOverride;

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

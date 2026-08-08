import 'dart:convert';
import 'package:http/http.dart' as http;
import 'college_models.dart';

class ResultApiService {
  // Production backend URL deployed on Oracle Cloud Infrastructure (OCI)
  static const String _baseUrl = String.fromEnvironment(
    'BACKEND_API_URL',
    defaultValue: 'http://132.226.186.196:3001/api/results',
  );

  /// Checks the cache for a given roll number.
  /// Returns a ResultApiResponse. If the network request fails, returns
  /// a graceful fallback indicating a cache miss.
  static Future<ResultApiResponse> checkCache(String rollNo) async {
    print('🟡 [API] Checking cache for: $rollNo at $_baseUrl/$rollNo');
    try {
      final response = await http.get(
        Uri.parse('$_baseUrl/$rollNo'),
      ).timeout(const Duration(seconds: 5));

      print('🟡 [API] Cache check response: ${response.statusCode} - ${response.body}');
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        return ResultApiResponse.fromJson(data);
      }
    } catch (e) {
      print('🔴 [API] Cache check error: $e');
      // Network error, timeout, or server down.
      // Fail gracefully so the app falls back to the WebView.
    }
    
    return const ResultApiResponse(cached: false, source: 'ERROR');
  }

  /// Submits parsed result data to the backend cache.
  /// This is a fire-and-forget operation called after the WebView extracts data.
  static Future<void> submitToCache(Map<String, dynamic> parsedResult) async {
    print('🟡 [API] Submitting data to cache...');
    try {
      final response = await http.post(
        Uri.parse('$_baseUrl/cache'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(parsedResult),
      ).timeout(const Duration(seconds: 10));
      print('🟡 [API] Submit response: ${response.statusCode} - ${response.body}');
    } catch (e) {
      print('🔴 [API] Cache submit error: $e');
      // Silently ignore cache submission failures.
    }
  }

  /// Forces the backend to clear the cached result for a roll number.
  static Future<void> refreshResult(String rollNo) async {
    try {
      await http.post(
        Uri.parse('$_baseUrl/$rollNo/refresh'),
      ).timeout(const Duration(seconds: 5));
    } catch (e) {
      // Ignore errors for refresh
    }
  }
}

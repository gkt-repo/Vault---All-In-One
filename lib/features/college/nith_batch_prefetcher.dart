import 'dart:async';

import 'package:flutter/foundation.dart';

import 'nith_result_scraper.dart';
import 'result_api_service.dart';

/// Cancellation handle that aborts pending delays immediately on screen dispose.
class PrefetchCancelToken {
  bool _cancelled = false;
  Timer? _activeTimer;
  Completer<bool>? _activeWaiter;

  bool get isCancelled => _cancelled;

  void cancel() {
    _cancelled = true;
    _activeTimer?.cancel();
    _activeTimer = null;
    if (_activeWaiter != null && !_activeWaiter!.isCompleted) {
      _activeWaiter!.complete(false);
    }
    _activeWaiter = null;
  }

  Future<bool> wait(Duration delay) {
    if (_cancelled) return Future.value(false);
    if (delay <= Duration.zero) return Future.value(true);

    final completer = Completer<bool>();
    _activeWaiter = completer;
    _activeTimer = Timer(delay, () {
      _activeTimer = null;
      _activeWaiter = null;
      if (!completer.isCompleted) {
        completer.complete(!_cancelled);
      }
    });
    return completer.future;
  }
}

/// Quietly populates uncached roll numbers in the same 5-roll bucket
/// (`001..005`, `006..010`, ...) after a student's own result has loaded.
class NithBatchPrefetcher {
  static const int bucketSize = 5;
  static const int _maxConsecutiveNotFound = 2;
  static const int _maxAttemptedCacheSize = 500;

  static final Set<String> _attemptedRolls = <String>{};
  static bool _isRunning = false;

  @visibleForTesting
  static bool enabled = true;

  @visibleForTesting
  static Duration stepDelay = const Duration(milliseconds: 1500);

  @visibleForTesting
  static void resetForTesting() {
    _attemptedRolls.clear();
    _isRunning = false;
    enabled = true;
    stepDelay = const Duration(milliseconds: 1500);
  }

  /// Returns the other roll numbers in the 5-roll bucket containing [rawRollNo].
  ///
  /// NITH roll numbers start at 001, so buckets are `001..005`, `006..010`, etc.
  /// If a `...000` placeholder is passed, returns `001..005`.
  static List<String> bucketNeighbors(String rawRollNo) {
    final normalized = rawRollNo.replaceAll(RegExp(r'\s+'), '').toUpperCase();
    final match = RegExp(r'^([A-Z0-9]*?[A-Z])(\d+)$').firstMatch(normalized);
    if (match == null) return const [];

    final prefix = match.group(1)!;
    final digits = match.group(2)!;
    final number = int.tryParse(digits);
    if (number == null) return const [];

    final width = digits.length;
    final start = number <= 0
        ? 1
        : ((number - 1) ~/ bucketSize) * bucketSize + 1;
    final end = start + bucketSize - 1;

    final neighbors = <String>[];
    for (var n = start; n <= end; n++) {
      if (n == number) continue;
      neighbors.add('$prefix${n.toString().padLeft(width, '0')}');
    }
    return neighbors;
  }

  /// Scans uncached neighbors in [rollNo]'s 5-roll bucket sequentially.
  ///
  /// Returns the count of neighbors newly saved to the cache.
  static Future<int> prefetchBucket({
    required String rollNo,
    required String year,
    PrefetchCancelToken? cancelToken,
  }) async {
    if (!enabled || _isRunning) return 0;
    if (cancelToken != null && cancelToken.isCancelled) return 0;

    final normalizedRoll = rollNo.replaceAll(RegExp(r'\s+'), '').toUpperCase();
    final neighbors = bucketNeighbors(normalizedRoll);
    if (neighbors.isEmpty) return 0;

    _isRunning = true;
    var savedCount = 0;
    var consecutiveNotFound = 0;

    try {
      _recordAttempted(normalizedRoll);

      for (final neighbor in neighbors) {
        if (cancelToken != null && cancelToken.isCancelled) break;
        if (_attemptedRolls.contains(neighbor)) continue;

        final cacheResp = await ResultApiService.checkCache(neighbor);
        if (cancelToken != null && cancelToken.isCancelled) break;

        // Abort if the backend itself is unreachable or rate-limiting us.
        if (cacheResp.source == 'ERROR') break;

        if (cacheResp.cached) {
          _recordAttempted(neighbor);
          consecutiveNotFound = 0;
          continue;
        }

        if (stepDelay > Duration.zero) {
          final shouldContinue = cancelToken != null
              ? await cancelToken.wait(stepDelay)
              : await Future<bool>.delayed(stepDelay, () => true);
          if (!shouldContinue) break;
        }

        _recordAttempted(neighbor);

        final outcome = await NithResultScraper.fetchResult(neighbor, year);
        if (cancelToken != null && cancelToken.isCancelled) break;

        if (outcome.status == NithScrapeStatus.found &&
            outcome.result != null) {
          consecutiveNotFound = 0;
          final saved = await ResultApiService.submitToCache(
            outcome.result!.toCachePayload(),
          );
          if (!saved) {
            // Stop immediately if backend rate-limits or rejects cache writes.
            break;
          }
          savedCount++;
        } else if (outcome.status == NithScrapeStatus.notFound) {
          consecutiveNotFound++;
          if (consecutiveNotFound >= _maxConsecutiveNotFound) {
            break;
          }
        } else {
          // Stop immediately on network or HTML parse errors to avoid load.
          break;
        }
      }
    } finally {
      _isRunning = false;
    }

    return savedCount;
  }

  static void _recordAttempted(String rollNo) {
    if (_attemptedRolls.length >= _maxAttemptedCacheSize) {
      _attemptedRolls.clear();
    }
    _attemptedRolls.add(rollNo);
  }
}

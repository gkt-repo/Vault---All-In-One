import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'nith_result_scraper.dart';
import 'result_api_service.dart';

/// Cancellation handle that aborts pending delays immediately on screen dispose.
class PrefetchCancelToken {
  bool _cancelled = false;
  Timer? _activeTimer;
  Completer<bool>? _activeWaiter;
  final List<VoidCallback> _cancelListeners = [];

  bool get isCancelled => _cancelled;

  void addCancelListener(VoidCallback listener) {
    if (_cancelled) {
      listener();
      return;
    }
    _cancelListeners.add(listener);
  }

  void removeCancelListener(VoidCallback listener) {
    _cancelListeners.remove(listener);
  }

  void cancel() {
    _cancelled = true;
    _activeTimer?.cancel();
    _activeTimer = null;
    if (_activeWaiter != null && !_activeWaiter!.isCompleted) {
      _activeWaiter!.complete(false);
    }
    _activeWaiter = null;
    final listeners = List<VoidCallback>.from(_cancelListeners);
    _cancelListeners.clear();
    for (final listener in listeners) {
      listener();
    }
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

class _PrefetchJob {
  final String rollNo;
  final String year;
  final ({String prefix, int number, int width}) parsed;
  final PrefetchCancelToken? cancelToken;
  final Future<void>? waitBeforeStart;
  final int generation;
  int nextOffset;
  int uncachedSearched;
  final Completer<int> completer = Completer<int>();

  _PrefetchJob({
    required this.rollNo,
    required this.year,
    required this.parsed,
    required this.generation,
    this.nextOffset = 0,
    this.uncachedSearched = 0,
    this.cancelToken,
    this.waitBeforeStart,
  });

  Map<String, dynamic> toJson() => {
    'rollNo': rollNo,
    'year': year,
    'offset': nextOffset,
    'uncachedSearched': uncachedSearched,
  };
}

/// Quietly populates the next [batchSize] uncached roll numbers after a
/// student's own result has loaded (e.g. searching `24BMA001` fetches the next
/// 20 rolls not already cached in the database, spaced by [stepDelay]).
///
/// Multiple searches are processed sequentially in a FIFO queue (one portal
/// request at a time) so viewing `24BCE080`, `24BMA002`, and `23BEE007` queues
/// up to 20 uncached rolls for each (up to 60 total).
class NithBatchPrefetcher {
  static const int batchSize = 20;
  static const int _maxConsecutiveNotFound = 2;
  static const int _maxConsecutiveErrors = 2;
  static const int _maxScanAhead = 250;
  static const int _maxSessionCacheSize = 500;
  static const int _maxPendingJobs = 10;
  static const int _freshCacheDays = 30;
  static const Duration _defaultStepDelay = Duration(seconds: 2);
  static const String _prefsQueueKey = 'nith_prefetch_queue_v1';

  static SharedPreferences? _prefs;
  static final Set<String> _cachedRolls = <String>{};
  static final Set<String> _notFoundRolls = <String>{};
  static final Map<String, List<({int fromAfter, int maxCoveredAfter})>>
  _completedRanges = <String, List<({int fromAfter, int maxCoveredAfter})>>{};
  static final Queue<_PrefetchJob> _queue = Queue<_PrefetchJob>();
  static _PrefetchJob? _currentJob;
  static PrefetchCancelToken? _currentToken;
  static bool _workerRunning = false;
  static int _activeGeneration = 0;

  @visibleForTesting
  static bool enabled = true;

  @visibleForTesting
  static Duration stepDelay = _defaultStepDelay;

  /// Attaches [prefs] so the FIFO queue persists across app restarts.
  static void configurePersistence(SharedPreferences prefs) {
    _prefs = prefs;
  }

  /// Loads any unfinished queued batches from [prefs] (if provided) and
  /// resumes draining them sequentially.
  static Future<void> resumePersistedQueue([SharedPreferences? prefs]) async {
    if (prefs != null) {
      _prefs = prefs;
    }
    final store = _prefs;
    if (!enabled || store == null) return;

    final raw = store.getString(_prefsQueueKey);
    if (raw == null || raw.isEmpty) return;

    final restored = <_PrefetchJob>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        await store.remove(_prefsQueueKey);
        return;
      }

      final seen = <String>{};
      final current = _currentJob;
      if (current != null && current.generation == _activeGeneration) {
        seen.add('${current.year}:${current.rollNo}');
      }
      for (final queued in _queue) {
        seen.add('${queued.year}:${queued.rollNo}');
      }

      for (final entry in decoded) {
        if (restored.length >= _maxPendingJobs + 1) break;
        if (entry is! Map) continue;

        final rawRoll = entry['rollNo'];
        final rawYear = entry['year'];
        if (rawRoll is! String || rawYear is! String) continue;

        final year = rawYear.trim();
        final parsed = _parseRoll(rawRoll);
        if (parsed == null || year.isEmpty) continue;

        final normalizedRoll =
            '${parsed.prefix}${parsed.number.toString().padLeft(parsed.width, '0')}';
        final key = '$year:$normalizedRoll';
        if (!seen.add(key)) continue;

        final offset = (entry['offset'] is int ? entry['offset'] as int : 0)
            .clamp(0, _maxScanAhead);
        final searched =
            (entry['uncachedSearched'] is int
                    ? entry['uncachedSearched'] as int
                    : 0)
                .clamp(0, batchSize);
        if (offset >= _maxScanAhead || searched >= batchSize) continue;

        restored.add(
          _PrefetchJob(
            rollNo: normalizedRoll,
            year: year,
            parsed: parsed,
            generation: _activeGeneration,
            nextOffset: offset,
            uncachedSearched: searched,
          ),
        );
      }
    } catch (_) {
      await store.remove(_prefsQueueKey);
      return;
    }

    if (restored.isEmpty) {
      _persistQueue();
      return;
    }

    for (final job in restored.reversed) {
      _queue.addFirst(job);
    }
    _persistQueue();

    if (kDebugMode) {
      debugPrint(
        'NithBatchPrefetcher: restored ${restored.length} persisted job(s)',
      );
    }

    if (!_workerRunning) {
      unawaited(_drainQueue());
    }
  }

  /// Cancels the active prefetch and clears all pending queued batches.
  static void cancelActive() {
    _activeGeneration++;
    _currentToken?.cancel();
    _currentToken = null;
    _clearQueueWithZero();
    _clearPersistedQueue();
  }

  @visibleForTesting
  static void resetForTesting() {
    _prefs = null;
    cancelActive();
    _cachedRolls.clear();
    _notFoundRolls.clear();
    _completedRanges.clear();
    _currentJob = null;
    _workerRunning = false;
    enabled = true;
    stepDelay = _defaultStepDelay;
  }

  static void _persistQueue({bool includeCurrent = true}) {
    final store = _prefs;
    if (store == null) return;

    final snapshot = <Map<String, dynamic>>[];
    final current = _currentJob;
    if (includeCurrent &&
        current != null &&
        current.generation == _activeGeneration &&
        current.nextOffset < _maxScanAhead &&
        current.uncachedSearched < batchSize) {
      snapshot.add(current.toJson());
    }
    for (final job in _queue) {
      if (job.generation == _activeGeneration &&
          job.nextOffset < _maxScanAhead &&
          job.uncachedSearched < batchSize) {
        snapshot.add(job.toJson());
      }
    }

    if (snapshot.isEmpty) {
      unawaited(store.remove(_prefsQueueKey));
    } else {
      unawaited(store.setString(_prefsQueueKey, jsonEncode(snapshot)));
    }
  }

  static void _clearPersistedQueue() {
    final store = _prefs;
    if (store == null) return;
    unawaited(store.remove(_prefsQueueKey));
  }

  static void _clearQueueWithZero() {
    while (_queue.isNotEmpty) {
      final job = _queue.removeFirst();
      if (!job.completer.isCompleted) {
        job.completer.complete(0);
      }
    }
  }

  static ({String prefix, int number, int width})? _parseRoll(
    String rawRollNo,
  ) {
    final normalized = rawRollNo.replaceAll(RegExp(r'\s+'), '').toUpperCase();
    final match = RegExp(r'^([A-Z0-9]*?[A-Z])(\d+)$').firstMatch(normalized);
    if (match == null) return null;

    final prefix = match.group(1)!;
    final digits = match.group(2)!;
    final number = int.tryParse(digits);
    if (number == null) return null;

    return (prefix: prefix, number: number, width: digits.length);
  }

  /// Returns the next [count] sequential roll numbers after [rawRollNo].
  ///
  /// NITH roll numbers start at 001, so if a `...000` placeholder is passed,
  /// returns `001..020` (for default [batchSize]).
  static List<String> nextRollNumbers(
    String rawRollNo, {
    int count = batchSize,
  }) {
    if (count <= 0) return const [];
    final parsed = _parseRoll(rawRollNo);
    if (parsed == null) return const [];

    final start = parsed.number <= 0 ? 1 : parsed.number + 1;
    return List<String>.generate(
      count,
      (i) =>
          '${parsed.prefix}${(start + i).toString().padLeft(parsed.width, '0')}',
    );
  }

  /// Enqueues a background scan for up to [batchSize] uncached roll numbers
  /// after [rollNo], waiting [stepDelay] before each portal request.
  ///
  /// Already-cached rolls are skipped without counting toward [batchSize] so
  /// the next [batchSize] rolls not present in the database are populated.
  /// Searches run sequentially in FIFO order (one HTTP call at a time);
  /// stopping on 2 consecutive `notFound` responses ends only that roll's batch
  /// and advances to the next queued search.
  /// Returns the count of roll numbers newly saved for this search.
  static Future<int> prefetchNext({
    required String rollNo,
    required String year,
    PrefetchCancelToken? cancelToken,
    Future<void>? waitBeforeStart,
  }) {
    if (!enabled) return Future.value(0);
    if (cancelToken != null && cancelToken.isCancelled) {
      return Future.value(0);
    }

    final parsed = _parseRoll(rollNo);
    if (parsed == null) return Future.value(0);

    final normalizedRoll =
        '${parsed.prefix}${parsed.number.toString().padLeft(parsed.width, '0')}';

    // Deduplicate if the same search is already running or waiting in queue.
    final current = _currentJob;
    if (current != null &&
        current.generation == _activeGeneration &&
        current.rollNo == normalizedRoll &&
        current.year == year) {
      return current.completer.future;
    }
    for (final queued in _queue) {
      if (queued.rollNo == normalizedRoll && queued.year == year) {
        return queued.completer.future;
      }
    }

    if (_queue.length >= _maxPendingJobs) {
      if (kDebugMode) {
        debugPrint(
          'NithBatchPrefetcher: queue full ($_maxPendingJobs), skipping $normalizedRoll',
        );
      }
      return Future.value(0);
    }

    final job = _PrefetchJob(
      rollNo: normalizedRoll,
      year: year,
      parsed: parsed,
      generation: _activeGeneration,
      cancelToken: cancelToken,
      waitBeforeStart: waitBeforeStart,
    );
    _queue.addLast(job);
    _persistQueue();

    if (kDebugMode) {
      debugPrint(
        'NithBatchPrefetcher: queued $normalizedRoll (pending=${_queue.length}, '
        'workerRunning=$_workerRunning)',
      );
    }

    if (!_workerRunning) {
      unawaited(_drainQueue());
    }

    return job.completer.future;
  }

  static Future<void> _drainQueue() async {
    if (_workerRunning) return;
    _workerRunning = true;

    try {
      while (_queue.isNotEmpty && enabled) {
        final job = _queue.removeFirst();
        if (job.generation != _activeGeneration ||
            (job.cancelToken != null && job.cancelToken!.isCancelled)) {
          if (!job.completer.isCompleted) {
            job.completer.complete(0);
          }
          continue;
        }

        _currentJob = job;
        final token = job.cancelToken ?? PrefetchCancelToken();
        _currentToken = token;

        final outcome = await _runJob(job, token);

        if (outcome.abortQueue && job.generation == _activeGeneration) {
          // Keep current + remaining jobs persisted so they resume next launch.
          _persistQueue(includeCurrent: true);
          if (identical(_currentToken, token)) {
            _currentToken = null;
          }
          _currentJob = null;
          if (!job.completer.isCompleted) {
            job.completer.complete(outcome.saved);
          }
          _clearQueueWithZero();
          break;
        }

        if (identical(_currentToken, token)) {
          _currentToken = null;
        }
        _currentJob = null;
        if (job.generation == _activeGeneration) {
          _persistQueue(includeCurrent: false);
        }

        if (!job.completer.isCompleted) {
          job.completer.complete(outcome.saved);
        }
      }
    } finally {
      _currentJob = null;
      _currentToken = null;
      _workerRunning = false;
      if (_queue.isNotEmpty && enabled) {
        unawaited(_drainQueue());
      }
    }
  }

  static Future<({int saved, bool abortQueue})> _runJob(
    _PrefetchJob job,
    PrefetchCancelToken token,
  ) async {
    final startNumber = job.parsed.number <= 0 ? 1 : job.parsed.number + 1;
    var savedCount = 0;
    var uncachedSearched = job.uncachedSearched;
    var consecutiveNotFound = 0;
    var consecutiveErrors = 0;
    var abortQueue = false;

    if (job.waitBeforeStart != null) {
      final gate = Completer<void>();
      void unblock() {
        if (!gate.isCompleted) gate.complete();
      }

      token.addCancelListener(unblock);
      unawaited(
        job.waitBeforeStart!.then((_) => unblock(), onError: (_) => unblock()),
      );
      await gate.future;
      token.removeCancelListener(unblock);
      if (job.generation != _activeGeneration || token.isCancelled) {
        return (saved: 0, abortQueue: false);
      }
    }

    if (kDebugMode) {
      debugPrint(
        'NithBatchPrefetcher: starting next $batchSize uncached after '
        '${job.rollNo} (offset=${job.nextOffset}, searched=$uncachedSearched)',
      );
    }

    final afterSerial =
        (job.parsed.number <= 0 ? 0 : job.parsed.number) + job.nextOffset;
    if (_isRangeCompleted(job.year, job.parsed.prefix, afterSerial)) {
      if (kDebugMode) {
        debugPrint(
          'NithBatchPrefetcher: skipping ${job.rollNo} '
          '(range after=$afterSerial already verified complete this session)',
        );
      }
      return (saved: 0, abortQueue: false);
    }

    // Fetch already-cached roll numbers for this branch in one bulk request so
    // we skip cached rolls instantly without sending one GET per roll.
    Set<String>? bulkCached;
    final bulkResp = await ResultApiService.fetchCachedRolls(
      prefix: job.parsed.prefix,
      after: afterSerial,
      freshDays: _freshCacheDays,
    );
    if (job.generation != _activeGeneration || token.isCancelled) {
      return (saved: 0, abortQueue: false);
    }
    if (bulkResp.status == CachedRollsLookupStatus.rateLimited) {
      if (kDebugMode) {
        debugPrint(
          'NithBatchPrefetcher: stopped before ${job.rollNo} '
          '(backend rate limited on bulk lookup)',
        );
      }
      return (saved: 0, abortQueue: true);
    }
    if (bulkResp.status == CachedRollsLookupStatus.ok) {
      bulkCached = bulkResp.cachedRolls;
      if (kDebugMode) {
        debugPrint(
          'NithBatchPrefetcher: bulk cache loaded ${bulkCached.length} roll(s) '
          'for ${job.parsed.prefix} (after=$afterSerial)',
        );
      }
    }

    var skippedViaBulk = false;
    var hitEndOfBranch = false;
    var hadSkippedError = false;
    int? endBranchSerial;
    int? earliestFailedOffset;
    final failedSubmits =
        <({String candidate, Map<String, dynamic> payload})>[];

    for (var offset = job.nextOffset;
        offset < _maxScanAhead && uncachedSearched < batchSize;
        offset++) {
      if (job.generation != _activeGeneration || token.isCancelled) break;

      final candidateNumber = startNumber + offset;
      final candidate =
          '${job.parsed.prefix}${candidateNumber.toString().padLeft(job.parsed.width, '0')}';

      if (_notFoundRolls.contains(candidate)) {
        consecutiveNotFound++;
        job.nextOffset = offset + 1;
        _persistQueue();
        if (consecutiveNotFound >= _maxConsecutiveNotFound) {
          if (kDebugMode) {
            debugPrint(
              'NithBatchPrefetcher: reached end of branch for ${job.rollNo} '
              'at $candidate (cached notFound)',
            );
          }
          hitEndOfBranch = true;
          endBranchSerial = candidateNumber;
          break;
        }
        continue;
      }
      if (_cachedRolls.contains(candidate) ||
          (bulkCached != null && bulkCached.contains(candidate))) {
        consecutiveNotFound = 0;
        consecutiveErrors = 0;
        job.nextOffset = offset + 1;
        skippedViaBulk = true;
        continue;
      }

      if (bulkCached == null) {
        final cacheResp = await ResultApiService.checkCache(candidate);
        if (job.generation != _activeGeneration || token.isCancelled) break;

        if (cacheResp.source == 'RATE_LIMITED') {
          if (kDebugMode) {
            debugPrint(
              'NithBatchPrefetcher: stopped at $candidate (backend rate limited)',
            );
          }
          abortQueue = true;
          break;
        }
        if (cacheResp.source == 'ERROR') {
          consecutiveErrors++;
          hadSkippedError = true;
          if (kDebugMode) {
            debugPrint(
              'NithBatchPrefetcher: checkCache error for $candidate '
              '($consecutiveErrors/$_maxConsecutiveErrors)',
            );
          }
          if (consecutiveErrors >= _maxConsecutiveErrors) {
            abortQueue = true;
            break;
          }
          job.nextOffset = offset + 1;
          _persistQueue();
          if (stepDelay > Duration.zero && !await token.wait(stepDelay)) break;
          continue;
        }

        if (cacheResp.cached) {
          _recordCached(candidate);
          consecutiveNotFound = 0;
          consecutiveErrors = 0;
          job.nextOffset = offset + 1;
          _persistQueue();
          continue;
        }
      }

      if (skippedViaBulk) {
        _persistQueue();
        skippedViaBulk = false;
      }

      if (stepDelay > Duration.zero && !await token.wait(stepDelay)) break;
      if (job.generation != _activeGeneration || token.isCancelled) break;

      uncachedSearched++;

      final outcome = await NithResultScraper.fetchResult(candidate, job.year);
      if (job.generation != _activeGeneration || token.isCancelled) break;

      if (outcome.status == NithScrapeStatus.found && outcome.result != null) {
        consecutiveNotFound = 0;
        final payload = outcome.result!.toCachePayload();
        var submitStatus = await ResultApiService.submitToCacheDetailed(
          payload,
        );
        if (job.generation != _activeGeneration || token.isCancelled) break;

        if (submitStatus == CacheSubmitStatus.error) {
          if (kDebugMode) {
            debugPrint(
              'NithBatchPrefetcher: transient submit error for $candidate, retrying submit once',
            );
          }
          if (stepDelay > Duration.zero && !await token.wait(stepDelay)) {
            break;
          }
          submitStatus = await ResultApiService.submitToCacheDetailed(payload);
          if (job.generation != _activeGeneration || token.isCancelled) break;
        }

        if (submitStatus == CacheSubmitStatus.rateLimited ||
            submitStatus == CacheSubmitStatus.unauthorized) {
          if (kDebugMode) {
            debugPrint(
              'NithBatchPrefetcher: stopped at $candidate (submit $submitStatus)',
            );
          }
          abortQueue = true;
          break;
        }
        if (submitStatus == CacheSubmitStatus.rejected) {
          consecutiveErrors = 0;
          hadSkippedError = true;
          job.nextOffset = offset + 1;
          job.uncachedSearched = uncachedSearched;
          _persistQueue();
          if (kDebugMode) {
            debugPrint(
              'NithBatchPrefetcher: payload rejected for $candidate, skipping',
            );
          }
          continue;
        }
        if (submitStatus == CacheSubmitStatus.error) {
          consecutiveErrors++;
          earliestFailedOffset ??= offset;
          job.nextOffset = earliestFailedOffset;
          failedSubmits.add((candidate: candidate, payload: payload));
          if (kDebugMode) {
            debugPrint(
              'NithBatchPrefetcher: submit failed for $candidate '
              '($consecutiveErrors/$_maxConsecutiveErrors)',
            );
          }
          if (consecutiveErrors >= _maxConsecutiveErrors) {
            abortQueue = true;
            break;
          }
          // Pin job.nextOffset at the earliest unsaved roll so it is never leapfrogged.
          _persistQueue();
          continue;
        }
        consecutiveErrors = 0;
        _recordCached(candidate);
        savedCount++;
        if (earliestFailedOffset == null) {
          job.nextOffset = offset + 1;
        }
        job.uncachedSearched = uncachedSearched;
        _persistQueue();
        if (kDebugMode) {
          debugPrint(
            'NithBatchPrefetcher: saved $candidate ($savedCount/$batchSize)',
          );
        }
      } else if (outcome.status == NithScrapeStatus.notFound) {
        consecutiveErrors = 0;
        _recordNotFound(candidate);
        consecutiveNotFound++;
        job.nextOffset = offset + 1;
        job.uncachedSearched = uncachedSearched;
        _persistQueue();
        if (consecutiveNotFound >= _maxConsecutiveNotFound) {
          if (kDebugMode) {
            debugPrint(
              'NithBatchPrefetcher: reached end of branch for ${job.rollNo} '
              'at $candidate',
            );
          }
          hitEndOfBranch = true;
          endBranchSerial = candidateNumber;
          break;
        }
      } else {
        consecutiveErrors++;
        hadSkippedError = true;
        if (kDebugMode) {
          debugPrint(
            'NithBatchPrefetcher: ${outcome.status} for $candidate '
            '($consecutiveErrors/$_maxConsecutiveErrors)',
          );
        }
        if (consecutiveErrors >= _maxConsecutiveErrors) {
          abortQueue = true;
          break;
        }
        job.nextOffset = offset + 1;
        job.uncachedSearched = uncachedSearched;
        _persistQueue();
      }
    }

    if (!abortQueue &&
        failedSubmits.isNotEmpty &&
        job.generation == _activeGeneration &&
        !token.isCancelled) {
      for (final item in failedSubmits) {
        if (job.generation != _activeGeneration || token.isCancelled) break;
        final retryStatus = await ResultApiService.submitToCacheDetailed(
          item.payload,
        );
        if (retryStatus == CacheSubmitStatus.saved) {
          _recordCached(item.candidate);
          savedCount++;
          if (kDebugMode) {
            debugPrint(
              'NithBatchPrefetcher: recovered ${item.candidate} on end-of-batch retry',
            );
          }
        }
      }
    }

    if (hitEndOfBranch &&
        endBranchSerial != null &&
        !abortQueue &&
        !hadSkippedError &&
        failedSubmits.isEmpty &&
        job.generation == _activeGeneration &&
        !token.isCancelled) {
      final maxCoveredAfter = endBranchSerial - _maxConsecutiveNotFound;
      if (maxCoveredAfter >= afterSerial) {
        _recordCompletedRange(
          job.year,
          job.parsed.prefix,
          afterSerial,
          maxCoveredAfter,
        );
      }
    }

    if (kDebugMode) {
      debugPrint(
        'NithBatchPrefetcher: finished after ${job.rollNo} '
        '(saved=$savedCount, searched=$uncachedSearched, abortQueue=$abortQueue)',
      );
    }

    return (saved: savedCount, abortQueue: abortQueue);
  }

  static bool _isRangeCompleted(String year, String prefix, int afterSerial) {
    final ranges = _completedRanges['$year:$prefix'];
    if (ranges == null) return false;
    return ranges.any(
      (r) => afterSerial >= r.fromAfter && afterSerial <= r.maxCoveredAfter,
    );
  }

  static void _recordCompletedRange(
    String year,
    String prefix,
    int fromAfter,
    int maxCoveredAfter,
  ) {
    if (_completedRanges.length >= _maxSessionCacheSize) {
      _completedRanges.clear();
    }
    final key = '$year:$prefix';
    final ranges = _completedRanges.putIfAbsent(key, () => []);
    if (ranges.length >= 20) {
      ranges.removeAt(0);
    }
    ranges.add((fromAfter: fromAfter, maxCoveredAfter: maxCoveredAfter));
  }

  static void _recordCached(String rollNo) {
    if (_cachedRolls.length >= _maxSessionCacheSize) {
      _cachedRolls.clear();
    }
    _cachedRolls.add(rollNo);
  }

  static void _recordNotFound(String rollNo) {
    if (_notFoundRolls.length >= _maxSessionCacheSize) {
      _notFoundRolls.clear();
    }
    _notFoundRolls.add(rollNo);
  }
}

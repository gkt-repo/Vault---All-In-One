import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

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
  final Completer<int> completer = Completer<int>();

  _PrefetchJob({
    required this.rollNo,
    required this.year,
    required this.parsed,
    required this.generation,
    this.cancelToken,
    this.waitBeforeStart,
  });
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
  static const Duration _defaultStepDelay = Duration(seconds: 2);

  static final Set<String> _cachedRolls = <String>{};
  static final Set<String> _notFoundRolls = <String>{};
  static final Queue<_PrefetchJob> _queue = Queue<_PrefetchJob>();
  static _PrefetchJob? _currentJob;
  static PrefetchCancelToken? _currentToken;
  static bool _workerRunning = false;
  static int _activeGeneration = 0;

  @visibleForTesting
  static bool enabled = true;

  @visibleForTesting
  static Duration stepDelay = _defaultStepDelay;

  /// Cancels the active prefetch and clears all pending queued batches.
  static void cancelActive() {
    _activeGeneration++;
    _currentToken?.cancel();
    _currentToken = null;
    _clearQueueWithZero();
  }

  @visibleForTesting
  static void resetForTesting() {
    cancelActive();
    _cachedRolls.clear();
    _notFoundRolls.clear();
    _currentJob = null;
    _workerRunning = false;
    enabled = true;
    stepDelay = _defaultStepDelay;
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

        if (identical(_currentToken, token)) {
          _currentToken = null;
        }
        _currentJob = null;

        if (!job.completer.isCompleted) {
          job.completer.complete(outcome.saved);
        }

        if (outcome.abortQueue && job.generation == _activeGeneration) {
          _clearQueueWithZero();
          break;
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
    var uncachedSearched = 0;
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
        '${job.rollNo}',
      );
    }

    for (var offset = 0;
        offset < _maxScanAhead && uncachedSearched < batchSize;
        offset++) {
      if (job.generation != _activeGeneration || token.isCancelled) break;

      final candidateNumber = startNumber + offset;
      final candidate =
          '${job.parsed.prefix}${candidateNumber.toString().padLeft(job.parsed.width, '0')}';

      if (_notFoundRolls.contains(candidate)) {
        consecutiveNotFound++;
        if (consecutiveNotFound >= _maxConsecutiveNotFound) {
          if (kDebugMode) {
            debugPrint(
              'NithBatchPrefetcher: reached end of branch for ${job.rollNo} '
              'at $candidate (cached notFound)',
            );
          }
          break;
        }
        continue;
      }
      if (_cachedRolls.contains(candidate)) {
        consecutiveNotFound = 0;
        continue;
      }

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
        if (stepDelay > Duration.zero && !await token.wait(stepDelay)) break;
        continue;
      }

      if (cacheResp.cached) {
        _recordCached(candidate);
        consecutiveNotFound = 0;
        consecutiveErrors = 0;
        continue;
      }

      if (stepDelay > Duration.zero && !await token.wait(stepDelay)) break;
      if (job.generation != _activeGeneration || token.isCancelled) break;

      uncachedSearched++;

      final outcome = await NithResultScraper.fetchResult(candidate, job.year);
      if (job.generation != _activeGeneration || token.isCancelled) break;

      if (outcome.status == NithScrapeStatus.found && outcome.result != null) {
        consecutiveNotFound = 0;
        final submitStatus = await ResultApiService.submitToCacheDetailed(
          outcome.result!.toCachePayload(),
        );
        if (job.generation != _activeGeneration || token.isCancelled) break;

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
        if (submitStatus == CacheSubmitStatus.error) {
          consecutiveErrors++;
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
          continue;
        }
        consecutiveErrors = 0;
        _recordCached(candidate);
        savedCount++;
        if (kDebugMode) {
          debugPrint(
            'NithBatchPrefetcher: saved $candidate ($savedCount/$batchSize)',
          );
        }
      } else if (outcome.status == NithScrapeStatus.notFound) {
        consecutiveErrors = 0;
        _recordNotFound(candidate);
        consecutiveNotFound++;
        if (consecutiveNotFound >= _maxConsecutiveNotFound) {
          if (kDebugMode) {
            debugPrint(
              'NithBatchPrefetcher: reached end of branch for ${job.rollNo} '
              'at $candidate',
            );
          }
          break;
        }
      } else {
        consecutiveErrors++;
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

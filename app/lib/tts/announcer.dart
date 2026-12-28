import 'dart:async';

import '../vision/detection.dart';
import '../vision/coco_policy.dart';
import '../vision/labels.dart';
import '../vision/frame_region.dart';
import '../vision/result_summary.dart';
import '../vision/recognition_question.dart';
import '../vision/vision_source.dart' show FrameFreshness;

/// Default speech confidence threshold, independently adjustable from drawing.
/// 0.70 is a legacy default from the old bin model. It has not been calibrated
/// for the nine-class model and is not a probability of correctness.
const double kMinSpeakScore = 0.70;

/// 真正发声的接口。抽出来是为了让 [Announcer] 的取舍逻辑能被单测覆盖——
/// 播报判定的 bug（该说的没说、不该说的重复说）在真机上极难复现和定位。
abstract class Speaker {
  Future<void> speak(String text);
  Future<void> stop();

  /// 可用语言标签，用于确认粤语包是否存在。
  Future<List<String>> languages();
}

/// Distinguish a completed output request from one dropped by priority.
/// Screen reader submission does not confirm audible playback.
abstract interface class CoordinatedSpeaker implements Speaker {
  Future<bool> trySpeak(String text, {required bool Function() isCurrent});
}

/// 什么都说不做的扬声器，供桌面调试与测试使用。
class NullSpeaker implements Speaker {
  @override
  Future<void> speak(String text) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<List<String>> languages() async => const <String>[];
}

/// 一条待播报记录，供 UI 与测试观察。
class Announcement {
  const Announcement({
    required this.label,
    required this.score,
    required this.text,
    required this.at,
    required this.reason,
  });

  final Label label;
  final double score;
  final String text;
  final DateTime at;

  /// 为什么播报（或为什么不播报）。写进 UI 便于现场解释，
  /// 也是答辩时证明「防抖真的在干活」的证据。
  final String reason;
}

/// Select a short summary from the latest frame; never queue camera results.
/// New classes bypass the repeat cooldown. An in-flight utterance finishes
/// before another frame is considered, so results cannot interrupt each other.
class Announcer {
  Announcer({
    required Speaker speaker,
    this.perClassCooldown = const Duration(seconds: 5),
    this.globalCooldown = const Duration(seconds: 5),
    this.minSpeakScore = kMinSpeakScore,
    this.maxLabelsPerAnnouncement = 3,
    this.allowsRoutine,
    DateTime Function()? clock,
    // prefer_initializing_formals 建议改成 `required this._speaker`，
    // 但那会把下划线私有名暴露成公开参数标签，宁可保留显式赋值。
    // ignore: prefer_initializing_formals
  }) : _speaker = speaker,
       _clock = clock ?? DateTime.now;

  final Speaker _speaker;

  /// 同一个类别的重复播报冷却。
  final Duration perClassCooldown;

  /// Repeat pacing; a newly observed class bypasses this interval.
  final Duration globalCooldown;
  final int maxLabelsPerAnnouncement;

  /// Optional live navigation scope. P0 labels retain their existing policy.
  /// This never controls the detector, camera lease, or navigation evidence.
  final bool Function()? allowsRoutine;
  bool _routinePending = false;

  /// Withdraw routine output at the state transition, including a request
  /// suspended inside asynchronous native audio preparation. A subsequent
  /// allowed state cannot make the older request current again.
  void recheckRoutinePermission() {
    if (!_routinePending || allowsRoutine?.call() != false) return;
    _routinePending = false;
    ++_speechGeneration;
    unawaited(_speaker.stop().catchError((Object _) {}));
  }

  /// 低于此分数的检出**不播报**（仍会画在屏幕上）。见 [kMinSpeakScore]。
  double minSpeakScore;

  final DateTime Function() _clock;

  final _lastByRegion = <(int, FrameRegion), DateTime>{};
  // A routine label can describe an unchanged image footprint, not an
  // object's identity or its distance. Never suppress P0 safety reminders.
  final _visibleRoutine = <(int, FrameRegion), _RoutineView>{};
  final _spokenRoutine = <(int, FrameRegion), _RoutineWitness>{};
  int? _lastObservedAt;

  /// Called for every accepted, healthy observation, even while object speech
  /// is suppressed or another utterance is playing. Only a freshly observed
  /// class may supply absence evidence (dual models alternate their samples).
  /// Missing/legacy timestamps cannot establish continuous view evidence.
  void observeFrame(
    List<Detection> detections, {
    required int? observedAtMs,
    required Set<int>? observedClassIds,
  }) {
    if (observedAtMs == null) {
      _clearRoutineEvidence();
      return;
    }
    if (_lastObservedAt != null && observedAtMs <= _lastObservedAt!) return;
    _lastObservedAt = observedAtMs;
    final limit = FrameFreshness.lifetime.inMilliseconds;
    _visibleRoutine.removeWhere((_, v) => observedAtMs - v.at >= limit);
    _spokenRoutine.removeWhere((_, v) => observedAtMs - v.lastAt >= limit);
    bool sampled(int id) =>
        observedClassIds == null || observedClassIds.contains(id);
    final seen = <(int, FrameRegion), List<Detection>>{};
    for (final d in recognitionEvidence(
      detections
          .where(
            (d) =>
                sampled(d.id) &&
                labelOf(d.id)?.priority != 'P0' &&
                CocoPolicy.allowsAutomatic(d, minScore: minSpeakScore),
          )
          .toList(),
      minSpeakScore,
    )) {
      final key = (d.id, FrameRegion.of(d));
      if (key.$2 == FrameRegion.unknown) continue;
      (seen[key] ??= []).add(d);
    }
    _visibleRoutine.removeWhere((key, _) => sampled(key.$1));
    for (final entry in seen.entries) {
      _visibleRoutine[entry.key] = _RoutineView(
        List.unmodifiable(entry.value),
        observedAtMs,
      );
    }
    for (final entry in _spokenRoutine.entries.toList()) {
      if (!sampled(entry.key.$1)) continue;
      final witness = entry.value;
      witness.lastAt = observedAtMs;
      if (seen.containsKey(entry.key)) {
        witness.missing = 0;
      } else if (++witness.missing >= 2) {
        // Two independent observations without qualified evidence permit
        // reevaluation. This does not assert that a physical object vanished.
        _spokenRoutine.remove(entry.key);
      }
    }
  }

  void _clearRoutineEvidence() {
    _visibleRoutine.clear();
    _spokenRoutine.clear();
    _lastObservedAt = null;
  }

  bool _unchangedRoutine((int, FrameRegion) key) {
    final current = _visibleRoutine[key], prior = _spokenRoutine[key];
    return current != null &&
        prior != null &&
        sameRecognitionView(prior.reference, current.boxes);
  }

  DateTime? _lastAny;

  /// 已播报历史（保留最近 50 条），供 UI 展示。
  final List<Announcement> history = <Announcement>[];

  /// 最近一次播报的完成 future。
  ///
  /// 对外暴露它有两个必要理由：
  /// 1. **可测试**：`_speak` 是异步的，`onFrame` 返回时 Speaker 还没被调用，
  ///    测试若立刻断言就会看到空列表（本项目实际踩过）；
  /// 2. 调用方需要知道「上一句说完了没有」才能决定是否打断。
  Future<void>? get lastSpeech => _lastSpeech;
  Future<void>? _lastSpeech;

  bool _speaking = false;
  bool get isSpeaking => _speaking;

  /// 是否启用播报。关掉后仍会记录「本该播报」的决策，便于演示防抖逻辑。
  bool _enabled = true;
  int _speechGeneration = 0;
  bool get enabled => _enabled;
  set enabled(bool value) {
    if (!value && _enabled) ++_speechGeneration;
    _enabled = value;
  }

  /// Withdraw both pending and playing observations when their evidence expires.
  Future<void> cancel() {
    enabled = false;
    ++_speechGeneration;
    _clearRoutineEvidence();
    return _speaker.stop();
  }

  /// 处理一帧检测结果，决定是否播报。
  ///
  /// 返回值是**本帧实际发起播报**的那一条（没有则为 null）。
  Announcement? onFrame(
    List<Detection> detections, {
    bool force = false,
    Duration? validFor,
  }) {
    recheckRoutinePermission();
    if (maxLabelsPerAnnouncement <= 0 || detections.isEmpty || _speaking) {
      return null;
    }

    final now = _clock();
    final candidates =
        frameObjects(
          detections
              .where(
                (d) => CocoPolicy.allowsAutomatic(d, minScore: minSpeakScore),
              )
              .toList(),
          minScore: minSpeakScore,
          onRejected: (label, score) => _record(
            label,
            score,
            '-',
            now,
            '跳過：分數 ${score.toStringAsFixed(2)} 無效或低於播報門檻 ${minSpeakScore.toStringAsFixed(2)}',
          ),
        )..removeWhere((c) {
          final key = _speechKey(c);
          final reason =
              (c.label.priority != 'P0' && allowsRoutine?.call() == false
                  ? '導航正核對或轉向，暫停一般物件播報'
                  : null) ??
              _rejectReason(key, now, force) ??
              (!force && _unchangedRoutine(key) ? '畫面未有明顯變化' : null);
          if (reason == null) return false;
          _record(c.label, c.score, '-', now, '跳過：$reason');
          return true;
        });

    // Within one priority, pick each class's best region before repeats.
    // Apply cooldown first so skipped regions remain eligible on later frames.
    candidates.sort((a, b) {
      if (a.region != b.region) {
        if (a.region == FrameRegion.center) return -1;
        if (b.region == FrameRegion.center) return 1;
      }
      final score = b.score.compareTo(a.score);
      if (score != 0) return score;
      final id = a.label.id.compareTo(b.label.id);
      return id != 0 ? id : a.region.index.compareTo(b.region.index);
    });
    // F3 retains three ID-specific tactile tile detections for evaluation,
    // but in automatic speech they are one category. Prefer the strongest
    // centered observation after the normal sorting, never three utterances.
    var tactileSeen = false;
    candidates.removeWhere((c) {
      if (!_isTactileTile(c.label)) return false;
      if (tactileSeen) return true;
      tactileSeen = true;
      return false;
    });
    final selected = <FrameObject>[];
    for (final rank in [0, 1, 2]) {
      final seen = <int>{};
      final repeats = <FrameObject>[];
      for (final c in candidates) {
        if (_rank(c.label) != rank) continue;
        (seen.add(c.label.id) ? selected : repeats).add(c);
        if (selected.length == maxLabelsPerAnnouncement) break;
      }
      selected.addAll(repeats.take(maxLabelsPerAnnouncement - selected.length));
      if (selected.length == maxLabelsPerAnnouncement) break;
    }
    if (selected.isEmpty) return null;
    final text = selected
        .map((c) => '${c.region.zh}${announceTextFor(c.label)}')
        .join('、');
    final generation = _speechGeneration;
    final routine = {
      for (final c in selected)
        if (_visibleRoutine[_speechKey(c)] != null)
          _speechKey(c): _visibleRoutine[_speechKey(c)]!,
    };
    final containsRoutine = selected.any((c) => c.label.priority != 'P0');
    _routinePending = containsRoutine;
    bool currentRoutine() =>
        (!containsRoutine || allowsRoutine?.call() != false) &&
        routine.entries.every((e) {
          final latest = _visibleRoutine[e.key];
          return latest != null &&
              sameRecognitionView(e.value.boxes, latest.boxes);
        });
    _lastSpeech =
        _speak(
          text,
          validFor == null ? null : now.add(validFor),
          currentRoutine,
        ).then((delivered) {
          if (generation != _speechGeneration) return;
          final at = _clock();
          for (final c in selected) {
            if (delivered) {
              _lastByRegion[_speechKey(c)] = at;
              _lastByRegion[(c.label.id, FrameRegion.unknown)] = at;
              _lastAny = at;
              final reference = routine[_speechKey(c)];
              final latest = _visibleRoutine[_speechKey(c)];
              if (reference != null &&
                  latest != null &&
                  sameRecognitionView(reference.boxes, latest.boxes)) {
                _spokenRoutine[_speechKey(c)] = _RoutineWitness(
                  reference.boxes,
                  latest.at,
                );
              }
            }
            _record(
              c.label,
              c.score,
              text,
              at,
              !delivered
                  ? '跳過：未完成播報'
                  : force
                  ? '強制播報'
                  : '正常播報',
            );
          }
        });
    return Announcement(
      label: selected.last.label,
      score: selected.last.score,
      text: text,
      at: now,
      reason: '待播報',
    );
  }

  // Share a cooldown across all new tactile categories and regions. The
  // chosen observable image-region is retained in the spoken text.
  static (int, FrameRegion) _speechKey(FrameObject c) => _isTactileTile(c.label)
      ? (53, FrameRegion.unknown)
      : (c.label.id, c.region);

  String? _rejectReason((int, FrameRegion) key, DateTime now, bool force) {
    if (force) return null;
    final last = _lastByRegion[key];
    if (last != null && now.difference(last) < perClassCooldown) {
      return '同類冷卻未過';
    }
    final any = _lastAny;
    if (last != null && any != null && now.difference(any) < globalCooldown) {
      return '全局冷卻未過';
    }
    return null;
  }

  /// 排序权重：P0 先，其次 P1，最后其余。与 `kAnnouncementOrder` 同源。
  static int _rank(Label label) => switch (label.priority) {
    'P0' => 0,
    'P1' => 1,
    _ => 2,
  };

  void _record(
    Label label,
    double score,
    String text,
    DateTime at,
    String reason,
  ) {
    history.add(
      Announcement(
        label: label,
        score: score,
        text: text,
        at: at,
        reason: reason,
      ),
    );
    if (history.length > 50) history.removeAt(0);
  }

  Future<bool> _speak(
    String text,
    DateTime? expires,
    bool Function() sameView,
  ) async {
    if (!enabled) return false;
    final generation = _speechGeneration;
    bool current() =>
        enabled &&
        generation == _speechGeneration &&
        sameView() &&
        (expires == null || _clock().isBefore(expires));
    _speaking = true;
    try {
      final speaker = _speaker;
      if (speaker is CoordinatedSpeaker) {
        return await speaker.trySpeak(text, isCurrent: current);
      }
      await speaker.stop();
      // 暫停後即使重新啟用，也不能把上一個場景的待播語音讀出。
      if (!current()) return false;
      await speaker.speak(text);
      return true;
    } finally {
      _speaking = false;
      _routinePending = false;
    }
  }

  /// 清空冷却状态。切换视频/重新开始时用，否则新场景的第一个目标
  /// 会被上一个场景遗留的冷却压掉。
  void reset() {
    ++_speechGeneration;
    _lastByRegion.clear();
    _clearRoutineEvidence();
    _lastAny = null;
    history.clear();
    _lastSpeech = null;
  }
}

class _RoutineView {
  const _RoutineView(this.boxes, this.at);
  final List<Detection> boxes;
  final int at;
}

class _RoutineWitness {
  _RoutineWitness(this.reference, this.lastAt);
  final List<Detection> reference;
  int lastAt;
  int missing = 0;
}

/// Category only, independent of camera orientation.
bool _isTactileTile(Label label) => const {53, 54, 55}.contains(label.id);

String announceTextFor(Label label) =>
    _isTactileTile(label) ? '引路磚' : label.nameZh;

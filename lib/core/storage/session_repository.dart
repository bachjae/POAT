/// Repository over [AppDatabase] (SPEC §11).
///
/// All multi-row writes run in a transaction; the weekly trend table is
/// upserted on every session insert so reads stay O(weeks), not O(shots).
library;

import 'dart:convert';

import 'package:drift/drift.dart';

import 'database.dart';

/// Per-shot data accepted by [SessionRepository.insertSession].
/// `phaseScores` is a pre-serialized JSON map of phase id → score;
/// `deviations` a pre-serialized JSON array of every deviation on the shot.
typedef SessionShot = ({
  String stroke,
  double score,
  String phaseScores,
  String? topDeviationId,
  String deviations,
  int tOffsetMs,
});

class SessionRepository {
  SessionRepository(this.db);

  final AppDatabase db;

  /// Inserts a session plus its shot rows and upserts the weekly trend rows.
  /// `shotsTotal` is derived from [shots]. Returns the new session id.
  Future<int> insertSession({
    required DateTime startedAt,
    required int durationS,
    required String type,
    required String coachId,
    required String skillTier,
    required double overallScore,
    required String summaryGood,
    required String summaryImprove,
    required String drills,
    required List<SessionShot> shots,
    String chatHistory = '[]',
    String headline = '',
    String encouragement = '',
    String highlights = '[]',
    String strokeSequence = '[]',
    String insights = '',
  }) {
    return db.transaction(() async {
      final sessionId = await db.into(db.sessions).insert(
            SessionsCompanion.insert(
              startedAt: startedAt,
              durationS: durationS,
              type: type,
              coachId: coachId,
              skillTier: skillTier,
              overallScore: overallScore,
              shotsTotal: shots.length,
              summaryGood: summaryGood,
              summaryImprove: summaryImprove,
              drills: drills,
              chatHistory: Value(chatHistory),
              headline: Value(headline),
              encouragement: Value(encouragement),
              highlights: Value(highlights),
              strokeSequence: Value(strokeSequence),
              insights: Value(insights),
            ),
          );

      for (final shot in shots) {
        await db.into(db.shotStats).insert(
              ShotStatsCompanion.insert(
                sessionId: sessionId,
                stroke: shot.stroke,
                score: shot.score,
                phaseScores: shot.phaseScores,
                topDeviationId: Value(shot.topDeviationId),
                deviations: Value(shot.deviations),
                tOffsetMs: shot.tOffsetMs,
              ),
            );
      }

      final week = weekStartOf(startedAt);
      final byStroke = <String, List<double>>{};
      for (final shot in shots) {
        byStroke.putIfAbsent(shot.stroke, () => []).add(shot.score);
      }
      for (final entry in byStroke.entries) {
        final existing = await (db.select(db.strokeTrends)
              ..where((t) =>
                  t.stroke.equals(entry.key) & t.weekStart.equals(week)))
            .getSingleOrNull();
        final oldCount = existing?.shotCount ?? 0;
        final oldAvg = existing?.avgScore ?? 0;
        final newCount = oldCount + entry.value.length;
        final newSum =
            oldAvg * oldCount + entry.value.fold(0.0, (a, b) => a + b);
        await db.into(db.strokeTrends).insert(
              StrokeTrendsCompanion.insert(
                stroke: entry.key,
                weekStart: week,
                avgScore: newSum / newCount,
                shotCount: newCount,
              ),
              mode: InsertMode.insertOrReplace,
            );
      }

      return sessionId;
    });
  }

  /// Monday 00:00 (local) of the week containing [t].
  static DateTime weekStartOf(DateTime t) =>
      DateTime(t.year, t.month, t.day - (t.weekday - DateTime.monday));

  Stream<List<Session>> watchRecentSessions({int limit = 20}) =>
      (db.select(db.sessions)
            ..orderBy([(s) => OrderingTerm.desc(s.startedAt)])
            ..limit(limit))
          .watch();

  Future<Session?> lastSession() => (db.select(db.sessions)
        ..orderBy([(s) => OrderingTerm.desc(s.startedAt)])
        ..limit(1))
      .getSingleOrNull();

  Future<Session?> lastSessionOfType(String type) => (db.select(db.sessions)
        ..where((s) => s.type.equals(type))
        ..orderBy([(s) => OrderingTerm.desc(s.startedAt)])
        ..limit(1))
      .getSingleOrNull();

  Future<List<ShotStat>> shotsForSession(int id) => (db.select(db.shotStats)
        ..where((s) => s.sessionId.equals(id))
        ..orderBy([(s) => OrderingTerm.asc(s.tOffsetMs)]))
      .get();

  /// Stroke id → average score for the week containing [now].
  Future<Map<String, double>> weeklyAverages(DateTime now) async {
    final rows = await (db.select(db.strokeTrends)
          ..where((t) => t.weekStart.equals(weekStartOf(now))))
        .get();
    return {for (final r in rows) r.stroke: r.avgScore};
  }

  Future<List<({DateTime weekStart, double avgScore})>> trendFor(
      String stroke) async {
    final rows = await (db.select(db.strokeTrends)
          ..where((t) => t.stroke.equals(stroke))
          ..orderBy([(t) => OrderingTerm.asc(t.weekStart)]))
        .get();
    return [
      for (final r in rows) (weekStart: r.weekStart, avgScore: r.avgScore),
    ];
  }

  /// Consecutive calendar days with at least one session, ending today —
  /// or ending yesterday if there is no session yet today.
  Future<int> streakDays(DateTime now) async {
    final rows = await db.select(db.sessions).get();
    final days = <DateTime>{
      for (final r in rows)
        DateTime(r.startedAt.year, r.startedAt.month, r.startedAt.day),
    };
    var cursor = DateTime(now.year, now.month, now.day);
    if (!days.contains(cursor)) {
      cursor = DateTime(cursor.year, cursor.month, cursor.day - 1);
    }
    var streak = 0;
    while (days.contains(cursor)) {
      streak++;
      cursor = DateTime(cursor.year, cursor.month, cursor.day - 1);
    }
    return streak;
  }

  Future<void> saveChatHistory(int sessionId, String json) async {
    await (db.update(db.sessions)..where((s) => s.id.equals(sessionId)))
        .write(SessionsCompanion(chatHistory: Value(json)));
  }

  Future<String?> getSetting(String key) async {
    final row = await (db.select(db.settings)
          ..where((s) => s.key.equals(key)))
        .getSingleOrNull();
    return row?.value;
  }

  Future<void> setSetting(String key, String value) =>
      db.into(db.settings).insertOnConflictUpdate(
            SettingsCompanion.insert(key: key, value: value),
          );

  /// How often each fault shows up across all shots of [stroke].
  /// Returns up to [limit] entries sorted by frequency descending.
  Future<List<({String deviationId, double frequency})>> metricTrendFor(
      String stroke, {
      int limit = 8}) async {
    final allShots = await (db.select(db.shotStats)
          ..where((s) => s.stroke.equals(stroke)))
        .get();
    if (allShots.isEmpty) return [];
    final counts = <String, int>{};
    for (final r in allShots) {
      for (final id in _faultsOf(r)) {
        counts[id] = (counts[id] ?? 0) + 1;
      }
    }
    final total = allShots.length;
    final sorted = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return [
      for (final e in sorted.take(limit))
        (deviationId: e.key, frequency: e.value / total),
    ];
  }

  /// Serializes recent sessions to CSV (no keypoint/video data).
  Future<String> exportSessionsCsv({int limit = 100}) async {
    final sessions = await (db.select(db.sessions)
          ..orderBy([(s) => OrderingTerm.desc(s.startedAt)])
          ..limit(limit))
        .get();
    final buf = StringBuffer();
    buf.writeln(
        'date,type,score,shots,duration_min,strength_1,improvement_1,improvement_2');
    for (final s in sessions) {
      final good =
          (jsonDecode(s.summaryGood) as List).cast<String>();
      final improve =
          (jsonDecode(s.summaryImprove) as List).cast<Map<String, dynamic>>();
      final d = s.startedAt;
      final date =
          '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
      final s1 = good.isNotEmpty ? _csvEsc(good[0]) : '';
      final i1 = improve.isNotEmpty
          ? _csvEsc(improve[0]['title'] as String? ?? '')
          : '';
      final i2 = improve.length > 1
          ? _csvEsc(improve[1]['title'] as String? ?? '')
          : '';
      buf.writeln(
          '$date,${s.type},${s.overallScore.round()},${s.shotsTotal},${s.durationS ~/ 60},$s1,$i1,$i2');
    }
    return buf.toString();
  }

  static String _csvEsc(String s) {
    if (s.contains(',') || s.contains('"') || s.contains('\n')) {
      return '"${s.replaceAll('"', '""')}"';
    }
    return s;
  }

  /// Compact aggregates of up to [limit] sessions before [excludeSessionId],
  /// newest first — fills the chat prompt's "RECENT HISTORY" slot so the
  /// coach can answer "am I improving?" with real prior-session numbers.
  Future<List<Map<String, dynamic>>> historyAggregates({
    required int excludeSessionId,
    int limit = 5,
  }) async {
    final rows = await (db.select(db.sessions)
          ..where((s) => s.id.equals(excludeSessionId).not())
          ..orderBy([(s) => OrderingTerm.desc(s.startedAt)])
          ..limit(limit))
        .get();
    return [
      for (final s in rows)
        {
          'date':
              '${s.startedAt.year}-${s.startedAt.month.toString().padLeft(2, '0')}-${s.startedAt.day.toString().padLeft(2, '0')}',
          'type': s.type,
          'score': s.overallScore.round(),
          'shots': s.shotsTotal,
          if (_topImprovementTitle(s.summaryImprove) != null)
            'top_issue': _topImprovementTitle(s.summaryImprove),
        },
    ];
  }

  static String? _topImprovementTitle(String summaryImprove) {
    try {
      final list =
          (jsonDecode(summaryImprove) as List).cast<Map<String, dynamic>>();
      return list.isEmpty ? null : list.first['title'] as String?;
    } catch (_) {
      return null;
    }
  }

  /// Wipes every table. Irreversible; gated behind a confirm dialog in UI.
  Future<void> deleteAllData() => db.transaction(() async {
        await db.delete(db.shotStats).go();
        await db.delete(db.sessions).go();
        await db.delete(db.strokeTrends).go();
        await db.delete(db.settings).go();
        await db.delete(db.goals).go();
      });

  // ── Goals ─────────────────────────────────────────────────────────────────

  Future<List<Goal>> getActiveGoals() => (db.select(db.goals)
        ..where((g) => g.active.equals(true))
        ..orderBy([(g) => OrderingTerm.desc(g.createdAt)]))
      .get();

  Future<int> insertGoal({
    required String metricId,
    required String stroke,
    required double targetRate,
  }) =>
      db.into(db.goals).insert(
            GoalsCompanion.insert(
              metricId: metricId,
              stroke: stroke,
              targetRate: targetRate,
              createdAt: DateTime.now(),
            ),
          );

  Future<void> deactivateGoal(int id) async {
    await (db.update(db.goals)..where((g) => g.id.equals(id)))
        .write(const GoalsCompanion(active: Value(false)));
  }

  /// Fraction of shots for [stroke] that missed on [metricId].
  Future<double?> goalCurrentRate(String metricId, String stroke) async {
    final shots = await (db.select(db.shotStats)
          ..where((s) => s.stroke.equals(stroke)))
        .get();
    if (shots.isEmpty) return null;
    final missed = shots.where((s) => _faultsOf(s).contains(metricId)).length;
    return missed / shots.length;
  }

  /// Every fault on a shot. Rows from before all faults were stored only
  /// have the worst one.
  static Set<String> _faultsOf(ShotStat shot) {
    final all = {
      for (final d in jsonDecode(shot.deviations) as List)
        (d as Map<String, dynamic>)['id'] as String,
    };
    return all.isEmpty ? {?shot.topDeviationId} : all;
  }
}

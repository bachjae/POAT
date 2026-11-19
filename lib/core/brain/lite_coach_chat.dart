/// Rule-based coach responses for Lite mode — no LLM required.
///
/// Parses session summaryGood / summaryImprove JSON and maps the player's
/// question to a deterministic response drawn from that data.  Streams
/// word-by-word to keep the same streaming feel as the full CoachChat.
library;

import 'dart:async';
import 'dart:convert';

import '../../core/storage/database.dart';

class LiteCoachChat {
  LiteCoachChat({required this.session});

  final Session session;

  late final List<String> _good =
      (jsonDecode(session.summaryGood) as List).cast<String>();

  late final List<Map<String, dynamic>> _improve =
      (jsonDecode(session.summaryImprove) as List).cast<Map<String, dynamic>>();

  Stream<String> ask(String question) async* {
    final reply = _respond(question.toLowerCase());
    for (final word in reply.split(' ')) {
      await Future<void>.delayed(const Duration(milliseconds: 28));
      yield '$word ';
    }
  }

  String _respond(String q) {
    if (_matches(q, ['good', 'well', 'strength', 'strong', 'best', 'right'])) {
      if (_good.isEmpty) {
        return 'Solid baseline across the board — keep your reps consistent.';
      }
      return 'You showed strength in: ${_good.join(', ')}. '
          'Those are your anchors — build from there.';
    }

    if (_matches(q, [
      'improve',
      'work on',
      'fix',
      'weak',
      'problem',
      'drill',
      'practice',
      'next',
      'better',
    ])) {
      if (_improve.isEmpty) {
        return 'Nothing stands out as a critical gap — focus on '
            'consistency and pace variation.';
      }
      final titles = _improve
          .map((m) => m['title'] as String? ?? '')
          .where((s) => s.isNotEmpty)
          .toList();
      return 'Focus areas: ${titles.join(', ')}. '
          'Slow-motion shadow reps first, then live-ball work at 70 percent.';
    }

    if (_matches(q, ['score', 'overall', 'rating', 'how did', 'grade'])) {
      return 'Overall: ${session.overallScore.round()}/100 across '
          '${session.shotsTotal} shots. ${_scoreLabel(session.overallScore.round())}';
    }

    if (_matches(q, ['shot', 'forehand', 'backhand', 'serve', 'volley'])) {
      if (_improve.isNotEmpty) {
        final top = _improve.first['title'] as String? ?? 'technique';
        return 'Top priority shot area: $top. '
            'Deliberate reps on that pattern will move your score fastest.';
      }
      return 'Shot mechanics looked consistent this session — '
          'work on adding depth and variation to your rallies.';
    }

    return 'Not measured — the Coach Brain gives deeper analysis '
        'when active. Your session scored ${session.overallScore.round()}/100 '
        'across ${session.shotsTotal} shots.';
  }

  bool _matches(String q, List<String> keywords) =>
      keywords.any((k) => q.contains(k));

  String _scoreLabel(int score) {
    if (score >= 80) return 'Strong session.';
    if (score >= 60) return 'Solid work — consistency is the next lever.';
    return 'Room to grow — lock in the fundamentals first.';
  }
}

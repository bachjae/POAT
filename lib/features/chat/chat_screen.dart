/// Ask your coach (DESIGN 2.6): post-session Q&A grounded in this session.
///
/// Coach replies stream in. With the Coach Brain loaded the Gemma runner answers; in
/// Lite mode the deterministic [LiteCoachChat] answers from the stored
/// session facts instead — chat always works, and a small banner says
/// which coach is talking.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/brain/coach_chat.dart';
import '../../core/brain/lite_coach.dart';
import '../../core/session/session_insights.dart';
import '../../core/storage/database.dart';

final _sessionProvider = FutureProvider.family<Session?, int>((ref, id) async {
  final sessions = await ref
      .watch(repositoryProvider)
      .watchRecentSessions(limit: 500)
      .first;
  for (final s in sessions) {
    if (s.id == id) return s;
  }
  return null;
});

class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key, required this.sessionId});

  final int sessionId;

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  final _controller = TextEditingController();
  final _scroll = ScrollController();
  List<ChatMessage> _messages = [];
  String _streaming = '';
  bool _busy = false;

  /// Streams the coach's answer — Gemma-backed or Lite, set in [_init].
  Stream<String> Function(String question, List<ChatMessage> prior)? _coachAsk;
  Session? _session;
  bool _liteMode = false;
  bool _hasPhaseData = false;
  bool _hasHistory = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final session = await ref.read(_sessionProvider(widget.sessionId).future);
    if (session == null || !mounted) return;
    final runner = await ref.read(llmRunnerProvider.future);
    final prompts = await ref.read(promptBuilderProvider.future);
    final bank = await ref.read(phraseBankProvider(session.coachId).future);
    final catalog = await ref.read(drillCatalogProvider.future);
    final history = await ref
        .read(repositoryProvider)
        .historyAggregates(excludeSessionId: session.id);
    if (!mounted) return;
    SessionInsights? insights;
    if (session.insights.isNotEmpty) {
      try {
        insights = SessionInsights.fromJson(
          jsonDecode(session.insights) as Map<String, dynamic>,
        );
      } catch (_) {
        // Pre-v4 or malformed row — the coach answers from the summary.
      }
    }
    setState(() {
      _session = session;
      _hasPhaseData = insights?.phaseAverages.isNotEmpty ?? false;
      _hasHistory = history.isNotEmpty;
      _messages = session.chatHistory.isEmpty
          ? []
          : ChatMessage.decodeHistory(session.chatHistory);
      final improvements = [
        for (final i
            in (jsonDecode(session.summaryImprove) as List)
                .cast<Map<String, dynamic>>())
          (
            title: i['title'] as String? ?? '',
            detail: i['detail'] as String? ?? '',
            deviationId: i['deviationId'] as String? ?? '',
          ),
      ];
      if (runner == null) {
        _liteMode = true;
        final lite = LiteCoachChat(
          coachName: bank.personality.name,
          catalog: catalog,
          facts: LiteSessionFacts(
            type: session.type,
            score: session.overallScore.round(),
            shots: session.shotsTotal,
            durationMin: session.durationS ~/ 60,
            skillTier: session.skillTier,
            strengths: (jsonDecode(session.summaryGood) as List).cast<String>(),
            improvements: improvements,
            insights: insights,
            history: [
              for (final h in history)
                (
                  date: h['date'] as String,
                  type: h['type'] as String,
                  score: h['score'] as int,
                  shots: h['shots'] as int,
                ),
            ],
          ),
        );
        _coachAsk = lite.ask;
        return;
      }
      final shots = jsonEncode({
        'type': session.type,
        'score': session.overallScore.round(),
        'shots': session.shotsTotal,
        'duration_min': session.durationS ~/ 60,
        'what_worked': jsonDecode(session.summaryGood),
        'work_on': jsonDecode(session.summaryImprove),
        'skill_tier': session.skillTier,
        if (insights != null) 'insights': insights.toJson(),
      });
      final chat = CoachChat(
        runner: runner,
        prompts: prompts,
        personalityName: bank.personality.name,
        personalityStyle: bank.personality.style,
        sessionJson: shots,
        historyJson: jsonEncode(history),
      );
      _coachAsk = chat.ask;
    });
  }

  String? get _topDeviation {
    final s = _session;
    if (s == null) return null;
    final improve = (jsonDecode(s.summaryImprove) as List)
        .cast<Map<String, dynamic>>();
    return improve.isEmpty ? null : improve.first['deviationId'] as String?;
  }

  void _scrollToEnd() {
    if (!_scroll.hasClients) return;
    _scroll.jumpTo(_scroll.position.maxScrollExtent);
  }

  Future<void> _ask(String question) async {
    final ask = _coachAsk;
    if (ask == null || _busy || question.trim().isEmpty) return;
    // The asker appends 'Player: <question>' itself — pass only the
    // PRIOR transcript or the question shows up twice in the prompt.
    final prior = _messages;
    _controller.clear();
    setState(() {
      _busy = true;
      _streaming = '';
      _messages = [
        ...prior,
        ChatMessage(role: 'player', text: question.trim()),
      ];
    });
    try {
      await for (final token in ask(question.trim(), prior)) {
        if (!mounted) return;
        setState(() => _streaming += token);
        _scrollToEnd();
      }
    } catch (_) {
      _streaming = _streaming.isEmpty
          ? 'That answer did not come through. Ask again.'
          : _streaming;
    }
    if (!mounted) return;
    setState(() {
      _messages = [..._messages, ChatMessage(role: 'coach', text: _streaming)];
      _streaming = '';
      _busy = false;
    });
    await ref
        .read(repositoryProvider)
        .saveChatHistory(
          widget.sessionId,
          ChatMessage.encodeHistory(_messages),
        );
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    final title = session == null
        ? 'Your coach'
        : switch (session.coachId) {
            'coach_k' => 'Coach K',
            'doc' => 'Doc',
            _ => 'Maya',
          };
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 72,
        title: Text(title, style: RcType.title),
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (_liteMode)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  RcDims.screenPadding,
                  10,
                  RcDims.screenPadding,
                  0,
                ),
                child: const Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Answers come from what was measured in this session.',
                    style: RcType.caption,
                  ),
                ),
              ),
            Expanded(
              child: ListView(
                controller: _scroll,
                padding: const EdgeInsets.all(RcDims.screenPadding),
                children: [
                  for (final m in _messages)
                    m.role == 'player'
                        ? _PlayerBubble(text: m.text)
                        : _CoachNote(text: m.text),
                  if (_streaming.isNotEmpty) _CoachNote(text: _streaming),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 8,
                  children: [
                    for (final chip in CoachChat.suggestionChips(
                      _topDeviation,
                      hasPhaseData: _hasPhaseData,
                      hasHistory: _hasHistory,
                    ))
                      ActionChip(
                        label: Text(
                          chip,
                          style: RcType.body.copyWith(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: RcColors.court,
                          ),
                        ),
                        backgroundColor: RcColors.paperDim,
                        side: BorderSide.none,
                        shape: const RoundedRectangleBorder(
                          borderRadius: BorderRadius.all(
                            Radius.circular(RcDims.radius),
                          ),
                        ),
                        onPressed: _busy ? null : () => _ask(chip),
                      ),
                  ],
                ),
              ),
            ),
            Container(
              margin: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              padding: const EdgeInsets.fromLTRB(20, 4, 6, 4),
              decoration: const ShapeDecoration(
                color: RcColors.paperDim,
                shape: StadiumBorder(),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      style: RcType.body,
                      decoration: const InputDecoration(
                        hintText: 'Ask about this session…',
                        hintStyle: RcType.bodyDim,
                        border: InputBorder.none,
                      ),
                      onSubmitted: _ask,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Send',
                    style: IconButton.styleFrom(
                      backgroundColor: RcColors.ball,
                      foregroundColor: RcColors.ink,
                      minimumSize: const Size(48, 48),
                    ),
                    icon: const Icon(Icons.arrow_upward),
                    onPressed: _busy ? null : () => _ask(_controller.text),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlayerBubble extends StatelessWidget {
  const _PlayerBubble({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerRight,
    child: Container(
      margin: const EdgeInsets.only(bottom: 12, left: 48),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      decoration: const BoxDecoration(
        color: RcColors.court,
        borderRadius: BorderRadius.all(Radius.circular(RcDims.radius)),
      ),
      child: Text(text, style: RcType.body.copyWith(color: RcColors.paper)),
    ),
  );
}

/// Coach reply. "Not measured —" answers render dimmed.
class _CoachNote extends StatelessWidget {
  const _CoachNote({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: Container(
      margin: const EdgeInsets.only(bottom: 16, right: 32),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      decoration: const BoxDecoration(
        color: RcColors.paperDim,
        borderRadius: RcDims.corners,
      ),
      child: Text(
        text,
        style: text.startsWith('Not measured —') ? RcType.bodyDim : RcType.body,
      ),
    ),
  );
}

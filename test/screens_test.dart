/// Every main screen, filled with a realistic session, on a small phone with
/// large text: nothing may overflow.
///
/// Set RC_SCREENS=some/folder to also save each screen as a PNG:
///   RC_SCREENS=build/screens flutter test test/screens_test.dart
library;

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rallycoach/app/providers.dart';
import 'package:rallycoach/app/router.dart';
import 'package:rallycoach/app/theme.dart';
import 'package:rallycoach/core/brain/coach_chat.dart';
import 'package:rallycoach/core/brain/model_manager.dart';
import 'package:rallycoach/core/coach/tts_coach.dart';
import 'package:rallycoach/core/engine/engine_types.dart';
import 'package:rallycoach/core/session/orchestrator.dart';
import 'package:rallycoach/core/session/session_insights.dart';
import 'package:rallycoach/core/session/summary_generator.dart';
import 'package:rallycoach/core/storage/database.dart';
import 'package:rallycoach/core/storage/session_repository.dart';
import 'package:rallycoach/features/live_session/camera_setup_screen.dart';
import 'package:rallycoach/features/live_session/live_view.dart';
import 'package:rallycoach/shared/widgets/skeleton_overlay.dart';

const _source = Size(720, 1280);
final _outDir = Platform.environment['RC_SCREENS'];

/// Generated photos as the camera picture, with the poses the bundled model
/// found in them (test/fixtures/camera_*, made with python_lab/vision).
final _pictures = {
  for (final n in const ['leap', 'sunset'])
    n: MemoryImage(File('test/fixtures/camera_$n.jpg').readAsBytesSync()),
};
final _poses =
    jsonDecode(File('test/fixtures/camera_poses.json').readAsStringSync())
        as Map<String, dynamic>;

Widget _camera(String picture) => FittedBox(
  fit: BoxFit.cover,
  clipBehavior: Clip.hardEdge,
  child: SizedBox.fromSize(
    size: _source,
    child: Stack(
      fit: StackFit.expand,
      children: [
        Image(image: _pictures[picture]!, fit: BoxFit.cover),
        SkeletonOverlay(
          frame: PoseFrame(
            timestampMs: 0,
            keypoints: [
              for (final p in _poses[picture] as List)
                [for (final v in p as List) (v as num).toDouble()],
            ],
          ),
          sourceWidth: _source.width.round(),
          sourceHeight: _source.height.round(),
        ),
      ],
    ),
  ),
);

Future<int> _seed(AppDatabase db) async {
  final repo = SessionRepository(db);
  final now = DateTime.now();
  Future<int> add(
    int daysAgo,
    String type,
    double score,
    int shots, {
    String chat = '[]',
  }) => repo.insertSession(
    startedAt: now.subtract(Duration(days: daysAgo)),
    durationS: 60 * (12 + shots ~/ 4),
    type: type,
    coachId: 'coach_k',
    skillTier: 'intermediate',
    overallScore: score,
    summaryGood: jsonEncode(['Contact out in front 88%', 'Elbow angle 81%']),
    summaryImprove: jsonEncode([
      {
        'title': 'Shoulder turn timing',
        'detail': 'late on 19 of 42 shots',
        'deviationId': 'shoulder_turn',
      },
      {
        'title': 'Knee bend',
        'detail': 'legs too straight on 11 of 42 shots',
        'deviationId': 'knee_flexion',
      },
    ]),
    drills: jsonEncode(['early_turn', 'low_base']),
    chatHistory: chat,
    insights: jsonEncode(
      const SessionInsights(
        strokes: {},
        phaseAverages: {'preparation': 58, 'contact': 84, 'follow_through': 79},
        metrics: [],
        timeline: [61, 66, 70, 74, 79, 78],
        consistency: 72,
        bestCleanStreak: 6,
        bestShotIndex: 30,
        bestShotScore: 92,
        bestShotOffsetMs: 734000,
      ).toJson(),
    ),
    shots: [
      for (var i = 0; i < shots; i++)
        (
          stroke: type,
          score: score,
          phaseScores: '{}',
          topDeviationId: i % 9 < 4 ? 'shoulder_turn' : null,
          deviations: jsonEncode([
            if (i % 9 < 4) {'id': 'shoulder_turn', 'severity': .5},
            if (i % 4 == 0) {'id': 'knee_flexion', 'severity': .4},
            if (i % 8 == 0) {'id': 'contact_in_front', 'severity': .3},
          ]),
          tOffsetMs: i * 9000,
        ),
    ],
  );
  await repo.insertGoal(
    metricId: 'shoulder_turn',
    stroke: 'forehand',
    targetRate: .2,
  );
  await add(35, 'forehand', 58, 30);
  await add(28, 'forehand', 61, 36);
  await add(21, 'forehand', 60, 33);
  await add(14, 'forehand', 66, 38);
  await add(7, 'forehand', 69, 40);
  await add(1, 'serve', 63, 24);
  await add(1, 'backhand', 55, 28);
  return add(
    0,
    'forehand',
    74,
    42,
    chat: ChatMessage.encodeHistory(const [
      ChatMessage(role: 'player', text: 'Why was my shoulder turn short?'),
      ChatMessage(
        role: 'coach',
        text:
            'You turned late on 19 of 42 forehands, so the swing was '
            'mostly arm. Turn as soon as you see which side the ball is '
            'coming to, before it bounces.',
      ),
    ]),
  );
}

void main() {
  late AppDatabase db;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    Future<ByteData> bytes(String path) async =>
        ByteData.sublistView(File(path).readAsBytesSync());
    for (final (family, path) in [
      ('Sofia Sans', 'assets/fonts/SofiaSans-Variable.ttf'),
      (
        'Sofia Sans Extra Condensed',
        'assets/fonts/SofiaSansExtraCondensed-Variable.ttf',
      ),
    ]) {
      await (FontLoader(family)..addFont(bytes(path))).load();
    }
    final icons = rootBundle.load('fonts/MaterialIcons-Regular.otf');
    await (FontLoader('MaterialIcons')..addFont(icons)).load();
  });
  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    // A load started in one test's fake clock never finishes in the next.
    (rootBundle as CachingAssetBundle).clear();
  });
  tearDown(() => db.close());

  final boundary = GlobalKey();

  Future<void> save(WidgetTester tester, String name) async {
    if (_outDir == null) return;
    await tester.runAsync(() async {
      final render =
          boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await render.toImage(pixelRatio: 3);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$_outDir/$name.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  /// Runs [body] on a small phone with large text, then on a common one,
  /// which is the one that gets saved.
  void onPhones(String name, Future<void> Function(WidgetTester tester) body) {
    for (final (label, size, scale) in [
      ('small phone, large text', const Size(360, 640), 1.3),
      ('common phone', const Size(390, 844), 1.0),
    ]) {
      testWidgets('$name fits: $label', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        // Room for the status bar and camera.
        tester.view.padding = const FakeViewPadding(top: 44);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await body(tester);
        expect(tester.takeException(), isNull);
        if (scale == 1.0) await save(tester, name);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 10));
      });
    }
  }

  void app(
    String name,
    String Function(int sessionId) path, {
    bool seeded = true,
  }) {
    onPhones(name, (tester) async {
      final id = seeded ? await _seed(db) : 0;
      final router = buildRouter(showOnboarding: false);
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              // No chat model in tests: the rule-based coach answers.
              llmRunnerProvider.overrideWith((ref) async => null),
              brainStatusProvider.overrideWith(
                (ref) async => BrainStatus.absent,
              ),
              drillCatalogProvider.overrideWith(
                (ref) async => DrillCatalog.fromJsonString(
                  File('assets/drills.json').readAsStringSync(),
                ),
              ),
            ],
            child: MaterialApp.router(
              debugShowCheckedModeBanner: false,
              theme: buildRallyCoachTheme(),
              routerConfig: router,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (path(id) != '/home') router.go(path(id));
      // Assets load in real time, which a pumped clock never reaches.
      for (var i = 0; i < 25; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 8)),
        );
      }
      await tester.pumpAndSettle();
    });
  }

  app('home', (_) => '/home');
  app('home_empty', (_) => '/home', seeded: false);
  app('setup', (_) => '/setup');
  app('summary', (id) => '/summary/$id');
  app('progress', (_) => '/progress');
  app('chat', (id) => '/chat/$id');
  app('profile', (_) => '/profile');
  app('welcome', (_) => '/onboarding', seeded: false);

  void screen(String name, Widget Function() child) =>
      onPhones(name, (tester) async {
        await tester.pumpWidget(
          RepaintBoundary(
            key: boundary,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: buildRallyCoachTheme(),
              home: child(),
            ),
          ),
        );
        await tester.runAsync(
          () => Future.wait([
            for (final p in _pictures.values)
              precacheImage(p, boundary.currentContext!),
          ]),
        );
        await tester.pump();
      });

  const stats = LiveStats(
    shots: 17,
    lastScore: 68,
    avgScore: 71,
    focusMetricId: 'contact_height',
  );
  Widget live(
    String text,
    CoachUtteranceKind kind, {
    LiveStats stats = stats,
    bool paused = false,
  }) => LiveView(
    title: 'Serve',
    elapsed: const Duration(minutes: 6, seconds: 42),
    stats: stats,
    paused: paused,
    caption: CaptionEvent(text: text, kind: kind, at: DateTime(2026)),
    camera: _camera('leap'),
    onPauseToggle: () {},
    onBookmark: () {},
    onEnd: () {},
  );
  screen('live_fix', () => live('Reach up', CoachUtteranceKind.cue));
  screen(
    'live_fix_long',
    () => live('Hit it out in front', CoachUtteranceKind.cue),
  );
  screen(
    'live_praise',
    () => live(
      "That's it",
      CoachUtteranceKind.praise,
      stats: const LiveStats(
        shots: 18,
        lastScore: 88,
        avgScore: 72,
        isSessionBest: true,
      ),
    ),
  );
  screen(
    'live_pause_talk',
    () => live(
      '1 of your last 5 were right. Reach up and contact at the highest '
      'comfortable point; drive up from the legs.',
      CoachUtteranceKind.explanation,
    ),
  );
  screen(
    'live_paused',
    () => live('Reach up', CoachUtteranceKind.cue, paused: true),
  );

  CameraSetupView camera({required bool locked, ViewBucket? view}) =>
      CameraSetupView(
        camera: _camera('sunset'),
        locked: locked,
        view: view,
        onClose: () {},
        onSwitchCamera: () {},
        onBegin: () {},
      );
  screen('camera_search', () => camera(locked: false));
  screen(
    'camera_locked',
    () => camera(locked: true, view: ViewBucket.sideRight),
  );
  screen('camera_front', () => camera(locked: true, view: ViewBucket.front));
}

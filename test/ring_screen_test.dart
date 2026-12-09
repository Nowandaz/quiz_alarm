// The quiz shown while an alarm rings: the spelling hint, the "missing
// part" hint, and the "mute right and wrong sounds" setting.
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:quiz_alarm/data/question_repository.dart';
import 'package:quiz_alarm/models/models.dart';
import 'package:quiz_alarm/screens/alarm_ring_screen.dart';
import 'package:quiz_alarm/services/entitlements.dart';
import 'package:quiz_alarm/services/theme_provider.dart';

import 'helpers.dart';

/// Lets the database answer and the screen redraw.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 250));
  }
}

void main() {
  /// Every sound the screen asked the phone to play.
  late List<String> played;

  setUp(() async {
    await resetApp();
    played = [];
    AlarmRingScreen.debugOnSfx = played.add;
    // There is no sound player in tests: calls to it are answered with
    // nothing.
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in [
      'xyz.luan/audioplayers',
      'xyz.luan/audioplayers.global',
    ]) {
      messenger.setMockMethodCallHandler(
        MethodChannel(name),
        (_) async => null,
      );
    }
  });
  tearDown(() {
    AlarmRingScreen.debugOnSfx = null;
    Entitlements.instance.setForTest(null);
  });

  FlutterExceptionHandler? report;

  /// Closes the screen and puts error reporting back (must happen before
  /// the test ends).
  Future<void> close(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
    FlutterError.onError = report;
  }

  /// Opens "Test alarm screen" on a topic holding one typed question.
  /// With [longAnswers], the topic also holds that many long answer
  /// questions.
  Future<void> ring(
    WidgetTester tester, {
    required String answer,
    int longAnswers = 0,
  }) async {
    final topicId = await tester.runAsync(() async {
      await QuestionRepository.ensureReady();
      final topic = await QuestionRepository.addCustomTopic('Ring test');
      await QuestionRepository.addQuestion(
        Question(
          id: 'ring-1',
          topicId: topic.id,
          topic: topic.name,
          type: QuestionType.saq,
          questionText: 'Antidote for paracetamol overdose?',
          correctAnswer: answer,
        ),
      );
      for (var i = 0; i < longAnswers; i++) {
        await QuestionRepository.addQuestion(
          Question(
            id: 'ring-long-$i',
            topicId: topic.id,
            topic: topic.name,
            type: QuestionType.saq,
            questionText: 'List 4 aims of pre-anaesthetic medication ($i).',
            correctAnswer: 'Sedation; amnesia; antisialagogue; analgesia',
            marks: 4,
            longAnswer: true,
            keyPoints: const [
              ['sedation'],
              ['amnesia'],
              ['antisialagogue'],
              ['analgesia'],
            ],
          ),
        );
      }
      return topic.id;
    });
    tester.view.physicalSize = const Size(600, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // The player's event streams have no other end here either.
    report = FlutterError.onError;
    FlutterError.onError = (details) {
      if (details.exception is! MissingPluginException) report?.call(details);
    };
    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => ThemeProvider(),
        child: MaterialApp(
          home: AlarmRingScreen(
            alarm: AlarmItem(
              id: 1,
              time: const TimeOfDay(hour: 7, minute: 0),
              topics: [topicId!],
              label: 'Morning',
              requiredStreak: 3,
            ),
            preview: true,
          ),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.tap(find.text('Submit'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 60)),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('a bank that does not answer never leaves an endless spinner: '
      'the alarm can be retried or dismissed', (tester) async {
    AlarmRingScreen.loadLimit = Duration.zero;
    addTearDown(
      () => AlarmRingScreen.loadLimit = const Duration(seconds: 8),
    );
    await ring(tester, answer: 'Atropine');
    expect(find.text('A question could not be loaded.'), findsOneWidget);
    expect(find.text('Dismiss alarm'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    AlarmRingScreen.loadLimit = const Duration(seconds: 8);
    await tester.tap(find.text('Try again'));
    await settle(tester);
    expect(find.text('A question could not be loaded.'), findsNothing);
    expect(find.byType(TextField), findsOneWidget);
    await close(tester);
  });

  testWidgets('a long answer question is never asked, also in the preview', (
    tester,
  ) async {
    Entitlements.instance.setForTest(PlanLevel.free);
    await ring(tester, answer: 'N-acetylcysteine', longAnswers: 8);
    // The topic's one ordinary question, again after it was answered.
    for (var i = 0; i < 2; i++) {
      expect(find.text('Antidote for paracetamol overdose?'), findsOneWidget);
      expect(find.textContaining('List 4 aims'), findsNothing);
      await type(tester, 'n-acetylcysteine');
      expect(find.text('Correct!'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);
    }
    expect(find.text('Antidote for paracetamol overdose?'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a forgiven typo shows the right spelling', (tester) async {
    Entitlements.instance.setForTest(PlanLevel.free);
    await ring(tester, answer: 'N-acetylcysteine');
    await type(tester, 'n acetyl cystine');
    expect(find.text('Correct!'), findsOneWidget);
    expect(find.text('Spelling: N-acetylcysteine'), findsOneWidget);
    expect(played, ['correct']);
    await close(tester);
  });

  testWidgets('a missing part is named on the review card', (tester) async {
    Entitlements.instance.setForTest(PlanLevel.free);
    await ring(tester, answer: 'Metabolic acidosis + respiratory alkalosis');
    await type(tester, 'metabolic acidosis');
    expect(find.text('Not quite'), findsOneWidget);
    expect(find.text('Missing: respiratory alkalosis'), findsOneWidget);
    expect(played, ['wrong']);
    await close(tester);
  });

  testWidgets('muted: no right or wrong sound is played', (tester) async {
    await tester.runAsync(() => resetApp(prefs: {'muteAnswerSounds': true}));
    Entitlements.instance.setForTest(PlanLevel.free);
    await ring(tester, answer: 'Naloxone');
    await type(tester, 'flumazenil');
    expect(find.text('Not quite'), findsOneWidget);
    expect(played, isEmpty);
    await close(tester);
  });
}

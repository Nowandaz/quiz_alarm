// Widget tests for the Arena tab: Challenge live rooms, Squads,
// notices/blocks and async challenge play. All HTTP is faked; Realtime is
// switched off so no socket is opened.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quiz_alarm/data/app_database.dart';
import 'package:quiz_alarm/data/question_repository.dart';
import 'package:quiz_alarm/screens/arena/arena_challenge_play_screen.dart';
import 'package:quiz_alarm/screens/arena/arena_notices_screen.dart';
import 'package:quiz_alarm/screens/arena/arena_room_screen.dart';
import 'package:quiz_alarm/screens/arena/arena_squads_view.dart';
import 'package:quiz_alarm/screens/arena/arena_widgets.dart';
import 'package:quiz_alarm/screens/history_screen.dart';
import 'package:quiz_alarm/screens/tabs/arena_tab.dart';
import 'package:quiz_alarm/services/arena_client.dart';
import 'package:quiz_alarm/services/arena_realtime.dart';

import 'helpers.dart';

String apiPath(http.Request r) => r.url.path.replaceFirst('/brainwake', '');

Map<String, dynamic> decodeBody(http.Request r) =>
    r.body.isEmpty ? const {} : jsonDecode(r.body) as Map<String, dynamic>;

Future<void> settle(WidgetTester tester, {int pumps = 6}) async {
  for (var i = 0; i < pumps; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> show(WidgetTester tester, Widget child) async {
  tester.view.physicalSize = const Size(430, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: child)));
  await settle(tester);
}

String nowIso() => DateTime.now().toUtc().toIso8601String();

Map<String, dynamic> status({
  bool canHost = false,
  bool premium = false,
  String? username = 'tester',
}) => {
  'can_host': canHost,
  'username': username,
  'premium_questions': premium,
  'room_max_players': 10,
  'max_live_rooms': 15,
  'lobby_minutes': 30,
  'retention_minutes': 30,
  'max_questions': 20,
  'min_seconds': 5,
  'max_seconds': 120,
  'squad_max_members': 30,
  'squad_min_answers': 10,
  'timezone': 'Africa/Nairobi',
  'code_alphabet': 'ACDEFHJKMNPRTUVWXY34679',
};

Map<String, dynamic> roomState({
  required bool isHost,
  required String status,
  int currentIndex = 0,
  String reveal = 'each',
  String name = 'Physiology finals',
  int questionCount = 2,
  int secondsPerQuestion = 30,
  int attempt = 1,
  List<String> topics = const ['t1'],
  List<String> units = const [],
  DateTime? startsAt,
  Map<String, dynamic>? question,
  Map<String, dynamic>? yourAnswer,
  List<dynamic>? results,
}) {
  final now = DateTime.now().toUtc();
  final inCountdown = status == 'playing' && currentIndex < 1;
  final startAt =
      startsAt ??
      (inCountdown ? now.add(const Duration(seconds: 5)) : null);
  return {
    'room': {
      'id': 'r1',
      'code': 'ACDF34',
      'name': name,
      'share_url': 'https://brainoclock.onrender.com/join.html?room=ACDF34',
      'host_id': 'host',
      'host_name': 'Host One',
      'status': status,
      'question_count': questionCount,
      'seconds_per_question': secondsPerQuestion,
      'reveal_mode': reveal,
      'uses_premium': false,
      'current_index': currentIndex,
      'attempt': attempt,
      'starts_at': startAt?.toIso8601String(),
      'question_started_at': inCountdown ? null : now.toIso8601String(),
      'question_deadline': inCountdown
          ? null
          : now.add(const Duration(seconds: 30)).toIso8601String(),
      'expires_at': now.add(const Duration(minutes: 30)).toIso8601String(),
      'started_at': status == 'playing' ? now.toIso8601String() : null,
      'finished_at': status == 'lobby' ? null : now.toIso8601String(),
      'created_at': now.toIso8601String(),
      'topics': topics,
      'units': units,
      'is_host': isHost,
      'server_time': now.toIso8601String(),
    },
    'players': [
      {
        'user_id': 'host',
        'display_name': 'Host One',
        'is_host': true,
        'is_you': isHost,
        'left': false,
        'answered_current': false,
      },
      {
        'user_id': 'guest',
        'display_name': 'Free Two',
        'is_host': false,
        'is_you': !isHost,
        'left': false,
        'answered_current': false,
      },
    ],
    'you': {
      'user_id': isHost ? 'host' : 'guest',
      'left': false,
      'answered_current': yourAnswer != null,
      'score': 0,
      'correct_count': 0,
      'answered_count': 0,
      'total_time_ms': 0,
    },
    'question': question,
    'your_answer': yourAnswer,
    'results': results ?? const [],
  };
}

Map<String, dynamic> liveQuestion() => {
  'position': 1,
  'id': 'arena-q1',
  'type': 'saq',
  'text': 'Which hormone raises blood glucose?',
  'options': <String>[],
  'image_path': '',
};

void main() {
  setUp(() async {
    ArenaRealtime.enabled = false;
    debugArenaShare = null;
    await resetApp(signedIn: true);
  });
  tearDown(() {
    debugArenaShare = null;
    ArenaRealtime.enabled = true;
  });

  testWidgets('free player joins a room by code and leaves the lobby', (
    tester,
  ) async {
    final calls = <String>[];
    final shared = <String>[];
    debugArenaShare = (text, {subject, title}) async => shared.add(text);
    final lobby = roomState(isHost: false, status: 'lobby');
    ArenaClient.httpClient = MockClient((req) async {
      final path = apiPath(req);
      calls.add('${req.method} $path');
      if (path == '/v1/arena/status') return ok(status());
      if (path == '/v1/arena/rooms' && req.method == 'GET') {
        return ok({'rooms': []});
      }
      if (path == '/v1/arena/squads') return ok({'squads': []});
      if (path == '/v1/arena/notices') return ok({'unread': 0, 'notices': []});
      if (path == '/v1/arena/rooms/join') {
        expect(decodeBody(req)['code'], 'ACDF34');
        return ok(lobby);
      }
      if (path == '/v1/arena/rooms/r1' && req.method == 'GET') {
        return ok(lobby);
      }
      if (path == '/v1/arena/rooms/r1/leave') {
        return ok({'left': true, 'room_ended': false, 'status': 'lobby'});
      }
      return http.Response('unexpected ${req.method} $path', 500);
    });

    await show(tester, const ArenaTab());
    expect(find.text('Live rooms'), findsOneWidget);
    expect(find.text('Hosting needs a plan'), findsOneWidget);
    expect(find.text('Squads'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, 'acdf34');
    await tester.tap(find.widgetWithText(FilledButton, 'Join'));
    await settle(tester);

    expect(find.text('ACDF34'), findsOneWidget);
    expect(find.text('Host One'), findsOneWidget);
    expect(find.textContaining('Free Two'), findsOneWidget);
    expect(find.text('Waiting for the host to start...'), findsOneWidget);

    await tester.tap(find.byTooltip('Share room link'));
    await settle(tester);
    expect(shared, hasLength(1));
    expect(shared.single, contains('ACDF34'));
    expect(
      shared.single,
      contains('https://brainoclock.onrender.com/join.html?room=ACDF34'),
    );

    await tester.tap(find.widgetWithText(TextButton, 'Leave'));
    await settle(tester);
    expect(find.text('Live rooms'), findsOneWidget);
    expect(calls, contains('POST /v1/arena/rooms/join'));
    expect(calls, contains('POST /v1/arena/rooms/r1/leave'));

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('host starts a room, gets ready, then answers with server score', (
    tester,
  ) async {
    await QuestionRepository.ensureReady();
    final db = await AppDatabase.instance;
    final before = (await db.query('questions')).length;
    var phase = 'lobby';
    final question = liveQuestion();
    Map<String, dynamic> state() => switch (phase) {
      'lobby' => roomState(isHost: true, status: 'lobby'),
      'countdown' => roomState(
        isHost: true,
        status: 'playing',
        currentIndex: 0,
        startsAt: DateTime.now().toUtc().add(const Duration(seconds: 5)),
      ),
      _ => roomState(
        isHost: true,
        status: 'playing',
        currentIndex: 1,
        question: question,
      ),
    };

    final answerBodies = <Map<String, dynamic>>[];
    ArenaClient.httpClient = MockClient((req) async {
      final path = apiPath(req);
      if (path == '/v1/arena/rooms/r1' && req.method == 'GET') {
        return ok(state());
      }
      if (path == '/v1/arena/rooms/r1/start') {
        phase = 'countdown';
        return ok(state());
      }
      if (path == '/v1/arena/rooms/r1/answer') {
        final body = decodeBody(req);
        answerBodies.add(body);
        return ok({
          'reveal_mode': 'each',
          'room_status': 'playing',
          'finished': false,
          'answer': {
            'position': 1,
            'question_id': 'arena-q1',
            'submitted': true,
            'correct': true,
            'elapsed_ms': 4150,
            'points': 1417,
            'correct_answer': 'Glucagon',
            'explanation': 'Raises blood glucose.',
          },
        });
      }
      return http.Response('unexpected $path', 500);
    });

    await show(tester, const ArenaRoomScreen(roomId: 'r1', initial: null));
    // The room state arrives from GET /rooms/r1.
    expect(find.text('ACDF34'), findsOneWidget);
    expect(
      find.text('https://brainoclock.onrender.com/join.html?room=ACDF34'),
      findsOneWidget,
    );
    expect(find.text('Physiology finals'), findsWidgets);
    expect(find.text('Start room'), findsOneWidget);
    await tester.tap(find.text('Start room'));
    await settle(tester);

    // The room first shows a get-ready countdown with no question loaded.
    expect(find.text('Get ready!'), findsOneWidget);
    expect(find.textContaining('The first question starts in'), findsOneWidget);
    expect(find.text('Which hormone raises blood glucose?'), findsNothing);

    // Once the countdown ends, the next poll brings the first question.
    phase = 'playing';
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    expect(find.text('Question 1 of 2'), findsOneWidget);
    expect(find.text('Which hormone raises blood glucose?'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'Glucagon');
    await tester.tap(find.text('Submit answer'));
    await settle(tester);

    expect(find.text('Correct!'), findsOneWidget);
    expect(find.textContaining('+1417 pts'), findsOneWidget);
    expect(
      find.textContaining('stays up for at least 5 seconds'),
      findsOneWidget,
    );
    expect(answerBodies, hasLength(1));
    expect(answerBodies.first['question_id'], 'arena-q1');
    expect(answerBodies.first['answer'], 'Glucagon');
    expect(
      RegExp(r'^[0-9a-f-]{36}$')
          .hasMatch(answerBodies.first['client_answer_id'] as String),
      isTrue,
    );

    // The live Arena question stayed out of the local bank.
    final after = await db.query('questions');
    expect(after.length, before);
    expect(
      after.any(
        (r) =>
            r['id'] == 'arena-q1' ||
            (r['text'] as String?)?.contains('Which hormone') == true,
      ),
      isFalse,
    );

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('host edits lobby setup keeping the same room and code', (
    tester,
  ) async {
    final updateBodies = <Map<String, dynamic>>[];
    var updated = false;
    Map<String, dynamic> state() => updated
        ? roomState(
            isHost: true,
            status: 'lobby',
            name: 'Renamed finals',
            reveal: 'end',
            topics: const ['t2'],
          )
        : roomState(isHost: true, status: 'lobby');

    ArenaClient.httpClient = MockClient((req) async {
      final path = apiPath(req);
      if (path == '/v1/arena/status') return ok(status(canHost: true));
      if (path == '/v1/arena/rooms/r1' && req.method == 'GET') {
        return ok(state());
      }
      if (path == '/v1/arena/rooms/r1/update') {
        final body = decodeBody(req);
        updateBodies.add(body);
        updated = true;
        return ok(state());
      }
      return http.Response('unexpected ${req.method} $path', 500);
    });

    await show(tester, const ArenaRoomScreen(roomId: 'r1'));
    expect(find.text('Physiology finals'), findsWidgets);
    expect(find.text('Edit room'), findsOneWidget);
    await tester.tap(find.text('Edit room'));
    await settle(tester);

    final dialog = find.byType(AlertDialog);
    expect(dialog, findsOneWidget);
    expect(
      find.descendant(of: dialog, matching: find.text('Selected 1 topic')),
      findsOneWidget,
    );
    final nameField = find.descendant(
      of: dialog,
      matching: find.byType(TextField),
    );
    await tester.enterText(nameField, '  Renamed finals  ');
    await tester.tap(find.text('At the end'));
    await tester.pump();
    await tester.tap(find.text('Save changes'));
    await settle(tester);

    expect(updateBodies, hasLength(1));
    expect(updateBodies.single['name'], 'Renamed finals');
    expect(updateBodies.single['topics'], ['t1']);
    expect(updateBodies.single['units'], isEmpty);
    expect(updateBodies.single['question_count'], 2);
    expect(updateBodies.single['seconds_per_question'], 30);
    expect(updateBodies.single['reveal_mode'], 'end');

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Renamed finals'), findsWidgets);
    expect(find.text('ACDF34'), findsOneWidget);
    expect(find.text('Reveal at end'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('end-reveal room hides the verdict until the game finishes', (
    tester,
  ) async {
    var answered = false;
    Map<String, dynamic> state() {
      if (!answered) {
        return roomState(
          isHost: false,
          status: 'playing',
          currentIndex: 1,
          reveal: 'end',
          question: liveQuestion(),
        );
      }
      return roomState(
        isHost: false,
        status: 'playing',
        currentIndex: 1,
        reveal: 'end',
        yourAnswer: {
          'position': 1,
          'question_id': 'arena-q1',
          'answered_at': 'now',
          'submitted': true,
        },
      );
    }

    ArenaClient.httpClient = MockClient((req) async {
      final path = apiPath(req);
      if (path == '/v1/arena/rooms/r1' && req.method == 'GET') {
        return ok(state());
      }
      if (path == '/v1/arena/rooms/r1/answer') {
        answered = true;
        // The API strips the verdict and answer key while play continues.
        return ok({
          'reveal_mode': 'end',
          'room_status': 'playing',
          'finished': false,
          'answer': {
            'position': 1,
            'question_id': 'arena-q1',
            'answered_at': 'now',
            'submitted': true,
          },
        });
      }
      return http.Response('unexpected $path', 500);
    });

    await show(tester, const ArenaRoomScreen(roomId: 'r1'));
    expect(find.text('Which hormone raises blood glucose?'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'Glucagon');
    await tester.tap(find.text('Submit answer'));
    await settle(tester);

    expect(find.text('Answer submitted'), findsOneWidget);
    expect(find.textContaining('reveal when the room ends'), findsOneWidget);
    expect(find.text('Correct!'), findsNothing);
    expect(find.textContaining('+1417'), findsNothing);
    expect(find.textContaining('Answer:'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('submitted answer stays revealed while the server holds it', (
    tester,
  ) async {
    var answered = false;
    ArenaClient.httpClient = MockClient((req) async {
      final path = apiPath(req);
      if (path == '/v1/arena/rooms/r1' && req.method == 'GET') {
        return ok(
          roomState(
            isHost: true,
            status: 'playing',
            currentIndex: 1,
            question: answered ? null : liveQuestion(),
            yourAnswer: answered
                ? {
                    'position': 1,
                    'question_id': 'arena-q1',
                    'answered_at': nowIso(),
                    'submitted': true,
                    'answer': 'Glucagon',
                    'correct': true,
                    'elapsed_ms': 1200,
                    'points': 1417,
                    'correct_answer': 'Glucagon',
                    'explanation': 'Raises blood glucose.',
                  }
                : null,
          ),
        );
      }
      if (path == '/v1/arena/rooms/r1/answer') {
        answered = true;
        return ok({
          'reveal_mode': 'each',
          'room_status': 'playing',
          'finished': false,
          'answer': {
            'position': 1,
            'question_id': 'arena-q1',
            'submitted': true,
            'correct': true,
            'elapsed_ms': 1200,
            'points': 1417,
            'correct_answer': 'Glucagon',
            'explanation': 'Raises blood glucose.',
          },
        });
      }
      return http.Response('unexpected $path', 500);
    });

    await show(tester, const ArenaRoomScreen(roomId: 'r1'));
    await tester.enterText(find.byType(TextField).first, 'Glucagon');
    await tester.tap(find.text('Submit answer'));
    await settle(tester);

    expect(find.text('Correct!'), findsOneWidget);
    expect(find.textContaining('+1417 pts'), findsOneWidget);

    // Still held by the server: a polled state without a live question keeps
    // the revealed answer visible.
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    expect(find.text('Correct!'), findsOneWidget);
    expect(find.textContaining('+1417 pts'), findsOneWidget);
    expect(find.text('Which hormone raises blood glucose?'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('squad detail shows members, approval, challenge and board', (
    tester,
  ) async {
    final decided = <Map<String, dynamic>>[];
    final shared = <String>[];
    debugArenaShare = (text, {subject, title}) async => shared.add(text);
    final squad = {
      'id': 's1',
      'name': 'Study crew',
      'owner_id': 'host',
      'owner_name': 'Host One',
      'invite_code': 'INV123',
      'ranking_stats': ['correct_answers', 'accuracy'],
      'is_owner': true,
      'is_admin': false,
      'your_role': 'owner',
      'member_count': 2,
      'share_url': 'https://brainoclock.onrender.com/join.html?squad=INV123',
      'created_at': nowIso(),
      'updated_at': nowIso(),
    };
    final proposal = {
      'id': 'c-pending',
      'squad_id': 's1',
      'status': 'pending',
      'question_count': 2,
      'deadline': DateTime.now()
          .toUtc()
          .add(const Duration(days: 2))
          .toIso8601String(),
      'uses_premium': false,
      'proposed_by': 'guest',
      'proposed_by_name': 'Free Two',
      'topics': [
        {'id': 't1', 'name': 'Renal physiology'},
      ],
      'playable': false,
    };
    final open = {
      'id': 'c-open',
      'squad_id': 's1',
      'status': 'open',
      'question_count': 3,
      'deadline': DateTime.now()
          .toUtc()
          .add(const Duration(days: 3))
          .toIso8601String(),
      'uses_premium': true,
      'proposed_by': 'host',
      'proposed_by_name': 'Host One',
      'topics': [
        {'id': 't2', 'name': 'Cardiology'},
      ],
      'playable': true,
      'play': null,
    };
    final detail = {
      'squad': squad,
      'members': [
        {
          'user_id': 'host',
          'display_name': 'Host One',
          'role': 'owner',
          'joined_at': nowIso(),
          'is_you': true,
        },
        {
          'user_id': 'guest',
          'display_name': 'Free Two',
          'role': 'member',
          'joined_at': nowIso(),
          'is_you': false,
        },
      ],
      'pending_proposals': [proposal],
      'my_pending': [],
      'open_challenges': 1,
      'unread_notices': 0,
    };
    ArenaClient.httpClient = MockClient((req) async {
      final path = apiPath(req);
      if (path == '/v1/arena/status') return ok(status());
      if (path == '/v1/arena/rooms') return ok({'rooms': []});
      if (path == '/v1/arena/notices') return ok({'unread': 0, 'notices': []});
      if (path == '/v1/arena/squads') {
        return ok({
          'squads': [
            {
              'id': 's1',
              'name': 'Study crew',
              'owner_name': 'Host One',
              'is_owner': true,
              'member_count': 2,
              'pending_count': 1,
              'open_challenges': 1,
              'unread_notices': 0,
            },
          ],
        });
      }
      if (path == '/v1/arena/squads/s1') return ok(detail);
      if (path == '/v1/arena/squads/s1/challenges') {
        return ok({
          'squad_id': 's1',
          'is_owner': true,
          'open': [open],
          'pending': [proposal],
        });
      }
      if (path == '/v1/arena/squads/s1/messages' && req.method == 'GET') {
        return ok({
          'squad_id': 's1',
          'messages': [
            {
              'id': 'm1',
              'squad_id': 's1',
              'user_id': 'guest',
              'display_name': 'Free Two',
              'is_you': false,
              'body': 'Good luck in the next challenge!',
              'created_at': nowIso(),
              'can_delete': true,
            },
          ],
        });
      }
      if (path == '/v1/arena/squads/s1/board') {
        return ok({
          'squad_id': 's1',
          'period': req.url.queryParameters['period'] ?? 'week',
          'timezone': 'Africa/Nairobi',
          'ranking_stats': ['correct_answers', 'accuracy'],
          'min_answers': 10,
          'rows': [
            {
              'user_id': 'host',
              'display_name': 'Host One',
              'is_you': true,
              'rank': 1,
              'correct_answers': 12,
              'questions_answered': 15,
              'accuracy': 80.0,
              'practice_time_ms': 5000,
              'average_answer_ms': 4000.0,
              'alarms_dismissed': 2,
              'active_days': 4,
            },
            {
              'user_id': 'guest',
              'display_name': 'Free Two',
              'is_you': false,
              'rank': 2,
              'correct_answers': 3,
              'questions_answered': 5,
              'accuracy': null,
              'practice_time_ms': 0,
              'average_answer_ms': null,
              'alarms_dismissed': 0,
              'active_days': 1,
            },
          ],
        });
      }
      if (path == '/v1/arena/challenges/c-pending/decide') {
        decided.add(decodeBody(req));
        return ok({...proposal, 'status': 'open'});
      }
      return http.Response('unexpected ${req.method} $path', 500);
    });

    await show(tester, const ArenaTab());
    await tester.tap(find.text('Squads'));
    await settle(tester);
    expect(find.text('Study crew'), findsOneWidget);
    expect(find.text('1 to approve'), findsOneWidget);

    await tester.tap(
      find.ancestor(
        of: find.text('Study crew'),
        matching: find.byType(ListTile),
      ),
    );
    await settle(tester);

    // Members is the first tab: share link, invite code and member removal.
    expect(find.text('Invite code: '), findsOneWidget);
    expect(find.text('INV123'), findsOneWidget);
    expect(
      find.text('https://brainoclock.onrender.com/join.html?squad=INV123'),
      findsOneWidget,
    );
    expect(find.text('Members (2)'), findsOneWidget);
    expect(find.text('Free Two'), findsOneWidget);

    await tester.ensureVisible(find.byTooltip('Share squad link'));
    await tester.tap(find.byTooltip('Share squad link'));
    await settle(tester);
    expect(shared, hasLength(1));
    expect(shared.single, contains('INV123'));
    expect(
      shared.single,
      contains('https://brainoclock.onrender.com/join.html?squad=INV123'),
    );

    // Challenges holds proposals and the posting action.
    await tester.tap(find.text('Challenges'));
    await settle(tester);
    expect(find.text('Post a challenge'), findsOneWidget);
    expect(find.text('Proposals to approve (1)'), findsOneWidget);
    expect(find.textContaining('Renal physiology'), findsOneWidget);
    expect(find.textContaining('Cardiology'), findsOneWidget);

    await tester.ensureVisible(find.text('Approve'));
    await tester.tap(find.text('Approve'));
    await settle(tester);
    expect(decided, [
      {'approve': true},
    ]);

    // Leaderboard no longer promises an average-time description.
    await tester.tap(find.text('Leaderboard'));
    await settle(tester);
    expect(
      find.textContaining('Correct answers: 12 · Accuracy: 80.0%'),
      findsOneWidget,
    );
    expect(find.textContaining('average time'), findsNothing);

    // Chat is a member-only tab with messages and deletion for the owner.
    await tester.tap(find.text('Chat'));
    await settle(tester);
    expect(find.text('Good luck in the next challenge!'), findsOneWidget);
    expect(find.byTooltip('Message options'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('async challenge play marks an answer, scores and shows board', (
    tester,
  ) async {
    var answered = false;
    ArenaClient.httpClient = MockClient((req) async {
      final path = apiPath(req);
      if (path == '/v1/arena/challenges/c1/start') {
        return ok({
          'challenge': {
            'id': 'c1',
            'status': 'open',
            'question_count': 1,
            'deadline': DateTime.now()
                .toUtc()
                .add(const Duration(days: 1))
                .toIso8601String(),
            'topics': [
              {'id': 't1', 'name': 'Cardiology'},
            ],
          },
          'play': {
            'id': 'p1',
            'challenge_id': 'c1',
            'status': 'playing',
            'score': 0,
            'correct_count': 0,
            'answered_count': 0,
            'total_time_ms': 0,
          },
        });
      }
      if (path == '/v1/arena/challenges/c1/question') {
        return ok({
          'finished': false,
          'question_count': 1,
          'play': {
            'id': 'p1',
            'challenge_id': 'c1',
            'status': 'playing',
            'score': 0,
            'correct_count': 0,
            'answered_count': 0,
            'total_time_ms': 0,
          },
          'question': {
            'position': 1,
            'id': 'cq1',
            'type': 'mcq',
            'text': 'Which drug blocks beta-1?',
            'options': [
              'Atenolol',
              'Atropine',
              'Digoxin',
              'Heparin',
              'Aspirin',
            ],
            'image_path': '',
          },
          'opened_at': nowIso(),
        });
      }
      if (path == '/v1/arena/challenges/c1/answer') {
        answered = true;
        final body = decodeBody(req);
        expect(body['question_id'], 'cq1');
        expect(body['answer'], 'Atenolol');
        return ok({
          'play': {
            'id': 'p1',
            'challenge_id': 'c1',
            'status': 'finished',
            'score': 1000,
            'correct_count': 1,
            'answered_count': 1,
            'total_time_ms': 2500,
          },
          'question_count': 1,
          'finished': true,
          'answer': {
            'position': 1,
            'question_id': 'cq1',
            'answer': 'Atenolol',
            'correct': true,
            'elapsed_ms': 2500,
            'points': 1000,
            'answered_at': nowIso(),
            'correct_answer': 'Atenolol',
            'alt_answers': [],
            'explanation': 'Beta-1 blocker.',
          },
        });
      }
      if (path == '/v1/arena/challenges/c1') {
        expect(answered, isTrue);
        return ok({
          'challenge': {
            'id': 'c1',
            'status': 'open',
            'question_count': 1,
            'topics': [
              {'id': 't1', 'name': 'Cardiology'},
            ],
          },
          'board': [
            {
              'user_id': 'u1',
              'display_name': 'Me',
              'is_you': true,
              'rank': 1,
              'status': 'finished',
              'score': 1000,
              'correct_count': 1,
              'answered_count': 1,
              'question_count': 1,
              'total_time_ms': 2500,
            },
          ],
        });
      }
      if (path == '/v1/arena/challenges/c1/review') {
        return ok({
          'challenge': {
            'id': 'c1',
            'question_count': 1,
            'topics': [
              {'id': 't1', 'name': 'Cardiology'},
            ],
          },
          'play': {'score': 1000, 'correct_count': 1},
          'questions': [
            {
              'position': 1,
              'type': 'mcq',
              'text': 'Which drug blocks beta-1?',
              'options': ['Atenolol', 'Atropine'],
              'image_path': '',
              'your_answer': {
                'answer': 'Atenolol',
                'correct': true,
                'points': 1000,
                'elapsed_ms': 2500,
              },
              'correct_answer': 'Atenolol',
              'explanation': 'Beta-1 blocker.',
            },
          ],
        });
      }
      return http.Response('unexpected $path', 500);
    });

    await show(tester, const ArenaChallengePlayScreen(challengeId: 'c1'));
    expect(find.text('Which drug blocks beta-1?'), findsOneWidget);
    await tester.tap(find.text('Atenolol'));
    await tester.pump();
    await tester.tap(find.text('Submit answer'));
    await settle(tester);

    expect(find.text('Correct!'), findsOneWidget);
    expect(find.textContaining('+1000 pts'), findsOneWidget);
    expect(find.text('See results'), findsOneWidget);

    await tester.tap(find.text('See results'));
    await settle(tester);
    expect(find.text('Challenge complete'), findsOneWidget);
    expect(find.text('You placed #1'), findsOneWidget);
    expect(find.textContaining('Me (you)'), findsOneWidget);
    expect(find.text('Back to squad'), findsOneWidget);
    expect(find.text('Review answers'), findsOneWidget);

    await tester.tap(find.text('Review answers'));
    await settle(tester);
    expect(find.text('Beta-1 blocker.'), findsOneWidget);
    expect(find.text('Correct answer'), findsOneWidget);
  });

  testWidgets('notices mark read and blocked players can be unblocked', (
    tester,
  ) async {
    final readBodies = <Map<String, dynamic>>[];
    final blocks = <String>[];
    ArenaClient.httpClient = MockClient((req) async {
      final path = apiPath(req);
      if (path == '/v1/arena/notices') {
        return ok({
          'unread': 1,
          'notices': [
            {
              'id': 'n1',
              'squad_id': 's1',
              'squad_name': 'Study crew',
              'challenge_id': 'c1',
              'challenge_deadline': DateTime.now()
                  .toUtc()
                  .add(const Duration(days: 2))
                  .toIso8601String(),
              'kind': 'challenge_posted',
              'is_read': false,
            },
          ],
        });
      }
      if (path == '/v1/arena/notices/read') {
        readBodies.add(decodeBody(req));
        return ok({'marked': 1, 'unread': 0});
      }
      if (path == '/v1/arena/blocks' && req.method == 'GET') {
        return ok({
          'blocks': [
            {'user_id': 'u9', 'display_name': 'Troll', 'created_at': nowIso()},
          ],
        });
      }
      if (path == '/v1/arena/blocks/remove') {
        blocks.add(decodeBody(req)['user_id'] as String);
        return ok({'blocked': false, 'user_id': 'u9'});
      }
      return http.Response('unexpected $path', 500);
    });

    await show(tester, const ArenaNoticesScreen());
    expect(find.text('Notices (1 unread)'), findsOneWidget);
    expect(find.text('New challenge in Study crew'), findsOneWidget);
    await tester.tap(find.text('New challenge in Study crew'));
    await settle(tester);
    expect(readBodies, [
      {
        'ids': ['n1'],
      },
    ]);
    expect(find.text('Notices'), findsOneWidget);

    await show(tester, const ArenaBlocksScreen());
    expect(find.text('Troll'), findsOneWidget);
    await tester.tap(find.text('Unblock'));
    await settle(tester);
    expect(blocks, ['u9']);
    expect(find.text('Troll'), findsNothing);
    expect(find.textContaining('You have not blocked anyone'), findsOneWidget);
  });

  testWidgets('finished room shares its link and reviews every answer', (
    tester,
  ) async {
    final finished = roomState(
      isHost: true,
      status: 'finished',
      currentIndex: 2,
      results: [
        {
          'rank': 1,
          'user_id': 'host',
          'display_name': 'Host One',
          'is_you': true,
          'score': 1417,
          'correct_count': 1,
          'answered_count': 2,
          'total_time_ms': 5000,
        },
        {
          'rank': 2,
          'user_id': 'guest',
          'display_name': 'Free Two',
          'is_you': false,
          'score': 0,
          'correct_count': 0,
          'answered_count': 2,
          'total_time_ms': 0,
        },
      ],
    );
    var reviewCalls = 0;
    ArenaClient.httpClient = MockClient((req) async {
      final path = apiPath(req);
      if (path == '/v1/arena/rooms/r1' && req.method == 'GET') {
        return ok(finished);
      }
      if (path == '/v1/arena/rooms/r1/review') {
        reviewCalls++;
        return ok({
          'room': finished['room'],
          'questions': [
            {
              'position': 1,
              'type': 'saq',
              'text': 'Which hormone raises blood glucose?',
              'options': <String>[],
              'image_path': '',
              'your_answer': {
                'answer': 'Insulin',
                'correct': false,
                'points': 0,
                'elapsed_ms': 4200,
              },
              'correct_answer': 'Glucagon',
              'explanation': 'Alpha cells release glucagon.',
            },
          ],
        });
      }
      return http.Response('unexpected ${req.method} $path', 500);
    });

    await show(tester, ArenaRoomScreen(roomId: 'r1', initial: finished));
    expect(find.text('Physiology finals · Final leaderboard'), findsOneWidget);
    expect(find.text('Review answers'), findsOneWidget);
    expect(find.text('Rematch in this room'), findsOneWidget);

    await tester.tap(find.text('Review answers'));
    await settle(tester);
    expect(reviewCalls, 1);
    expect(find.text('Which hormone raises blood glucose?'), findsOneWidget);
    expect(find.text('Insulin'), findsOneWidget);
    expect(find.text('Glucagon'), findsOneWidget);
    expect(find.text('Not quite'), findsOneWidget);
    expect(find.text('Alpha cells release glucagon.'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('squad admins remove members and chat sends and deletes', (
    tester,
  ) async {
    final calls = <String>[];
    final messages = <Map<String, dynamic>>[];
    var detail = <String, dynamic>{
      'squad': {
        'id': 's1',
        'name': 'Study crew',
        'owner_id': 'host',
        'owner_name': 'Host One',
        'invite_code': 'INV123',
        'ranking_stats': ['correct_answers'],
        'is_owner': false,
        'is_admin': true,
        'your_role': 'member',
        'member_count': 3,
        'share_url': 'https://brainoclock.onrender.com/join.html?squad=INV123',
        'created_at': nowIso(),
        'updated_at': nowIso(),
      },
      'members': [
        {
          'user_id': 'host',
          'display_name': 'Host One',
          'role': 'owner',
          'joined_at': nowIso(),
          'is_you': false,
        },
        {
          'user_id': 'admin',
          'display_name': 'App Admin',
          'role': 'member',
          'joined_at': nowIso(),
          'is_you': true,
        },
        {
          'user_id': 'guest',
          'display_name': 'Guest Three',
          'role': 'member',
          'joined_at': nowIso(),
          'is_you': false,
        },
      ],
      'pending_proposals': <dynamic>[],
      'my_pending': <dynamic>[],
      'open_challenges': 0,
      'unread_notices': 0,
    };
    ArenaClient.httpClient = MockClient((req) async {
      final path = apiPath(req);
      calls.add('${req.method} $path');
      if (path == '/v1/arena/status') return ok(status());
      if (path == '/v1/arena/squads/s1' && req.method == 'GET') {
        return ok(detail);
      }
      if (path == '/v1/arena/squads/s1/challenges') {
        return ok({
          'squad_id': 's1',
          'is_owner': false,
          'open': <dynamic>[],
          'pending': <dynamic>[],
        });
      }
      if (path == '/v1/arena/squads/s1/board') {
        return ok({
          'squad_id': 's1',
          'period': 'week',
          'ranking_stats': ['correct_answers'],
          'min_answers': 10,
          'rows': <dynamic>[],
        });
      }
      if (path == '/v1/arena/squads/s1/messages' && req.method == 'GET') {
        return ok({'squad_id': 's1', 'messages': messages});
      }
      if (path == '/v1/arena/squads/s1/messages' && req.method == 'POST') {
        final body = decodeBody(req);
        messages.add({
          'id': 'm1',
          'squad_id': 's1',
          'user_id': 'admin',
          'display_name': 'App Admin',
          'is_you': true,
          'body': body['body'],
          'created_at': nowIso(),
          'can_delete': true,
        });
        return ok({'message': messages.last});
      }
      if (path == '/v1/arena/squads/s1/messages/m1' && req.method == 'DELETE') {
        messages.removeWhere((m) => m['id'] == 'm1');
        return ok({'deleted': true, 'message_id': 'm1'});
      }
      if (path == '/v1/arena/squads/s1/members/guest/remove') {
        detail = {
          ...detail,
          'members': (detail['members'] as List)
              .where((m) => (m as Map)['user_id'] != 'guest')
              .toList(),
        };
        return ok({'removed': true, 'user_id': 'guest'});
      }
      return http.Response('unexpected ${req.method} $path', 500);
    });

    await show(tester, ArenaSquadDetailScreen(squadId: 's1', initial: detail));
    expect(find.text('Members (3)'), findsOneWidget);
    expect(find.text('App admin'), findsOneWidget);

    final guestOptions = find.descendant(
      of: find.ancestor(
        of: find.text('Guest Three'),
        matching: find.byType(ListTile),
      ),
      matching: find.byType(PopupMenuButton<String>),
    );
    expect(guestOptions, findsOneWidget);
    await tester.tap(guestOptions);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove from squad'));
    await tester.pumpAndSettle();
    expect(find.text('Remove Guest Three?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await settle(tester);
    expect(calls, contains('POST /v1/arena/squads/s1/members/guest/remove'));
    expect(find.text('Guest Three'), findsNothing);
    expect(find.text('Members (2)'), findsOneWidget);
    // Clear the removal notice so it does not cover the chat composer.
    ScaffoldMessenger.of(tester.element(find.byType(ArenaSquadDetailScreen)))
        .hideCurrentSnackBar();
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);

    await tester.tap(find.text('Chat'));
    await tester.pumpAndSettle();
    expect(find.text('No messages yet'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'hello squad');
    await tester.pump();
    await tester.tap(find.byTooltip('Send message'));
    await settle(tester);
    expect(calls, contains('POST /v1/arena/squads/s1/messages'));
    expect(find.text('hello squad'), findsOneWidget);

    await tester.tap(find.byTooltip('Message options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await settle(tester);
    expect(calls, contains('DELETE /v1/arena/squads/s1/messages/m1'));
    expect(find.text('hello squad'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('Reports Arena history lists games and opens reviews', (
    tester,
  ) async {
    ArenaClient.httpClient = MockClient((req) async {
      final path = apiPath(req);
      if (path == '/v1/arena/history') {
        return ok({
          'rooms': [
            {
              'kind': 'room',
              'id': 'a1',
              'room_id': 'r1',
              'attempt_id': 'a1',
              'attempt': 1,
              'code': 'ACDF34',
              'name': 'Physiology finals',
              'host_name': 'Host One',
              'status': 'finished',
              'your_score': 900,
              'your_correct': 1,
              'your_answered': 2,
              'can_review': true,
              'finished_at': DateTime.now()
                  .toUtc()
                  .subtract(const Duration(minutes: 5))
                  .toIso8601String(),
            },
            {
              'kind': 'room',
              'id': 'r1',
              'room_id': 'r1',
              'attempt_id': null,
              'attempt': 2,
              'code': 'ACDF34',
              'name': 'Physiology finals',
              'host_name': 'Host One',
              'status': 'finished',
              'your_score': 1417,
              'your_correct': 1,
              'your_answered': 2,
              'can_review': true,
              'finished_at': nowIso(),
            },
          ],
          'challenges': [
            {
              'challenge_id': 'c1',
              'squad_id': 's1',
              'squad_name': 'Study crew',
              'question_count': 2,
              'score': 1000,
              'correct_count': 1,
              'answered_count': 2,
              'status': 'finished',
              'challenge_status': 'open',
              'can_review': true,
              'finished_at': nowIso(),
            },
          ],
        });
      }
      if (path == '/v1/arena/rooms/r1/review') {
        final attempt = req.url.queryParameters['attempt'];
        final archived = attempt == 'a1';
        return ok({
          'room': {
            'name': 'Physiology finals',
            'code': 'ACDF34',
            'question_count': 2,
            'host_name': 'Host One',
            'attempt': archived ? 1 : 2,
          },
          'questions': [
            {
              'position': 1,
              'type': 'saq',
              'text': archived
                  ? 'Old archived question'
                  : 'Room review question',
              'options': <String>[],
              'image_path': '',
              'your_answer': {
                'answer': 'A',
                'correct': true,
                'points': 100,
                'elapsed_ms': 1000,
              },
              'correct_answer': 'A',
              'explanation': '',
            },
          ],
        });
      }
      if (path == '/v1/arena/challenges/c1/review') {
        return ok({
          'challenge': {
            'id': 'c1',
            'question_count': 2,
            'topics': [
              {'id': 't1', 'name': 'Cardiology'},
            ],
          },
          'play': {'score': 1000, 'correct_count': 1},
          'questions': [
            {
              'position': 1,
              'type': 'saq',
              'text': 'Challenge review question',
              'options': <String>[],
              'image_path': '',
              'your_answer': {
                'answer': 'B',
                'correct': false,
                'points': 0,
                'elapsed_ms': 1500,
              },
              'correct_answer': 'C',
              'explanation': 'Because.',
            },
          ],
        });
      }
      return http.Response('unexpected ${req.method} $path', 500);
    });

    await tester.runAsync(QuestionRepository.ensureReady);
    await show(tester, const HistoryScreen());
    expect(find.text('Physiology finals'), findsNWidgets(2));
    expect(find.text('Study crew'), findsOneWidget);
    expect(find.textContaining('Attempt 1'), findsOneWidget);
    expect(find.textContaining('Attempt 2'), findsOneWidget);
    expect(find.textContaining('1/2 correct · 1417 pts'), findsOneWidget);
    expect(find.textContaining('1/2 correct · 900 pts'), findsOneWidget);

    await tester.tap(find.textContaining('Attempt 1'));
    await settle(tester);
    expect(find.text('Old archived question'), findsOneWidget);
    expect(find.textContaining('Attempt 1 · 2 questions'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.textContaining('Attempt 2'));
    await settle(tester);
    expect(find.text('Room review question'), findsOneWidget);
    expect(find.text('Correct answer'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Study crew'));
    await settle(tester);
    expect(find.text('Challenge review question'), findsOneWidget);
    expect(find.text('Because.'), findsOneWidget);
  });

  testWidgets('topic picker opens with previously chosen topics selected', (
    tester,
  ) async {
    await tester.runAsync(QuestionRepository.ensureReady);
    ArenaTopicChoice? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: FilledButton(
                onPressed: () async {
                  result = await showArenaTopicPicker(
                    context,
                    initial: const ['t1'],
                  );
                },
                child: const Text('Pick topics'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Pick topics'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('1 topic selected'), findsOneWidget);
    expect(find.text('Use selection'), findsOneWidget);

    await tester.tap(find.text('Use selection'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(result, isNotNull);
    expect(result!.topics, ['t1']);
  });

  testWidgets('existing accounts choose a username on first Arena entry', (
    tester,
  ) async {
    final bodies = <Map<String, dynamic>>[];
    ArenaClient.httpClient = MockClient((req) async {
      final path = apiPath(req);
      if (path == '/v1/arena/status') return ok(status(username: null));
      if (path == '/v1/arena/rooms') return ok({'rooms': <dynamic>[]});
      if (path == '/v1/arena/squads') return ok({'squads': <dynamic>[]});
      if (path == '/v1/arena/notices') {
        return ok({'unread': 0, 'notices': <dynamic>[]});
      }
      if (path == '/v1/arena/username' && req.method == 'POST') {
        bodies.add(decodeBody(req));
        return ok(status(username: 'new_user'));
      }
      return http.Response('unexpected ${req.method} $path', 500);
    });

    await show(tester, const ArenaTab());
    expect(find.text('Choose your Arena username'), findsOneWidget);
    final field = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(field, 'new_user');
    await tester.tap(find.text('Save username'));
    await settle(tester);
    expect(bodies, [
      {'username': 'new_user'},
    ]);
    expect(find.text('Choose your Arena username'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 16));
  });
}

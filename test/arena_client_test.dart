// The Arena HTTP client: endpoints, payloads, errors, and the promise
// that Arena questions never enter the local question bank.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quiz_alarm/data/app_database.dart';
import 'package:quiz_alarm/data/question_repository.dart';
import 'package:quiz_alarm/services/account.dart';
import 'package:quiz_alarm/services/arena_client.dart';
import 'package:quiz_alarm/services/arena_realtime.dart';

import 'helpers.dart';

void main() {
  setUp(() async {
    await resetApp(signedIn: true);
  });

  test('every Arena call hits the right method, path and body', () async {
    final requests = <http.Request>[];
    ArenaClient.httpClient = MockClient((request) async {
      requests.add(request);
      return ok({'path': request.url.path, 'method': request.method});
    });

    await ArenaClient.status();
    await ArenaClient.setUsername(' Ada_1 ');
    await ArenaClient.history();
    await ArenaClient.rooms();
    await ArenaClient.createRoom(
      name: ' Physiology finals ',
      topics: ['t1'],
      units: ['u1'],
      questionCount: 4,
      secondsPerQuestion: 30,
      revealMode: 'end',
    );
    await ArenaClient.joinRoom(' ab12cd ');
    await ArenaClient.room('r1');
    await ArenaClient.roomQuestion('r1');
    await ArenaClient.startRoom('r1');
    await ArenaClient.updateRoom(
      'r1',
      name: ' Updated ',
      topics: ['t2'],
      questionCount: 2,
      secondsPerQuestion: 25,
      revealMode: 'end',
    );
    await ArenaClient.updateRoom(
      'r1',
      topics: ['t1'],
      units: ['u1'],
      questionCount: 1,
      secondsPerQuestion: 10,
    );
    await ArenaClient.answerRoom(
      'r1',
      questionId: 'q1',
      answer: 'Adrenaline',
      clientAnswerId: 'ans-1',
    );
    await ArenaClient.rematchRoom(
      'r1',
      topics: ['t2'],
      questionCount: 3,
      secondsPerQuestion: 20,
    );
    await ArenaClient.roomReview('r1');
    await ArenaClient.roomReview('r1', attempt: 'a0000000-0000-0000-0000-0000000000a1');
    await ArenaClient.leaveRoom('r1');
    await ArenaClient.squads();
    await ArenaClient.createSquad(
      name: 'Study crew',
      rankingStats: ['correct_answers', 'accuracy'],
    );
    await ArenaClient.joinSquad(' INV123 ');
    await ArenaClient.squad('s1');
    await ArenaClient.updateSquad('s1', name: 'Renamed');
    await ArenaClient.leaveSquad('s1');
    await ArenaClient.removeSquadMember('s1', 'u2');
    await ArenaClient.squadMessages('s1');
    await ArenaClient.sendSquadMessage('s1', '  hello squad  ');
    await ArenaClient.sendSquadMessage('s1', ' reply here ', replyTo: 'm1');
    await ArenaClient.editSquadMessage('s1', 'm1', ' fixed ');
    await ArenaClient.deleteSquadMessage('s1', 'm1');
    await ArenaClient.squadBoard('s1', period: 'month');
    await ArenaClient.squadChallenges('s1');
    await ArenaClient.proposeChallenge(
      's1',
      topics: ['t1', 't2'],
      questionCount: 5,
      deadline: DateTime.utc(2027, 1, 2, 15, 30),
    );
    await ArenaClient.decideChallenge('c1', approve: true);
    await ArenaClient.challenge('c1');
    await ArenaClient.startChallenge('c1');
    await ArenaClient.challengeQuestion('c1');
    await ArenaClient.answerChallenge(
      'c1',
      questionId: 'q2',
      answer: '42',
      clientAnswerId: 'ans-2',
    );
    await ArenaClient.challengeReview('c1');
    await ArenaClient.notices();
    await ArenaClient.readNotices();
    await ArenaClient.readNotices(ids: ['n1']);
    await ArenaClient.blocks();
    await ArenaClient.blockUser('u9');
    await ArenaClient.unblockUser('u9');
    await ArenaClient.reportUser(
      source: 'room',
      sourceId: 'r1',
      userId: 'u9',
      reason: 'cheating',
      note: 'looked away',
    );

    final calls = [
      for (final r in requests)
        '${r.method} ${r.url.path.replaceFirst('/brainwake', '')}'
            '${r.url.hasQuery ? '?${r.url.query}' : ''} ${r.body}',
    ];
    expect(calls, [
      'GET /v1/arena/status ',
      'POST /v1/arena/username {"username":"Ada_1"}',
      'GET /v1/arena/history ',
      'GET /v1/arena/rooms ',
      'POST /v1/arena/rooms '
          '{"name":"Physiology finals","topics":["t1"],"units":["u1"],'
          '"question_count":4,"seconds_per_question":30,"reveal_mode":"end"}',
      'POST /v1/arena/rooms/join {"code":"AB12CD"}',
      'GET /v1/arena/rooms/r1 ',
      'GET /v1/arena/rooms/r1/question ',
      'POST /v1/arena/rooms/r1/start {}',
      'POST /v1/arena/rooms/r1/update '
          '{"name":"Updated","topics":["t2"],"units":[],'
          '"question_count":2,"seconds_per_question":25,"reveal_mode":"end"}',
      'POST /v1/arena/rooms/r1/update '
          '{"topics":["t1"],"units":["u1"],"question_count":1,'
          '"seconds_per_question":10,"reveal_mode":"each"}',
      'POST /v1/arena/rooms/r1/answer '
          '{"question_id":"q1","answer":"Adrenaline",'
          '"client_answer_id":"ans-1"}',
      'POST /v1/arena/rooms/r1/rematch '
          '{"topics":["t2"],"units":[],"question_count":3,'
          '"seconds_per_question":20,"reveal_mode":"each"}',
      'GET /v1/arena/rooms/r1/review ',
      'GET /v1/arena/rooms/r1/review?attempt=a0000000-0000-0000-0000-0000000000a1 ',
      'POST /v1/arena/rooms/r1/leave {}',
      'GET /v1/arena/squads ',
      'POST /v1/arena/squads '
          '{"name":"Study crew","ranking_stats":["correct_answers","accuracy"]}',
      'POST /v1/arena/squads/join {"code":"INV123"}',
      'GET /v1/arena/squads/s1 ',
      'POST /v1/arena/squads/s1/update {"name":"Renamed"}',
      'POST /v1/arena/squads/s1/leave {}',
      'POST /v1/arena/squads/s1/members/u2/remove {}',
      'GET /v1/arena/squads/s1/messages?limit=50 ',
      'POST /v1/arena/squads/s1/messages {"body":"hello squad"}',
      'POST /v1/arena/squads/s1/messages '
          '{"body":"reply here","reply_to":"m1"}',
      'PATCH /v1/arena/squads/s1/messages/m1 {"body":"fixed"}',
      'DELETE /v1/arena/squads/s1/messages/m1 ',
      'GET /v1/arena/squads/s1/board?period=month ',
      'GET /v1/arena/squads/s1/challenges ',
      'POST /v1/arena/squads/s1/challenges '
          '{"topics":["t1","t2"],"question_count":5,'
          '"deadline":"2027-01-02T15:30:00.000Z"}',
      'POST /v1/arena/challenges/c1/decide {"approve":true}',
      'GET /v1/arena/challenges/c1 ',
      'POST /v1/arena/challenges/c1/start {}',
      'GET /v1/arena/challenges/c1/question ',
      'POST /v1/arena/challenges/c1/answer '
          '{"question_id":"q2","answer":"42","client_answer_id":"ans-2"}',
      'GET /v1/arena/challenges/c1/review ',
      'GET /v1/arena/notices ',
      'POST /v1/arena/notices/read {}',
      'POST /v1/arena/notices/read {"ids":["n1"]}',
      'GET /v1/arena/blocks ',
      'POST /v1/arena/blocks {"user_id":"u9"}',
      'POST /v1/arena/blocks/remove {"user_id":"u9"}',
      'POST /v1/arena/reports '
          '{"source":"room","source_id":"r1","user_id":"u9",'
          '"reason":"cheating","note":"looked away"}',
    ]);
    for (final r in requests) {
      expect(r.headers['Authorization'], 'Bearer test-token');
      expect(r.headers['Content-Type'], 'application/json');
    }
  });

  test(
    'server detail becomes the exception message; fallbacks are clear',
    () async {
      ArenaClient.httpClient = MockClient((request) async {
        if (request.url.path.endsWith('/status')) {
          return http.Response(
            jsonEncode({'detail': 'Live rooms need a paid plan.'}),
            403,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path.endsWith('/rooms')) {
          return http.Response('not json', 502);
        }
        return ok([1, 2, 3]);
      });
      await expectLater(
        ArenaClient.status(),
        throwsA(
          isA<ArenaException>().having(
            (e) => e.message,
            'message',
            'Live rooms need a paid plan.',
          ),
        ),
      );
      await expectLater(
        ArenaClient.rooms(),
        throwsA(
          isA<ArenaException>().having(
            (e) => e.message,
            'message',
            'The server answered 502. Try again later.',
          ),
        ),
      );
      await expectLater(
        ArenaClient.squads(),
        throwsA(
          isA<ArenaException>().having(
            (e) => e.message,
            'message',
            'The server sent an unreadable reply.',
          ),
        ),
      );
    },
  );

  test('signed out asks for sign-in without calling the server', () async {
    await resetApp();
    var called = false;
    ArenaClient.httpClient = MockClient((_) async {
      called = true;
      return ok({});
    });
    await expectLater(
      ArenaClient.status(),
      throwsA(
        isA<ArenaException>().having(
          (e) => e.message,
          'message',
          ArenaClient.signInHint,
        ),
      ),
    );
    expect(called, isFalse);
    expect(Account.instance.isSignedIn, isFalse);
  });

  test('Arena questions never touch the local question bank', () async {
    await QuestionRepository.ensureReady();
    final db = await AppDatabase.instance;
    final before = await db.query('questions');
    ArenaClient.httpClient = MockClient((request) async {
      if (request.url.path.endsWith('/answer')) {
        return ok({
          'reveal_mode': 'each',
          'room_status': 'playing',
          'finished': false,
          'answer': {
            'position': 1,
            'question_id': 'arena-q1',
            'submitted': true,
            'correct': true,
            'points': 1400,
          },
        });
      }
      return ok({
        'room': {'id': 'r1', 'code': 'ACDF34', 'status': 'playing'},
        'question': {
          'position': 1,
          'id': 'arena-q1',
          'type': 'saq',
          'text': 'Arena-only secret question?',
          'options': [],
        },
      });
    });

    final state = await ArenaClient.room('r1');
    expect((state['question'] as Map)['text'], 'Arena-only secret question?');
    await ArenaClient.answerRoom(
      'r1',
      questionId: 'arena-q1',
      answer: 'Adrenaline',
      clientAnswerId: newArenaId(),
    );

    final after = await db.query('questions');
    expect(after.length, before.length);
    expect(
      after.any(
        (r) =>
            (r['text'] as String?)?.contains('Arena-only') == true ||
            r['id'] == 'arena-q1',
      ),
      isFalse,
    );
    // The client never writes to any table either.
    final attempts = await db.query('attempts');
    expect(attempts, isEmpty);
  });

  test('answer ids are fresh v4 UUIDs and channel names are stable', () {
    final a = newArenaId();
    final b = newArenaId();
    expect(
      RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      ).hasMatch(a),
      isTrue,
    );
    expect(a, isNot(b));
    expect(ArenaRealtime.roomChannel('r1'), 'arena:room:r1');
    expect(ArenaRealtime.squadChannel('s1'), 'arena:squad:s1');
    expect(ArenaRealtime.userChannel('u1'), 'arena:user:u1');
  });
}

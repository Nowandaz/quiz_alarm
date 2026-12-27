/// Talks to the app's Arena server: live rooms (Challenge), squads and
/// their async challenges, notices, blocks and reports.
///
/// Arena questions are delivered by the server one at a time and are only
/// ever kept in memory for the screen showing them. This client never
/// saves them to the local question bank, SQLite or any offline store.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'account.dart';
import 'server_config.dart';

class ArenaException implements Exception {
  final String message;
  const ArenaException(this.message);
  @override
  String toString() => message;
}

/// A fresh id for idempotent answer retries.
String newArenaId() {
  final rnd = Random.secure();
  final bytes = List<int>.generate(16, (_) => rnd.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

class ArenaClient {
  /// Tests replace this with a fake.
  @visibleForTesting
  static http.Client httpClient = http.Client();

  static const String signInHint = 'Sign in (Settings) to use Arena.';

  static Future<Map<String, dynamic>> _call(
    String method,
    String path, {
    Map<String, dynamic>? body,
  }) async {
    final token = await Account.instance.accessToken();
    if (token == null) {
      throw ArenaException(
        Account.instance.isSignedIn
            ? 'Could not reach the server. Check your connection.'
            : signInHint,
      );
    }
    final uri = Uri.parse('${ServerConfig.apiUrl}$path');
    final headers = {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $token',
    };
    final http.Response res;
    try {
      final request = switch (method) {
        'GET' => httpClient.get(uri, headers: headers),
        'DELETE' => httpClient.delete(uri, headers: headers),
        'PATCH' => httpClient.patch(
          uri,
          headers: headers,
          body: jsonEncode(body ?? const <String, dynamic>{}),
        ),
        _ => httpClient.post(
          uri,
          headers: headers,
          body: jsonEncode(body ?? const <String, dynamic>{}),
        ),
      };
      res = await request.timeout(const Duration(seconds: 20));
    } on TimeoutException {
      throw const ArenaException(
        'The server took too long to answer. Try again.',
      );
    } catch (_) {
      throw const ArenaException(
        'Could not reach the server. Check your connection.',
      );
    }
    dynamic data;
    try {
      data = jsonDecode(utf8.decode(res.bodyBytes));
    } catch (_) {}
    if (res.statusCode != 200) {
      final detail = data is Map ? data['detail'] : null;
      throw ArenaException(
        detail is String && detail.isNotEmpty
            ? detail
            : 'The server answered ${res.statusCode}. Try again later.',
      );
    }
    if (data is! Map<String, dynamic>) {
      throw const ArenaException('The server sent an unreadable reply.');
    }
    return data;
  }

  static Future<Map<String, dynamic>> _get(String path) => _call('GET', path);

  static Future<Map<String, dynamic>> _post(
    String path, [
    Map<String, dynamic>? body,
  ]) => _call('POST', path, body: body);

  static Future<Map<String, dynamic>> _patch(
    String path,
    Map<String, dynamic> body,
  ) => _call('PATCH', path, body: body);

  static Future<Map<String, dynamic>> _delete(String path) =>
      _call('DELETE', path);

  // ------------------------------------------------------------------ status

  static Future<Map<String, dynamic>> status() => _get('/v1/arena/status');

  static Future<Map<String, dynamic>> setUsername(String username) =>
      _post('/v1/arena/username', {'username': username.trim()});

  /// Finished rooms and played squad challenges for the Reports > History screen.
  static Future<Map<String, dynamic>> history() => _get('/v1/arena/history');

  // ------------------------------------------------------------- live rooms

  static Future<Map<String, dynamic>> rooms() => _get('/v1/arena/rooms');

  static Future<Map<String, dynamic>> createRoom({
    required String name,
    List<String> topics = const [],
    List<String> units = const [],
    required int questionCount,
    required int secondsPerQuestion,
    String revealMode = 'each',
  }) => _post('/v1/arena/rooms', {
    'name': name.trim(),
    'topics': topics,
    'units': units,
    'question_count': questionCount,
    'seconds_per_question': secondsPerQuestion,
    'reveal_mode': revealMode,
  });

  static Future<Map<String, dynamic>> joinRoom(String code) =>
      _post('/v1/arena/rooms/join', {'code': code.trim().toUpperCase()});

  static Future<Map<String, dynamic>> room(String id) =>
      _get('/v1/arena/rooms/$id');

  static Future<Map<String, dynamic>> roomQuestion(String id) =>
      _get('/v1/arena/rooms/$id/question');

  static Future<Map<String, dynamic>> startRoom(String id) =>
      _post('/v1/arena/rooms/$id/start');

  /// Host edits the room's setup while it is still in the lobby. The room
  /// id, code, link and players stay the same.
  static Future<Map<String, dynamic>> updateRoom(
    String id, {
    String? name,
    List<String> topics = const [],
    List<String> units = const [],
    required int questionCount,
    required int secondsPerQuestion,
    String revealMode = 'each',
  }) {
    final cleanName = name?.trim();
    return _post('/v1/arena/rooms/$id/update', {
      'name': ?cleanName,
      'topics': topics,
      'units': units,
      'question_count': questionCount,
      'seconds_per_question': secondsPerQuestion,
      'reveal_mode': revealMode,
    });
  }

  static Future<Map<String, dynamic>> answerRoom(
    String roomId, {
    required String questionId,
    required String answer,
    required String clientAnswerId,
  }) => _post('/v1/arena/rooms/$roomId/answer', {
    'question_id': questionId,
    'answer': answer,
    'client_answer_id': clientAnswerId,
  });

  static Future<Map<String, dynamic>> leaveRoom(String id) =>
      _post('/v1/arena/rooms/$id/leave');

  /// Fresh questions and setup in the same finished room and code; players
  /// stay in it and scores reset.
  static Future<Map<String, dynamic>> rematchRoom(
    String id, {
    List<String> topics = const [],
    List<String> units = const [],
    required int questionCount,
    required int secondsPerQuestion,
    String revealMode = 'each',
  }) => _post('/v1/arena/rooms/$id/rematch', {
    'topics': topics,
    'units': units,
    'question_count': questionCount,
    'seconds_per_question': secondsPerQuestion,
    'reveal_mode': revealMode,
  });

  /// Every question from a finished room with the caller's answer and the
  /// correct answer. Pass [attempt] (an archived attempt id) to review an
  /// earlier rematch attempt of the same room.
  static Future<Map<String, dynamic>> roomReview(String id, {String? attempt}) {
    final archive = attempt == null || attempt.isEmpty ? null : attempt;
    final query = Uri(queryParameters: {'attempt': ?archive}).query;
    return _get('/v1/arena/rooms/$id/review${query.isEmpty ? '' : '?$query'}');
  }

  // ------------------------------------------------------------------ squads

  static Future<Map<String, dynamic>> squads() => _get('/v1/arena/squads');

  static Future<Map<String, dynamic>> createSquad({
    required String name,
    List<String> rankingStats = const ['correct_answers'],
  }) =>
      _post('/v1/arena/squads', {'name': name, 'ranking_stats': rankingStats});

  static Future<Map<String, dynamic>> joinSquad(String code) =>
      _post('/v1/arena/squads/join', {'code': code.trim().toUpperCase()});

  static Future<Map<String, dynamic>> squad(String id) =>
      _get('/v1/arena/squads/$id');

  static Future<Map<String, dynamic>> updateSquad(
    String id, {
    String? name,
    List<String>? rankingStats,
  }) => _post('/v1/arena/squads/$id/update', {
    'name': ?name,
    'ranking_stats': ?rankingStats,
  });

  static Future<Map<String, dynamic>> leaveSquad(String id) =>
      _post('/v1/arena/squads/$id/leave');

  /// Owner or app admin removes a member (the owner cannot be removed).
  static Future<Map<String, dynamic>> removeSquadMember(
    String squadId,
    String userId,
  ) => _post('/v1/arena/squads/$squadId/members/$userId/remove');

  /// Squad chat, oldest to newest. Members only; [before] pages backwards.
  static Future<Map<String, dynamic>> squadMessages(
    String id, {
    String? before,
    int limit = 50,
  }) {
    final query = Uri(queryParameters: {'limit': '$limit', 'before': ?before})
        .query;
    return _get('/v1/arena/squads/$id/messages?$query');
  }

  static Future<Map<String, dynamic>> sendSquadMessage(
    String id,
    String body, {
    String? replyTo,
  }) => _post('/v1/arena/squads/$id/messages', {
    'body': body.trim(),
    if (replyTo != null && replyTo.isNotEmpty) 'reply_to': replyTo,
  });

  /// Only the author can edit their own message.
  static Future<Map<String, dynamic>> editSquadMessage(
    String squadId,
    String messageId,
    String body,
  ) => _patch('/v1/arena/squads/$squadId/messages/$messageId', {
    'body': body.trim(),
  });

  /// The author, squad owner or an app admin can delete a message.
  static Future<Map<String, dynamic>> deleteSquadMessage(
    String squadId,
    String messageId,
  ) => _delete('/v1/arena/squads/$squadId/messages/$messageId');

  static Future<Map<String, dynamic>> squadBoard(
    String id, {
    String period = 'week',
  }) => _get('/v1/arena/squads/$id/board?period=$period');

  static Future<Map<String, dynamic>> squadChallenges(String id) =>
      _get('/v1/arena/squads/$id/challenges');

  static Future<Map<String, dynamic>> proposeChallenge(
    String squadId, {
    required List<String> topics,
    required int questionCount,
    required DateTime deadline,
  }) => _post('/v1/arena/squads/$squadId/challenges', {
    'topics': topics,
    'question_count': questionCount,
    'deadline': deadline.toUtc().toIso8601String(),
  });

  // -------------------------------------------------------------- challenges

  static Future<Map<String, dynamic>> decideChallenge(
    String challengeId, {
    required bool approve,
  }) => _post('/v1/arena/challenges/$challengeId/decide', {'approve': approve});

  static Future<Map<String, dynamic>> challenge(String id) =>
      _get('/v1/arena/challenges/$id');

  /// Every question from a finished challenge with the caller's answer and
  /// the correct answer.
  static Future<Map<String, dynamic>> challengeReview(String id) =>
      _get('/v1/arena/challenges/$id/review');

  static Future<Map<String, dynamic>> startChallenge(String id) =>
      _post('/v1/arena/challenges/$id/start');

  static Future<Map<String, dynamic>> challengeQuestion(String id) =>
      _get('/v1/arena/challenges/$id/question');

  static Future<Map<String, dynamic>> answerChallenge(
    String id, {
    required String questionId,
    required String answer,
    required String clientAnswerId,
  }) => _post('/v1/arena/challenges/$id/answer', {
    'question_id': questionId,
    'answer': answer,
    'client_answer_id': clientAnswerId,
  });

  // ---------------------------------------------------- notices and safety

  static Future<Map<String, dynamic>> notices() => _get('/v1/arena/notices');

  static Future<Map<String, dynamic>> readNotices({List<String>? ids}) =>
      _post('/v1/arena/notices/read', {'ids': ?ids});

  static Future<Map<String, dynamic>> blocks() => _get('/v1/arena/blocks');

  static Future<Map<String, dynamic>> blockUser(String userId) =>
      _post('/v1/arena/blocks', {'user_id': userId});

  static Future<Map<String, dynamic>> unblockUser(String userId) =>
      _post('/v1/arena/blocks/remove', {'user_id': userId});

  static Future<Map<String, dynamic>> reportUser({
    required String source,
    required String sourceId,
    required String userId,
    required String reason,
    String note = '',
  }) => _post('/v1/arena/reports', {
    'source': source,
    'source_id': sourceId,
    'user_id': userId,
    'reason': reason,
    'note': note,
  });
}

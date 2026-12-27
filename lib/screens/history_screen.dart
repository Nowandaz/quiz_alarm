/// History: every alarm and practice session plus finished Arena live rooms
/// and played squad challenges, newest first. The All chip shows everything;
/// the filter button next to it narrows the list. Tap a session to see its
/// questions, or an Arena game to review its answers. Opened from Reports.
library;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../data/app_database.dart';
import '../data/question_repository.dart';
import '../models/models.dart';
import '../services/account.dart';
import '../services/arena_client.dart';
import '../services/question_service.dart';
import '../services/theme_provider.dart';
import '../widgets/app_widgets.dart';
import 'alarm_feedback.dart';
import 'arena/arena_review_screen.dart';
import 'arena/arena_widgets.dart';
import 'session_screen.dart';
import 'tabs/reports_tab.dart' show formatDuration;

enum _HistoryFilter { all, alarms, practice, rooms, challenges }

extension on _HistoryFilter {
  String get label => switch (this) {
    _HistoryFilter.all => 'All',
    _HistoryFilter.alarms => 'Alarms',
    _HistoryFilter.practice => 'Practice',
    _HistoryFilter.rooms => 'Live rooms',
    _HistoryFilter.challenges => 'Squad challenges',
  };

  bool get needsLocal =>
      this == _HistoryFilter.all ||
      this == _HistoryFilter.alarms ||
      this == _HistoryFilter.practice;

  bool get needsArena =>
      this == _HistoryFilter.all ||
      this == _HistoryFilter.rooms ||
      this == _HistoryFilter.challenges;
}

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});

  /// How many sessions are saved, for the "History" row on Reports.
  static Future<int> countSessions() async {
    await QuestionRepository.ensureReady();
    final rows = await (await AppDatabase.instance).rawQuery(
      'SELECT COUNT(*) AS n FROM sessions',
    );
    return (rows.first['n'] as int?) ?? 0;
  }

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  List<StudySession>? _sessions;
  List<Map<String, dynamic>> _rooms = const [];
  List<Map<String, dynamic>> _challenges = const [];
  _HistoryFilter _filter = _HistoryFilter.all;
  bool _arenaLoading = false;
  bool _arenaLoaded = false;
  String? _arenaError;
  int _arenaGeneration = 0;
  Account? _account;

  @override
  void initState() {
    super.initState();
    _account = Account.instance..addListener(_onAccount);
    QuestionService.changes.addListener(_loadSessions);
    _loadSessions();
    _loadArena();
  }

  @override
  void dispose() {
    _account?.removeListener(_onAccount);
    QuestionService.changes.removeListener(_loadSessions);
    super.dispose();
  }

  void _onAccount() {
    _loadArena();
  }

  Future<void> _loadSessions() async {
    try {
      final sessions = await QuestionRepository.getSessions(limit: 300);
      if (mounted) setState(() => _sessions = sessions);
    } catch (e) {
      debugPrint('History could not be loaded: $e');
      if (mounted) setState(() => _sessions = const []);
    }
  }

  Future<void> _loadArena() async {
    final generation = ++_arenaGeneration;
    if (!Account.instance.isSignedIn) {
      if (mounted) {
        setState(() {
          _rooms = const [];
          _challenges = const [];
          _arenaError = null;
          _arenaLoading = false;
          _arenaLoaded = false;
        });
      }
      return;
    }
    _arenaLoading = true;
    try {
      final raw = await ArenaClient.history();
      if (!mounted || generation != _arenaGeneration) return;
      setState(() {
        _rooms = ((raw['rooms'] as List?) ?? const [])
            .whereType<Map>()
            .map(Map<String, dynamic>.from)
            .toList();
        _challenges = ((raw['challenges'] as List?) ?? const [])
            .whereType<Map>()
            .map(Map<String, dynamic>.from)
            .toList();
        _arenaError = null;
        _arenaLoaded = true;
        _arenaLoading = false;
      });
    } catch (e) {
      if (!mounted || generation != _arenaGeneration) return;
      setState(() {
        _rooms = const [];
        _challenges = const [];
        _arenaError = arenaError(e);
        _arenaLoaded = true;
        _arenaLoading = false;
      });
    }
  }

  Future<void> _refresh() async {
    await Future.wait([_loadSessions(), _loadArena()]);
  }

  Future<void> _openArena(
    String kind,
    String id,
    Object? canReview, {
    String? attempt,
  }) async {
    if (canReview == false) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Finish this game to review its questions.'),
        ),
      );
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) =>
            ArenaReviewScreen(kind: kind, id: id, attempt: attempt),
      ),
    );
  }

  static String _roomStatus(Object? status) => switch (status) {
    'lobby' => 'In lobby',
    'playing' => 'Live now',
    'finished' => 'Finished',
    'cancelled' => 'Cancelled',
    'expired' => 'Expired',
    _ => '${status ?? ''}',
  };

  static String _challengeStatus(Object? status, Object? challengeStatus) =>
      switch (status) {
        'finished' => 'Finished',
        'expired' => 'Expired',
        'playing' => 'In progress',
        _ => challengeStatus == 'expired' ? 'Expired' : 'Not played',
      };

  List<StudySession> _visibleSessions() {
    final all = _sessions ?? const <StudySession>[];
    return switch (_filter) {
      _HistoryFilter.alarms =>
        all.where((s) => s.kind == 'alarm').toList(),
      _HistoryFilter.practice =>
        all.where((s) => s.kind == 'bank' || s.kind == 'revision').toList(),
      _ => all,
    };
  }

  DateTime _timeOrEpoch(dynamic raw) {
    final parsed = parseArenaTime(raw);
    return parsed ?? DateTime.fromMillisecondsSinceEpoch(0);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sessions = _sessions;
    final signedIn = Account.instance.isSignedIn;
    final showsLocal = _filter.needsLocal;
    final showsArena = _filter.needsArena;
    final arenaOnly = _filter == _HistoryFilter.rooms ||
        _filter == _HistoryFilter.challenges;
    final localLoading = showsLocal && sessions == null;
    final arenaLoading =
        showsArena && signedIn && _arenaLoading && !_arenaLoaded;
    final loading = localLoading || arenaLoading;

    final items = <({DateTime when, Widget child})>[];
    if (showsLocal && sessions != null) {
      for (final session in _visibleSessions()) {
        items.add((
          when: session.startedAt,
          child: SessionCard(session: session),
        ));
      }
    }
    if (showsArena && signedIn) {
      final showRooms =
          _filter == _HistoryFilter.all || _filter == _HistoryFilter.rooms;
      final showChallenges =
          _filter == _HistoryFilter.all ||
          _filter == _HistoryFilter.challenges;
      if (showRooms) {
        for (final room in _rooms) {
          final when = _timeOrEpoch(
            room['finished_at'] ??
                room['started_at'] ??
                room['created_at'],
          );
          items.add((
            when: when,
            child: _arenaRoomCard(room),
          ));
        }
      }
      if (showChallenges) {
        for (final challenge in _challenges) {
          final when = _timeOrEpoch(
            challenge['finished_at'] ??
                challenge['started_at'] ??
                challenge['deadline'],
          );
          items.add((
            when: when,
            child: _arenaChallengeCard(challenge),
          ));
        }
      }
    }
    items.sort((a, b) => b.when.compareTo(a.when));

    final showSignIn = arenaOnly && !signedIn;
    final showArenaError =
        showsArena && signedIn && _arenaError != null && !arenaOnly
            ? _arenaError
            : (showsArena && signedIn && _arenaError != null && items.isEmpty)
            ? _arenaError
            : null;

    return Scaffold(
      appBar: AppBar(title: const Text('History')),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
            16,
            8,
            16,
            24 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            Row(
              children: [
                ChoiceChip(
                  label: const Text('All'),
                  selected: _filter == _HistoryFilter.all,
                  showCheckmark: false,
                  onSelected: (_) =>
                      setState(() => _filter = _HistoryFilter.all),
                ),
                const SizedBox(width: 8),
                PopupMenuButton<_HistoryFilter>(
                  tooltip: 'Filter history',
                  onSelected: (value) => setState(() => _filter = value),
                  itemBuilder: (_) => [
                    for (final filter in const [
                      _HistoryFilter.alarms,
                      _HistoryFilter.practice,
                      _HistoryFilter.rooms,
                      _HistoryFilter.challenges,
                    ])
                      PopupMenuItem(
                        value: filter,
                        child: Row(
                          children: [
                            SizedBox(
                              width: 22,
                              child: _filter == filter
                                  ? const Icon(Icons.check_rounded, size: 18)
                                  : null,
                            ),
                            Text(filter.label),
                          ],
                        ),
                      ),
                  ],
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: _filter == _HistoryFilter.all
                            ? theme.colorScheme.outlineVariant
                            : theme.colorScheme.primary,
                      ),
                      color: _filter == _HistoryFilter.all
                          ? null
                          : theme.colorScheme.primaryContainer.withValues(
                              alpha: 0.45,
                            ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.filter_list_rounded, size: 18),
                        const SizedBox(width: 6),
                        Text(
                          _filter == _HistoryFilter.all
                              ? 'Filter'
                              : 'Filter: ${_filter.label}',
                          style: theme.textTheme.labelLarge,
                        ),
                        const Icon(Icons.arrow_drop_down_rounded, size: 20),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 36),
                child: Center(child: CircularProgressIndicator()),
              )
            else ...[
              if (showSignIn)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Text(
                    ArenaClient.signInHint,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium,
                  ),
                )
              else ...[
                if (showArenaError != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            showArenaError,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.error,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: _loadArena,
                          child: const Text('Try again'),
                        ),
                      ],
                    ),
                  ),
                if (items.isEmpty && !(showsArena && signedIn && _arenaError != null))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 28),
                    child: Text(
                      switch (_filter) {
                        _HistoryFilter.all =>
                          'No history yet. Alarm sessions, practice and '
                              'Arena games will appear here.',
                        _HistoryFilter.alarms => 'No alarm sessions yet.',
                        _HistoryFilter.practice => 'No practice sessions yet.',
                        _HistoryFilter.rooms =>
                          'No finished live rooms yet. Host or join one in '
                              'Arena and its results appear here.',
                        _HistoryFilter.challenges =>
                          'No played squad challenges yet. Play one in Squads '
                              'and its results appear here.',
                      },
                      textAlign: TextAlign.center,
                    ),
                  ),
                for (final item in items) item.child,
                if (showsArena && signedIn && _arenaLoading && items.isNotEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Center(
                      child: SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _arenaRoomCard(Map<String, dynamic> room) {
    final id = room['id'] as String? ?? '';
    final roomId = room['room_id'] as String? ?? id;
    final attemptId = room['attempt_id'] as String?;
    final attempt = room['attempt'];
    final when = parseArenaTime(
      room['finished_at'] ?? room['started_at'] ?? room['created_at'],
    );
    final date = arenaDate(when);
    final label = _roomStatus(room['status']);
    final correct = room['your_correct'] ?? 0;
    final answered = room['your_answered'] ?? 0;
    final score = room['your_score'] ?? 0;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        leading: CircleAvatar(
          child: Icon(
            room['status'] == 'finished'
                ? Icons.emoji_events_rounded
                : Icons.groups_rounded,
            size: 20,
          ),
        ),
        title: Text(room['name'] as String? ?? 'Arena room'),
        subtitle: Text(
          '${room['code'] ?? ''}'
          '${attempt == null ? '' : ' · Attempt $attempt'} · '
          'Host ${room['host_name'] ?? 'Learner'} · '
          '$label${date.isEmpty ? '' : ' · $date'}\n'
          '$correct/$answered correct · $score pts',
        ),
        isThreeLine: true,
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => _openArena(
          'room',
          roomId,
          room['can_review'],
          attempt: attemptId,
        ),
      ),
    );
  }

  Widget _arenaChallengeCard(Map<String, dynamic> c) {
    final id = (c['challenge_id'] ?? c['id']) as String? ?? '';
    final when = parseArenaTime(
      c['finished_at'] ?? c['started_at'] ?? c['deadline'],
    );
    final date = arenaDate(when);
    final label = _challengeStatus(c['status'], c['challenge_status']);
    final correct = c['correct_count'] ?? 0;
    final answered = c['answered_count'] ?? 0;
    final score = c['score'] ?? 0;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        leading: const CircleAvatar(child: Icon(Icons.bolt_rounded, size: 20)),
        title: Text(c['squad_name'] as String? ?? 'Squad challenge'),
        subtitle: Text(
          '${c['question_count'] ?? 0} questions · $label'
          '${date.isEmpty ? '' : ' · $date'}\n'
          '$correct/$answered correct · $score pts',
        ),
        isThreeLine: true,
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => _openArena('challenge', id, c['can_review']),
      ),
    );
  }
}

/// One session in the list. Tapping it opens its questions.
class SessionCard extends StatelessWidget {
  final StudySession session;
  const SessionCard({super.key, required this.session});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = session;
    final icon = switch (s.kind) {
      'alarm' => Icons.alarm_rounded,
      _ => Icons.auto_stories_rounded,
    };
    final outcome = switch (s.outcome) {
      'dismissed' => 'Dismissed',
      'snoozed' => 'Snoozed',
      'timed_out' => 'Not answered',
      'finished' => null,
      _ => s.kind == 'alarm' ? 'Not finished' : null,
    };
    final parts = [
      plural(s.questions, 'question'),
      '${s.correct} correct',
      if (s.duration != null) formatDuration(s.duration!),
      ?outcome,
    ];

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 5),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          ListTile(
            leading: Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(13),
              ),
              child: Icon(icon, color: theme.colorScheme.onSurface, size: 22),
            ),
            title: Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(
              '${DateFormat('EEE d MMM').format(s.startedAt)}, '
              '${formatClock(s.startedAt, use24Hour: context.watch<ThemeProvider>().use24Hour)}\n'
              '${parts.join(' · ')}',
              style: theme.textTheme.bodySmall,
            ),
            isThreeLine: true,
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => SessionScreen(session: s),
              ),
            ),
          ),
          // An alarm that was never switched off by answering can be
          // reported from here, with what the phone knows about it.
          if (s.alarmNotFinished)
            Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.only(right: 8, bottom: 4),
                child: TextButton.icon(
                  onPressed: () => showAlarmFeedback(
                    context,
                    alarmId: s.alarmId,
                    problem: 'stopped',
                    scheduled: s.startedAt,
                  ),
                  icon: const Icon(Icons.flag_outlined, size: 18),
                  label: const Text('Report this alarm'),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

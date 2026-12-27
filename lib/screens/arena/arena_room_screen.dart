/// A live Challenge room: lobby with its 6-character code, then the
/// shared live question with a server-timed countdown, then the ranked
/// leaderboard. State is fetched from the API and refreshed by Realtime
/// hints plus a light poll, so a dropped connection recovers on its own.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/arena_client.dart';
import '../../services/arena_realtime.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/question_image.dart';
import 'arena_review_screen.dart';
import 'arena_widgets.dart';

class ArenaRoomScreen extends StatefulWidget {
  final String roomId;
  final Map<String, dynamic>? initial;
  const ArenaRoomScreen({super.key, required this.roomId, this.initial});

  @override
  State<ArenaRoomScreen> createState() => _ArenaRoomScreenState();
}

class _ArenaRoomScreenState extends State<ArenaRoomScreen> {
  Map<String, dynamic>? _state;
  String? _error;
  String? _actionError;
  bool _loading = false;
  bool _busy = false;
  bool _editing = false;
  bool _dead = false;
  int _ticks = 0;
  Timer? _timer;
  ArenaRealtime? _realtime;
  Duration _clockOffset = Duration.zero;
  int? _shownPosition;
  String? _shownQuestionId;

  // Answer form for the live question.
  String? _selectedOption;
  final TextEditingController _answerCtrl = TextEditingController();
  final Map<String, String> _clientIds = {};
  Map<String, dynamic>? _lastResult;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    if (initial != null) _adopt(initial);
    _load();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      _ticks++;
      setState(() {});
      if (_ticks % 2 == 0 && !_dead) _load();
    });
    _startRealtime();
  }

  Future<void> _startRealtime() async {
    final rt = ArenaRealtime([ArenaRealtime.roomChannel(widget.roomId)]);
    rt.onHint = (_, _) => _load();
    _realtime = rt;
    await rt.connect();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _realtime?.dispose();
    _answerCtrl.dispose();
    super.dispose();
  }

  void _adopt(Map<String, dynamic> raw) {
    final state = Map<String, dynamic>.from(raw);
    final serverTime = parseArenaTime(state['room']?['server_time']);
    if (serverTime != null) {
      _clockOffset = serverTime.difference(DateTime.now().toUtc());
    }
    _state = state;
    final room = state['room'] as Map?;
    final pos = room?['current_index'];
    final question = state['question'] as Map?;
    final qid = question?['id'] as String?;
    if (pos != _shownPosition || qid != _shownQuestionId) {
      _shownPosition = pos is int ? pos : null;
      _shownQuestionId = qid;
      _selectedOption = null;
      _answerCtrl.clear();
      _lastResult = null;
    }
    if (state['your_answer'] is Map && pos is int) {
      _lastResult = Map<String, dynamic>.from(state['your_answer'] as Map);
    }
  }

  Future<void> _load() async {
    if (_loading || _dead) return;
    _loading = true;
    try {
      final raw = await ArenaClient.room(widget.roomId);
      if (!mounted) return;
      setState(() {
        _error = null;
        _adopt(raw);
      });
    } catch (e) {
      if (!mounted) return;
      final msg = arenaError(e);
      setState(() => _error = msg);
      // Not a member any more (or room vanished): stop polling.
      if (msg.toLowerCase().contains('not in this room') ||
          msg.toLowerCase().contains('no such room')) {
        _dead = true;
      }
    } finally {
      _loading = false;
    }
  }

  DateTime _serverNow() => DateTime.now().toUtc().add(_clockOffset);

  int _remainingMs(Map<String, dynamic> room) {
    final deadline = parseArenaTime(room['question_deadline']);
    if (deadline == null) return 0;
    return deadline.difference(_serverNow()).inMilliseconds;
  }

  Future<void> _copyShareLink(String url) async {
    await Clipboard.setData(ClipboardData(text: url));
    if (mounted) arenaSnack(context, 'Room link copied.');
  }

  Future<void> _shareRoomLink(Map<String, dynamic> room, String url) {
    final name = room['name'] as String? ?? 'Arena room';
    final code = room['code'] as String? ?? '';
    return shareArenaText(
      context,
      text:
          'Join my Brain O\' Clock room "$name" with code $code: $url',
      subject: 'Join my Brain O\' Clock room',
      title: 'Brain O\' Clock room invite',
    );
  }

  Future<void> _editRoom() async {
    if (_busy || _editing) return;
    final rawRoom = _state?['room'];
    if (rawRoom is! Map) return;
    final room = Map<String, dynamic>.from(rawRoom);
    setState(() {
      _editing = true;
      _actionError = null;
    });
    try {
      final status = await ArenaClient.status();
      if (!mounted) return;
      final updated = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (_) => _EditRoomDialog(
          status: status,
          room: room,
          roomId: widget.roomId,
        ),
      );
      if (updated == null || !mounted) return;
      setState(() => _adopt(updated));
      arenaSnack(context, 'Room settings updated.');
    } catch (e) {
      if (mounted) setState(() => _actionError = arenaError(e));
    } finally {
      if (mounted) setState(() => _editing = false);
    }
  }

  Future<void> _rematch() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      final status = await ArenaClient.status();
      if (!mounted) return;
      final rawRoom = _state?['room'];
      final initialTopics = rawRoom is Map
          ? (rawRoom['topics'] as List? ?? const [])
                .whereType<String>()
                .toList()
          : const <String>[];
      final setup = await showDialog<_RematchSetup>(
        context: context,
        builder: (_) => _RematchDialog(
          status: status,
          initialTopics: initialTopics,
        ),
      );
      if (setup == null || !mounted) return;
      final raw = await ArenaClient.rematchRoom(
        widget.roomId,
        topics: setup.topics,
        units: setup.units,
        questionCount: setup.questionCount,
        secondsPerQuestion: setup.secondsPerQuestion,
        revealMode: setup.revealMode,
      );
      if (!mounted) return;
      setState(() => _adopt(raw));
    } catch (e) {
      if (mounted) setState(() => _actionError = arenaError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _start() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      final raw = await ArenaClient.startRoom(widget.roomId);
      if (!mounted) return;
      setState(() => _adopt(raw));
    } catch (e) {
      if (mounted) setState(() => _actionError = arenaError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _playerAction(Map p, String action) async {
    final uid = p['user_id'] as String? ?? '';
    final name = p['display_name'] as String? ?? 'Learner';
    if (action == 'block') {
      try {
        await ArenaClient.blockUser(uid);
        if (mounted) arenaSnack(context, 'Blocked $name.');
      } catch (e) {
        if (mounted) arenaSnack(context, arenaError(e));
      }
      return;
    }
    await showArenaReportDialog(
      context,
      source: 'room',
      sourceId: widget.roomId,
      userId: uid,
      displayName: name,
    );
  }

  Future<void> _leave() async {
    final room = _state?['room'] as Map?;
    final host = room?['is_host'] == true;
    final status = room?['status'];
    if (host && (status == 'lobby' || status == 'playing')) {
      final go = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('End the room?'),
          content: const Text(
            'If you leave as the host, everyone in the room is sent back. '
            'This cannot be undone.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Stay'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('End & leave'),
            ),
          ],
        ),
      );
      if (go != true) return;
    }
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ArenaClient.leaveRoom(widget.roomId);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _actionError = arenaError(e);
      });
    }
  }

  Future<void> _submitAnswer(Map<String, dynamic> question) async {
    if (_busy) return;
    final qid = question['id'] as String;
    final type = question['type'] as String? ?? 'saq';
    final answer = type == 'mcq'
        ? (_selectedOption ?? '')
        : _answerCtrl.text.trim();
    if (answer.isEmpty) {
      arenaSnack(context, 'Choose or type an answer first.');
      return;
    }
    final clientId = _clientIds.putIfAbsent(qid, newArenaId);
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      final raw = await ArenaClient.answerRoom(
        widget.roomId,
        questionId: qid,
        answer: answer,
        clientAnswerId: clientId,
      );
      if (!mounted) return;
      final answerResult = raw['answer'];
      setState(() {
        if (answerResult is Map) {
          _lastResult = Map<String, dynamic>.from(answerResult);
        }
      });
      await _load();
      // A question ended (deadline passed): refresh straight away.
      if (_lastResult == null) _load();
    } catch (e) {
      if (!mounted) return;
      final msg = arenaError(e);
      setState(() => _actionError = msg);
      arenaSnack(context, msg);
      // The next question may already be live.
      _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final room = _state?['room'] as Map<String, dynamic>?;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          room == null
              ? 'Live room'
              : (room['name'] as String? ?? 'Room ${room['code']}'),
        ),
        actions: [
          if (room != null)
            TextButton(
              onPressed: _busy ? null : _leave,
              child: Text(
                room['status'] == 'lobby' || room['status'] == 'playing'
                    ? 'Leave'
                    : 'Close',
              ),
            ),
        ],
      ),
      body: _state == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : _ErrorCard(message: _error!, onRetry: _dead ? null : _load),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: [
                  if (_error != null && !_dead)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(
                        'Connection hiccup: $_error',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                    ),
                  if (_actionError != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(
                        _actionError!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                    ),
                  ..._buildRoom(room!),
                ],
              ),
            ),
    );
  }

  List<Widget> _buildRoom(Map<String, dynamic> room) {
    final status = room['status'] as String? ?? 'lobby';
    if (status == 'lobby') return _lobby(room);
    if (status == 'playing') return _playing(room);
    return _ended(room);
  }

  List<Widget> _lobby(Map<String, dynamic> room) {
    final theme = Theme.of(context);
    final players = (_state!['players'] as List? ?? const []);
    final activePlayers = players
        .where((p) => (p as Map)['left'] != true)
        .length;
    final isHost = room['is_host'] == true;
    final code = room['code'] as String? ?? '';
    final shareUrl =
        room['share_url'] as String? ??
        'https://brainoclock.onrender.com/join.html?room=$code';
    return [
      GlossCard(
        child: Column(
          children: [
            Text(
              room['name'] as String? ?? 'Arena room',
              style: theme.textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 10),
            Text('Room code', style: theme.textTheme.labelLarge),
            const SizedBox(height: 6),
            SelectableText(
              code,
              style: theme.textTheme.displayMedium?.copyWith(
                letterSpacing: 8,
                fontWeight: FontWeight.w700,
                fontFamily: 'monospace',
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'Share this link or code. Friends join from Arena > Challenge.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest.withValues(
                  alpha: 0.5,
                ),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: SelectableText(
                      shareUrl,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Copy link',
                    onPressed: () => _copyShareLink(shareUrl),
                    icon: const Icon(Icons.copy_rounded, size: 20),
                  ),
                  IconButton(
                    tooltip: 'Share room link',
                    onPressed: () => _shareRoomLink(room, shareUrl),
                    icon: const Icon(Icons.share_rounded, size: 20),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment: WrapAlignment.center,
              children: [
                Pill('${room['question_count']} questions'),
                Pill('${room['seconds_per_question']}s each'),
                Pill(
                  room['reveal_mode'] == 'end'
                      ? 'Reveal at end'
                      : 'Reveal each',
                ),
                if (room['uses_premium'] == true)
                  const Pill('Premium questions'),
              ],
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      Text('Players ($activePlayers)', style: theme.textTheme.titleMedium),
      const SizedBox(height: 6),
      Card(
        child: Column(
          children: [
            for (final p in players)
              ListTile(
                leading: CircleAvatar(
                  child: Text(
                    ((p['display_name'] as String?) ?? 'L').characters.first
                        .toUpperCase(),
                  ),
                ),
                title: Text(
                  '${p['display_name']}'
                  '${p['is_you'] == true ? ' (you)' : ''}',
                ),
                subtitle: p['left'] == true ? const Text('Left') : null,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (p['is_host'] == true) const Pill('Host'),
                    if (p['is_you'] != true)
                      PopupMenuButton<String>(
                        onSelected: (action) => _playerAction(p, action),
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'block', child: Text('Block')),
                          PopupMenuItem(value: 'report', child: Text('Report')),
                        ],
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      if (isHost) ...[
        PrimaryButton(
          label: _busy ? 'Starting...' : 'Start room',
          icon: Icons.play_arrow_rounded,
          onPressed: _busy || activePlayers < 2 ? null : _start,
        ),
        if (activePlayers < 2)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'At least 2 active players are needed to start.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: _busy || _editing ? null : _editRoom,
          icon: const Icon(Icons.edit_outlined),
          label: const Text('Edit room'),
        ),
      ] else
        Center(
          child: Text(
            'Waiting for the host to start...',
            style: theme.textTheme.bodyMedium,
          ),
        ),
      const SizedBox(height: 8),
      Center(
        child: Text(
          'The room closes if everyone leaves it waiting.',
          style: theme.textTheme.bodySmall,
        ),
      ),
    ];
  }

  List<Widget> _getReady(Map<String, dynamic> room) {
    final theme = Theme.of(context);
    final startsAt = parseArenaTime(room['starts_at']);
    final remainingMs = startsAt == null
        ? 0
        : startsAt.difference(_serverNow()).inMilliseconds;
    final seconds = remainingMs <= 0 ? 0 : (remainingMs / 1000).ceil();
    final startedAt = parseArenaTime(room['started_at']);
    final totalMs = startsAt != null && startedAt != null
        ? startsAt.difference(startedAt).inMilliseconds
        : 5000;
    final progress = totalMs <= 0
        ? 0.0
        : (remainingMs / totalMs).clamp(0.0, 1.0).toDouble();
    return [
      const SizedBox(height: 18),
      GlossCard(
        child: Column(
          children: [
            Icon(
              Icons.timer_outlined,
              size: 44,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(height: 10),
            Text(
              'Get ready!',
              style: theme.textTheme.headlineSmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              '$seconds',
              style: theme.textTheme.displayLarge?.copyWith(
                fontWeight: FontWeight.w700,
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              seconds <= 0
                  ? 'Loading the first question...'
                  : 'The first question starts in $seconds second'
                        '${seconds == 1 ? '' : 's'}.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 14),
            LinearProgressIndicator(
              value: progress,
              borderRadius: BorderRadius.circular(8),
            ),
            const SizedBox(height: 12),
            Text(
              '${room['question_count']} questions · '
              '${room['seconds_per_question']}s each',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      Text(
        'Questions load when the countdown ends.',
        textAlign: TextAlign.center,
        style: theme.textTheme.bodySmall,
      ),
    ];
  }

  List<Widget> _playing(Map<String, dynamic> room) {
    final theme = Theme.of(context);
    final players = (_state!['players'] as List? ?? const []);
    final currentIndex = (room['current_index'] as num? ?? 1).toInt();
    if (currentIndex < 1) return _getReady(room);
    final answered = players.where((p) => p['answered_current'] == true).length;
    final activePlayers = players.where((p) => p['left'] != true).length;
    final position = currentIndex;
    final count = (room['question_count'] as num? ?? 1).toInt();
    final remaining = _remainingMs(room);
    final secondsLeft = (remaining / 1000).ceil().clamp(0, 999);
    final question = _state!['question'];
    final result = _state!['your_answer'] ?? _lastResult;

    final children = <Widget>[
      Row(
        children: [
          Expanded(
            child: Text(
              'Question $position of $count',
              style: theme.textTheme.titleMedium,
            ),
          ),
          Pill(
            '$secondsLeft s',
            color: secondsLeft <= 5
                ? theme.colorScheme.error
                : theme.colorScheme.primary,
          ),
        ],
      ),
      const SizedBox(height: 6),
      LinearProgressIndicator(
        value: count == 0 ? 0 : position / count,
        borderRadius: BorderRadius.circular(8),
      ),
      const SizedBox(height: 4),
      Text(
        '$answered of $activePlayers players answered',
        style: theme.textTheme.bodySmall,
      ),
      const SizedBox(height: 12),
    ];

    if (result is Map) {
      final hasVerdict = result['correct'] != null;
      final correct = result['correct'] == true;
      children.add(
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!hasVerdict) ...[
                  Row(
                    children: [
                      Icon(
                        Icons.check_circle_outline_rounded,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(width: 8),
                      const Expanded(child: Text('Answer submitted')),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Answers and scores reveal when the room ends. '
                    'Keep an eye on the clock for the next question.',
                    style: theme.textTheme.bodySmall,
                  ),
                ] else ...[
                  Wrap(
                    spacing: 10,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    alignment: WrapAlignment.spaceBetween,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            correct
                                ? Icons.check_circle_rounded
                                : Icons.cancel_rounded,
                            color: correct
                                ? AppColors.success
                                : theme.colorScheme.error,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            correct ? 'Correct!' : 'Not quite',
                            style: theme.textTheme.titleMedium,
                          ),
                        ],
                      ),
                      if (result['points'] != null)
                        Pill(
                          '+${result['points']} pts'
                          '${result['elapsed_ms'] != null ? ' · ${arenaTime((result['elapsed_ms'] as num).toInt())}' : ''}',
                        ),
                    ],
                  ),
                  if (!correct &&
                      result['correct_answer'] != null &&
                      (result['correct_answer'] as String).isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      'Answer: ${result['correct_answer']}',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ],
                  if (result['explanation'] != null &&
                      (result['explanation'] as String).isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      result['explanation'] as String,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ],
                const SizedBox(height: 10),
                Text(
                  'Your answer stays up for at least 5 seconds. The next '
                  'question starts once every active player has answered '
                  'or the timer runs out.',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
      );
    } else if (question is Map) {
      final qmap = Map<String, dynamic>.from(question);
      final type = qmap['type'] as String? ?? 'saq';
      final options = (qmap['options'] as List? ?? const [])
          .whereType<String>()
          .toList();
      final imagePath = qmap['image_path'] as String? ?? '';
      children.addAll([
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  qmap['text'] as String? ?? '',
                  style: theme.textTheme.titleLarge,
                ),
                if (imagePath.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  QuestionImage(imagePath, maxHeight: 200),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (type == 'mcq')
          Card(
            child: Column(
              children: [
                for (final option in options)
                  ListTile(
                    selected: _selectedOption == option,
                    leading: Icon(
                      _selectedOption == option
                          ? Icons.radio_button_checked_rounded
                          : Icons.radio_button_off_rounded,
                    ),
                    title: Text(option),
                    onTap: _busy
                        ? null
                        : () => setState(() => _selectedOption = option),
                  ),
              ],
            ),
          )
        else
          TextField(
            controller: _answerCtrl,
            enabled: !_busy,
            minLines: 1,
            maxLines: 3,
            maxLength: 1000,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Your answer',
              hintText: 'Type your answer',
            ),
            onSubmitted: (_) => _submitAnswer(qmap),
          ),
        const SizedBox(height: 12),
        PrimaryButton(
          label: _busy ? 'Sending...' : 'Submit answer',
          icon: Icons.send_rounded,
          onPressed: _busy ? null : () => _submitAnswer(qmap),
        ),
        const SizedBox(height: 8),
        Text(
          'Answers are timed by the server. ${room['seconds_per_question']}s '
          'per question.',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall,
        ),
      ]);
    } else {
      children.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 32),
          child: Center(
            child: Column(
              children: [
                const CircularProgressIndicator(),
                const SizedBox(height: 12),
                Text(
                  'Getting the question ready...',
                  style: theme.textTheme.bodyMedium,
                ),
              ],
            ),
          ),
        ),
      );
    }
    return children;
  }

  List<Widget> _ended(Map<String, dynamic> room) {
    final theme = Theme.of(context);
    final status = room['status'] as String?;
    final results = (_state!['results'] as List? ?? const []);
    final players = (_state!['players'] as List? ?? const []);
    final activePlayers = players
        .where((p) => (p as Map)['left'] != true)
        .length;
    final isHost = room['is_host'] == true;
    final message = switch (status) {
      'cancelled' => 'The host left, so this room was cancelled.',
      'expired' => 'This room expired before it finished.',
      _ => 'Room finished',
    };
    return [
      GlossCard(
        child: Column(
          children: [
            Icon(
              status == 'finished'
                  ? Icons.emoji_events_rounded
                  : Icons.event_busy_rounded,
              size: 42,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(height: 8),
            Text(
              status == 'finished'
                  ? '${room['name'] ?? 'Room'} · Final leaderboard'
                  : message,
              style: theme.textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
            if (status == 'finished') ...[
              const SizedBox(height: 4),
              Text(
                '${room['question_count']} questions · '
                '${room['seconds_per_question']}s each',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 12),
      if (results.isNotEmpty)
        Card(
          child: Column(
            children: [
              for (final r in results)
                ListTile(
                  leading: CircleAvatar(child: Text('${r['rank']}')),
                  title: Text(
                    '${r['display_name']}'
                    '${r['is_you'] == true ? ' (you)' : ''}',
                  ),
                  subtitle: Text(
                    '${r['correct_count']} correct of '
                    '${r['answered_count']} answered'
                    '${(r['total_time_ms'] as num? ?? 0) > 0 ? ' · ${arenaTime((r['total_time_ms'] as num).toInt())}' : ''}',
                  ),
                  trailing: Text(
                    '${r['score']}',
                    style: theme.textTheme.titleLarge,
                  ),
                ),
            ],
          ),
        ),
      if (results.isEmpty)
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            'No scores were recorded for this room.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall,
          ),
        ),
      if (status == 'finished') ...[
        const SizedBox(height: 16),
        FilledButton.tonalIcon(
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) =>
                  ArenaReviewScreen(kind: 'room', id: widget.roomId),
            ),
          ),
          icon: const Icon(Icons.fact_check_outlined),
          label: const Text('Review answers'),
        ),
      ],
      if (status == 'finished' && isHost) ...[
        const SizedBox(height: 10),
        PrimaryButton(
          label: _busy ? 'Starting rematch...' : 'Rematch in this room',
          icon: Icons.replay_rounded,
          onPressed: _busy || activePlayers < 2 ? null : _rematch,
        ),
        if (activePlayers < 2)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'At least 2 active players are needed for a rematch.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Same room and code, same players, fresh questions and setup.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
          ),
      ] else if (status == 'finished') ...[
        const SizedBox(height: 8),
        Text(
          'The host can start a rematch in this room.',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall,
        ),
      ],
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(
            child: OutlinedButton(
              onPressed: _busy ? null : _leave,
              child: const Text('Leave room'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Back to Arena'),
            ),
          ),
        ],
      ),
    ];
  }
}

class _RematchSetup {
  final List<String> topics;
  final List<String> units;
  final int questionCount;
  final int secondsPerQuestion;
  final String revealMode;
  const _RematchSetup({
    required this.topics,
    required this.units,
    required this.questionCount,
    required this.secondsPerQuestion,
    required this.revealMode,
  });
}

class _RematchDialog extends StatefulWidget {
  final Map<String, dynamic> status;
  final List<String> initialTopics;
  const _RematchDialog({
    required this.status,
    this.initialTopics = const [],
  });

  @override
  State<_RematchDialog> createState() => _RematchDialogState();
}

class _RematchDialogState extends State<_RematchDialog> {
  ArenaTopicChoice? _choice;
  late int _count;
  late int _seconds;
  String _reveal = 'each';
  String? _error;

  int get _maxQ => (widget.status['max_questions'] as num? ?? 20).toInt();
  int get _minS => (widget.status['min_seconds'] as num? ?? 5).toInt();
  int get _maxS => (widget.status['max_seconds'] as num? ?? 120).toInt();

  @override
  void initState() {
    super.initState();
    if (widget.initialTopics.isNotEmpty) {
      _choice = ArenaTopicChoice(List<String>.from(widget.initialTopics), const []);
    }
    _count = _maxQ >= 5 ? 5 : _maxQ;
    _seconds = _minS <= 30 && 30 <= _maxS ? 30 : _minS;
  }

  Future<void> _pickTopics() async {
    final picked = await showArenaTopicPicker(
      context,
      title: 'Rematch topics',
      initial: _choice?.topics ?? widget.initialTopics,
    );
    if (picked != null && mounted) {
      setState(() {
        _choice = picked;
        _error = null;
      });
    }
  }

  void _submit() {
    final choice = _choice;
    if (choice == null || (choice.topics.isEmpty && choice.units.isEmpty)) {
      setState(() => _error = 'Choose at least one topic or unit.');
      return;
    }
    Navigator.pop(
      context,
      _RematchSetup(
        topics: choice.topics,
        units: choice.units,
        questionCount: _count,
        secondsPerQuestion: _seconds,
        revealMode: _reveal,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final choice = _choice;
    final selectedCount = choice == null ? 0 : choice.topics.length;
    return AlertDialog(
      title: const Text('Set up the rematch'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              OutlinedButton.icon(
                onPressed: _pickTopics,
                icon: const Icon(Icons.topic_outlined),
                label: Text(
                  selectedCount == 0
                      ? 'Choose topics or units'
                      : 'Selected $selectedCount topic'
                            '${selectedCount == 1 ? '' : 's'}',
                ),
              ),
              Text(
                'Same room, code and players with fresh questions.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              Text(
                'Questions: $_count (max $_maxQ)',
                style: theme.textTheme.labelLarge,
              ),
              Slider(
                value: _count.clamp(1, _maxQ).toDouble(),
                min: 1,
                max: _maxQ.toDouble(),
                divisions: _maxQ > 1 ? _maxQ - 1 : null,
                label: '$_count',
                onChanged: (v) => setState(() => _count = v.round()),
              ),
              Text(
                'Seconds per question: $_seconds',
                style: theme.textTheme.labelLarge,
              ),
              Slider(
                value: _seconds.clamp(_minS, _maxS).toDouble(),
                min: _minS.toDouble(),
                max: _maxS.toDouble(),
                divisions: _maxS > _minS ? _maxS - _minS : null,
                label: '${_seconds}s',
                onChanged: (v) => setState(() => _seconds = v.round()),
              ),
              const SizedBox(height: 6),
              Text('Answers reveal', style: theme.textTheme.labelLarge),
              const SizedBox(height: 6),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'each', label: Text('After each')),
                  ButtonSegment(value: 'end', label: Text('At the end')),
                ],
                selected: {_reveal},
                onSelectionChanged: (v) => setState(() => _reveal = v.first),
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(
                  _error!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Start rematch')),
      ],
    );
  }
}

class _EditRoomDialog extends StatefulWidget {
  final Map<String, dynamic> status;
  final Map<String, dynamic> room;
  final String roomId;
  const _EditRoomDialog({
    required this.status,
    required this.room,
    required this.roomId,
  });

  @override
  State<_EditRoomDialog> createState() => _EditRoomDialogState();
}

class _EditRoomDialogState extends State<_EditRoomDialog> {
  late final TextEditingController _nameCtrl;
  ArenaTopicChoice? _choice;
  late int _count;
  late int _seconds;
  String _reveal = 'each';
  bool _sending = false;
  String? _error;

  int get _maxQ => (widget.status['max_questions'] as num? ?? 20).toInt();
  int get _minS => (widget.status['min_seconds'] as num? ?? 5).toInt();
  int get _maxS => (widget.status['max_seconds'] as num? ?? 120).toInt();

  @override
  void initState() {
    super.initState();
    final room = widget.room;
    _nameCtrl = TextEditingController(text: room['name'] as String? ?? '');
    final topics = (room['topics'] as List? ?? const [])
        .whereType<String>()
        .toList();
    final units = (room['units'] as List? ?? const [])
        .whereType<String>()
        .toList();
    if (topics.isNotEmpty || units.isNotEmpty) {
      _choice = ArenaTopicChoice(topics, units);
    }
    final maxQ = _maxQ;
    final count = (room['question_count'] as num? ?? (maxQ >= 5 ? 5 : maxQ))
        .toInt();
    _count = count.clamp(1, maxQ).toInt();
    final minS = _minS;
    final maxS = _maxS < minS ? minS : _maxS;
    final seconds =
        (room['seconds_per_question'] as num? ??
                (minS <= 30 && 30 <= maxS ? 30 : minS))
            .toInt();
    _seconds = seconds.clamp(minS, maxS).toInt();
    _reveal = room['reveal_mode'] == 'end' ? 'end' : 'each';
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickTopics() async {
    final picked = await showArenaTopicPicker(
      context,
      title: 'Room topics',
      initial: _choice?.topics ?? const [],
    );
    if (picked != null && mounted) {
      setState(() {
        _choice = picked;
        _error = null;
      });
    }
  }

  Future<void> _save() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Give your room a name.');
      return;
    }
    if (name.length > 60) {
      setState(() => _error = 'Keep the room name to 60 characters.');
      return;
    }
    final choice = _choice;
    if (choice == null || (choice.topics.isEmpty && choice.units.isEmpty)) {
      setState(() => _error = 'Choose at least one topic or unit.');
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final state = await ArenaClient.updateRoom(
        widget.roomId,
        name: name,
        topics: choice.topics,
        units: choice.units,
        questionCount: _count,
        secondsPerQuestion: _seconds,
        revealMode: _reveal,
      );
      if (mounted) Navigator.pop(context, state);
    } catch (e) {
      if (mounted) {
        setState(() {
          _sending = false;
          _error = arenaError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final choice = _choice;
    final selectedCount = choice == null
        ? 0
        : choice.topics.length + choice.units.length;
    return AlertDialog(
      title: const Text('Edit room'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _nameCtrl,
                enabled: !_sending,
                maxLength: 60,
                textCapitalization: TextCapitalization.sentences,
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
                decoration: const InputDecoration(
                  labelText: 'Room name',
                  hintText: 'e.g. Friday night revision',
                ),
              ),
              const SizedBox(height: 4),
              OutlinedButton.icon(
                onPressed: _sending ? null : _pickTopics,
                icon: const Icon(Icons.topic_outlined),
                label: Text(
                  selectedCount == 0
                      ? 'Choose topics or units'
                      : 'Selected $selectedCount topic'
                            '${selectedCount == 1 ? '' : 's'}',
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Questions: $_count (max $_maxQ)',
                style: theme.textTheme.labelLarge,
              ),
              Slider(
                value: _count.clamp(1, _maxQ).toDouble(),
                min: 1,
                max: _maxQ.toDouble(),
                divisions: _maxQ > 1 ? _maxQ - 1 : null,
                label: '$_count',
                onChanged: _sending
                    ? null
                    : (v) => setState(() => _count = v.round()),
              ),
              Text(
                'Seconds per question: $_seconds',
                style: theme.textTheme.labelLarge,
              ),
              Slider(
                value: _seconds.clamp(_minS, _maxS).toDouble(),
                min: _minS.toDouble(),
                max: _maxS.toDouble(),
                divisions: _maxS > _minS ? _maxS - _minS : null,
                label: '${_seconds}s',
                onChanged: _sending
                    ? null
                    : (v) => setState(() => _seconds = v.round()),
              ),
              const SizedBox(height: 6),
              Text('Answers reveal', style: theme.textTheme.labelLarge),
              const SizedBox(height: 6),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'each', label: Text('After each')),
                  ButtonSegment(value: 'end', label: Text('At the end')),
                ],
                selected: {_reveal},
                onSelectionChanged: _sending
                    ? null
                    : (v) => setState(() => _reveal = v.first),
              ),
              const SizedBox(height: 8),
              Text(
                'The room code, link and players stay the same.',
                style: theme.textTheme.bodySmall,
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(
                  _error!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _sending ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _sending ? null : _save,
          child: Text(_sending ? 'Saving...' : 'Save changes'),
        ),
      ],
    );
  }
}

class _ErrorCard extends StatelessWidget {
  final String message;
  final VoidCallback? onRetry;
  const _ErrorCard({required this.message, this.onRetry});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(24),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.wifi_off_rounded, size: 36),
        const SizedBox(height: 10),
        Text(message, textAlign: TextAlign.center),
        if (onRetry != null) ...[
          const SizedBox(height: 12),
          FilledButton(onPressed: onRetry, child: const Text('Try again')),
        ],
      ],
    ),
  );
}

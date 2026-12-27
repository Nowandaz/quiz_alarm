/// Challenge: the live-room list, hosting a paid room, and joining by
/// 6-character code. Paid hosts pick topics/units, question count, timing
/// and when answers reveal; free accounts join any room by code.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/account.dart';
import '../../services/arena_client.dart';
import '../../services/arena_realtime.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/username_dialog.dart';
import '../upgrade_screen.dart';
import 'arena_room_screen.dart';
import 'arena_widgets.dart';

class ArenaChallengeView extends StatefulWidget {
  const ArenaChallengeView({super.key});

  @override
  State<ArenaChallengeView> createState() => _ArenaChallengeViewState();
}

class _ArenaChallengeViewState extends State<ArenaChallengeView> {
  Map<String, dynamic>? _status;
  List<dynamic> _rooms = const [];
  String? _error;
  bool _loading = false;
  bool _joining = false;
  bool _usernamePromptOpen = false;
  bool _usernameAsked = false;
  final TextEditingController _codeCtrl = TextEditingController();
  Timer? _timer;
  ArenaRealtime? _rt;
  Account? _account;

  @override
  void initState() {
    super.initState();
    _account = Account.instance..addListener(_onAccount);
    _load();
    _timer = Timer.periodic(
      const Duration(seconds: 10),
      (_) => _load(quiet: true),
    );
    final uid = Account.instance.userId;
    if (uid != null) {
      final rt = ArenaRealtime([ArenaRealtime.userChannel(uid)]);
      rt.onHint = (_, _) => _load(quiet: true);
      _rt = rt;
      rt.connect();
    }
  }

  @override
  void dispose() {
    _account?.removeListener(_onAccount);
    _timer?.cancel();
    _rt?.dispose();
    _codeCtrl.dispose();
    super.dispose();
  }

  void _onAccount() {
    if (Account.instance.isSignedIn) {
      _usernameAsked = false;
      _load();
    } else if (mounted) {
      setState(() {
        _status = null;
        _rooms = const [];
        _error = null;
        _usernameAsked = false;
      });
    }
  }

  /// Existing accounts without a username choose one on first Arena entry.
  Future<void> _maybePromptUsername() async {
    if (_usernamePromptOpen || _usernameAsked || !mounted) return;
    if (!Account.instance.isSignedIn) return;
    final status = _status;
    if (status == null) return;
    final current = status['username'];
    if (current is String && current.isNotEmpty) return;
    _usernamePromptOpen = true;
    _usernameAsked = true;
    final saved = await showUsernameDialog(
      context,
      title: 'Choose your Arena username',
    );
    _usernamePromptOpen = false;
    if (saved != null && mounted) {
      setState(() {
        final latest = _status;
        if (latest != null) {
          _status = {...latest, 'username': saved};
        }
      });
    }
  }

  Future<void> _load({bool quiet = false}) async {
    if (!Account.instance.isSignedIn) return;
    if (_loading) return;
    _loading = true;
    try {
      final results = await Future.wait([
        ArenaClient.status(),
        ArenaClient.rooms(),
      ]);
      if (!mounted) return;
      setState(() {
        _status = results[0];
        _rooms = results[1]['rooms'] as List? ?? const [];
        _error = null;
      });
      _maybePromptUsername();
    } catch (e) {
      if (!mounted) return;
      if (!quiet || _status == null) setState(() => _error = arenaError(e));
    } finally {
      _loading = false;
    }
  }

  Future<void> _join() async {
    final code = _codeCtrl.text.trim();
    if (code.length < 6) {
      arenaSnack(context, 'Enter the 6-character room code.');
      return;
    }
    if (_joining) return;
    setState(() => _joining = true);
    try {
      final state = await ArenaClient.joinRoom(code);
      if (!mounted) return;
      _codeCtrl.clear();
      await Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => ArenaRoomScreen(
            roomId: (state['room'] as Map)['id'] as String,
            initial: state,
          ),
        ),
      );
      _load();
    } catch (e) {
      if (mounted) arenaSnack(context, arenaError(e));
    } finally {
      if (mounted) setState(() => _joining = false);
    }
  }

  Future<void> _create() async {
    final status = _status;
    if (status == null) return;
    if (status['can_host'] != true) {
      arenaSnack(context, 'Live rooms need a paid plan.');
      return;
    }
    final state = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _CreateRoomDialog(status: status),
    );
    if (state == null || !mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ArenaRoomScreen(
          roomId: (state['room'] as Map)['id'] as String,
          initial: state,
        ),
      ),
    );
    _load();
  }

  @override
  Widget build(BuildContext context) {
    if (!Account.instance.isSignedIn) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(ArenaClient.signInHint, textAlign: TextAlign.center),
        ),
      );
    }
    final theme = Theme.of(context);
    final status = _status;
    final canHost = status?['can_host'] == true;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          8,
          16,
          24 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                _error!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ),
          GlossCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.sports_esports_rounded,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Text('Live rooms', style: theme.textTheme.titleLarge),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Host a room and race to answer the same questions in '
                  'real time. Join any game using its 6-character code.',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: status == null ? null : _create,
                        icon: Icon(
                          canHost
                              ? Icons.add_circle_outline_rounded
                              : Icons.lock_rounded,
                        ),
                        label: Text(
                          canHost ? 'Host a room' : 'Hosting needs a plan',
                        ),
                      ),
                    ),
                    if (!canHost && status != null) ...[
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: () => showUpgrade(context),
                        child: const Text('Plans'),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _codeCtrl,
                        textCapitalization: TextCapitalization.characters,
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(
                            RegExp('[A-Za-z0-9]'),
                          ),
                          LengthLimitingTextInputFormatter(6),
                        ],
                        decoration: const InputDecoration(
                          labelText: 'Join with a room code',
                          hintText: 'e.g. ACDF34',
                        ),
                        onSubmitted: (_) => _join(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonal(
                      onPressed: _joining ? null : _join,
                      child: Text(_joining ? 'Joining...' : 'Join'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Text('Your rooms', style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          if (_rooms.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: Text(
                  status == null
                      ? 'Loading rooms...'
                      : 'No active rooms yet. Host one or join with a code.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall,
                ),
              ),
            )
          else
            for (final row in _rooms.whereType<Map>())
              _RoomCard(
                room: Map<String, dynamic>.from(row),
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          ArenaRoomScreen(roomId: row['id'] as String),
                    ),
                  );
                  _load();
                },
              ),
        ],
      ),
    );
  }
}

class _RoomCard extends StatelessWidget {
  final Map<String, dynamic> room;
  final VoidCallback onTap;
  const _RoomCard({required this.room, required this.onTap});

  String get _statusLabel => switch (room['status']) {
    'lobby' => 'Lobby',
    'playing' =>
      'Playing · Q${room['current_index']}/${room['question_count']}',
    'finished' => 'Finished',
    'cancelled' => 'Cancelled',
    'expired' => 'Expired',
    _ => '${room['status']}',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final active = room['status'] == 'lobby' || room['status'] == 'playing';
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        onTap: onTap,
        leading: CircleAvatar(
          backgroundColor: active
              ? theme.colorScheme.primaryContainer
              : theme.colorScheme.surfaceContainerHigh,
          child: Icon(
            room['is_host'] == true ? Icons.star_rounded : Icons.groups_rounded,
          ),
        ),
        title: Text(
          '${room['name'] ?? 'Arena room'}'
          '${room['is_host'] == true ? ' (you host)' : ''}',
        ),
        subtitle: Text(
          'Host ${room['host_name']} · $_statusLabel · '
          '${room['player_count']} players · score ${room['your_score']}',
        ),
        trailing: Text(
          room['code'] as String? ?? '',
          style: theme.textTheme.titleMedium?.copyWith(
            letterSpacing: 1.5,
            fontFamily: 'monospace',
          ),
        ),
      ),
    );
  }
}

class _CreateRoomDialog extends StatefulWidget {
  final Map<String, dynamic> status;
  const _CreateRoomDialog({required this.status});

  @override
  State<_CreateRoomDialog> createState() => _CreateRoomDialogState();
}

class _CreateRoomDialogState extends State<_CreateRoomDialog> {
  final TextEditingController _nameCtrl = TextEditingController();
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
    final maxQ = _maxQ;
    _count = maxQ >= 5 ? 5 : maxQ;
    final minS = _minS;
    _seconds = minS <= 30 && 30 <= _maxS ? 30 : minS;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickTopics() async {
    final picked = await showArenaTopicPicker(
      context,
      initial: _choice?.topics ?? const [],
    );
    if (picked != null && mounted) {
      setState(() {
        _choice = picked;
        _error = null;
      });
    }
  }

  Future<void> _create() async {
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
      final state = await ArenaClient.createRoom(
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
      title: const Text('Host a live room'),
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
                autofocus: true,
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
              Text(
                'Free accounts can join this room by code and answer every '
                'question, including premium ones.',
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
          onPressed: _sending ? null : _create,
          child: Text(_sending ? 'Creating...' : 'Create room'),
        ),
      ],
    );
  }
}

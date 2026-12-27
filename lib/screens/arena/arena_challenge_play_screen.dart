/// Playing one async squad challenge: the server hands out one question at
/// a time, marks each typed answer, and scores 1000 per correct answer.
/// The final board appears as soon as the player's run finishes.
library;

import 'package:material_ui/material_ui.dart';

import '../../services/arena_client.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/question_image.dart';
import 'arena_review_screen.dart';
import 'arena_widgets.dart';

class ArenaChallengePlayScreen extends StatefulWidget {
  final String challengeId;
  final Map<String, dynamic>? initialChallenge;
  const ArenaChallengePlayScreen({
    super.key,
    required this.challengeId,
    this.initialChallenge,
  });

  @override
  State<ArenaChallengePlayScreen> createState() =>
      _ArenaChallengePlayScreenState();
}

class _ArenaChallengePlayScreenState extends State<ArenaChallengePlayScreen> {
  Map<String, dynamic>? _challenge;
  Map<String, dynamic>? _play;
  Map<String, dynamic>? _question;
  Map<String, dynamic>? _answer;
  List<dynamic> _board = const [];
  bool _finished = false;
  bool _finishedAfterAnswer = false;
  bool _loading = true;
  bool _busy = false;
  String? _error;
  String? _selectedOption;
  final TextEditingController _answerCtrl = TextEditingController();
  final Map<String, String> _clientIds = {};

  @override
  void initState() {
    super.initState();
    _challenge = widget.initialChallenge;
    _start();
  }

  @override
  void dispose() {
    _answerCtrl.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final raw = await ArenaClient.startChallenge(widget.challengeId);
      if (!mounted) return;
      final play = raw['play'] is Map
          ? Map<String, dynamic>.from(raw['play'] as Map)
          : null;
      setState(() {
        _challenge = raw['challenge'] is Map
            ? Map<String, dynamic>.from(raw['challenge'] as Map)
            : _challenge;
        _play = play;
      });
      if (play == null || play['status'] != 'playing') {
        await _loadSummary();
      } else {
        await _nextQuestion();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = arenaError(e);
        _loading = false;
      });
    }
  }

  Future<void> _nextQuestion() async {
    setState(() {
      _loading = true;
      _error = null;
      _answer = null;
      _selectedOption = null;
      _answerCtrl.clear();
    });
    try {
      final raw = await ArenaClient.challengeQuestion(widget.challengeId);
      if (!mounted) return;
      if (raw['finished'] == true) {
        if (raw['play'] is Map) {
          setState(() {
            _play = Map<String, dynamic>.from(raw['play'] as Map);
          });
        }
        await _loadSummary();
        return;
      }
      setState(() {
        if (raw['play'] is Map) {
          _play = Map<String, dynamic>.from(raw['play'] as Map);
        }
        _question = raw['question'] is Map
            ? Map<String, dynamic>.from(raw['question'] as Map)
            : null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = arenaError(e);
      });
    }
  }

  Future<void> _loadSummary() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final raw = await ArenaClient.challenge(widget.challengeId);
      if (!mounted) return;
      setState(() {
        if (raw['challenge'] is Map) {
          _challenge = Map<String, dynamic>.from(raw['challenge'] as Map);
        }
        _board = raw['board'] as List? ?? const [];
        _finished = true;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = arenaError(e);
      });
    }
  }

  Future<void> _submit() async {
    final question = _question;
    if (question == null || _busy) return;
    final qid = question['id'] as String? ?? '';
    final type = question['type'] as String? ?? 'saq';
    final text = type == 'mcq'
        ? (_selectedOption ?? '')
        : _answerCtrl.text.trim();
    if (text.isEmpty) {
      arenaSnack(context, 'Choose or type an answer first.');
      return;
    }
    final clientId = _clientIds.putIfAbsent(qid, newArenaId);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final raw = await ArenaClient.answerChallenge(
        widget.challengeId,
        questionId: qid,
        answer: text,
        clientAnswerId: clientId,
      );
      if (!mounted) return;
      setState(() {
        _answer = raw['answer'] is Map
            ? Map<String, dynamic>.from(raw['answer'] as Map)
            : null;
        if (raw['play'] is Map) {
          _play = Map<String, dynamic>.from(raw['play'] as Map);
        }
        _finishedAfterAnswer = raw['finished'] == true;
      });
    } catch (e) {
      if (!mounted) return;
      final msg = arenaError(e);
      setState(() => _error = msg);
      arenaSnack(context, msg);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Squad challenge')),
      body: _error != null && _question == null && !_finished
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.error_outline_rounded, size: 36),
                    const SizedBox(height: 10),
                    Text(_error!, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Back to squad'),
                    ),
                  ],
                ),
              ),
            )
          : _loading
          ? const Center(child: CircularProgressIndicator())
          : _finished
          ? _summary(theme)
          : _playing(theme),
    );
  }

  Widget _playing(ThemeData theme) {
    final q = _question;
    if (q == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final type = q['type'] as String? ?? 'saq';
    final options = (q['options'] as List? ?? const [])
        .whereType<String>()
        .toList();
    final imagePath = q['image_path'] as String? ?? '';
    final position = q['position'] ?? _play?['answered_count'] ?? 1;
    final challenge = _challenge;
    final deadline = parseArenaTime(challenge?['deadline']);
    final answer = _answer;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Question $position of ${challenge?['question_count'] ?? _play?['answered_count'] ?? ''}',
                style: theme.textTheme.titleMedium,
              ),
            ),
            if (deadline != null) Pill('Closes ${arenaDate(deadline)}'),
          ],
        ),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  q['text'] as String? ?? '',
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
        if (answer == null) ...[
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
              onSubmitted: (_) => _submit(),
            ),
          const SizedBox(height: 12),
          PrimaryButton(
            label: _busy ? 'Sending...' : 'Submit answer',
            icon: Icons.send_rounded,
            onPressed: _busy ? null : _submit,
          ),
          const SizedBox(height: 8),
          Text(
            'Each correct answer is worth 1000 points. One question at a '
            'time; answers are marked by the server.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall,
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
        ] else ...[
          _answerCard(theme, answer),
          const SizedBox(height: 12),
          PrimaryButton(
            label: _finishedAfterAnswer ? 'See results' : 'Next question',
            icon: _finishedAfterAnswer
                ? Icons.emoji_events_rounded
                : Icons.arrow_forward_rounded,
            onPressed: _finishedAfterAnswer ? _loadSummary : _nextQuestion,
          ),
        ],
      ],
    );
  }

  Widget _answerCard(ThemeData theme, Map<String, dynamic> answer) {
    final correct = answer['correct'] == true;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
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
                Pill(
                  '+${answer['points'] ?? 0} pts'
                  ' · ${arenaTime((answer['elapsed_ms'] as num? ?? 0).toInt())}',
                ),
              ],
            ),
            if (!correct &&
                answer['correct_answer'] != null &&
                '${answer['correct_answer']}'.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                'Answer: ${answer['correct_answer']}',
                style: theme.textTheme.bodyMedium,
              ),
            ],
            if (answer['explanation'] != null &&
                '${answer['explanation']}'.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                '${answer['explanation']}',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _summary(ThemeData theme) {
    final play = _play;
    final challenge = _challenge;
    final rows = _board.whereType<Map>().toList();
    // Show the player's own row first for quick scanning.
    final mine = rows.where((r) => r['is_you'] == true).toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        GlossCard(
          child: Column(
            children: [
              Icon(
                Icons.emoji_events_rounded,
                size: 42,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(height: 8),
              Text(
                play?['status'] == 'expired'
                    ? 'Time ran out'
                    : 'Challenge complete',
                style: theme.textTheme.titleLarge,
              ),
              if (play != null) ...[
                const SizedBox(height: 4),
                Text(
                  'Score ${play['score'] ?? 0} · '
                  '${play['correct_count'] ?? 0} correct of '
                  '${play['answered_count'] ?? 0} answered'
                  '${(play['total_time_ms'] as num? ?? 0) > 0 ? ' · ${arenaTime((play['total_time_ms'] as num).toInt())}' : ''}',
                  textAlign: TextAlign.center,
                ),
              ],
              if (mine.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'You placed #${mine.first['rank']}',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Text(
          'Challenge board · ${challenge?['question_count'] ?? ''} questions',
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: 6),
        if (rows.isEmpty)
          Text(
            'No one has played this challenge yet.',
            style: theme.textTheme.bodySmall,
          )
        else
          Card(
            child: Column(
              children: [
                for (final row in rows)
                  Container(
                    color: row['is_you'] == true
                        ? theme.colorScheme.primary.withValues(alpha: 0.10)
                        : null,
                    child: ListTile(
                      leading: CircleAvatar(child: Text('${row['rank']}')),
                      title: Text(
                        '${row['display_name']}'
                        '${row['is_you'] == true ? ' (you)' : ''}',
                      ),
                      subtitle: Text(
                        row['status'] == 'finished'
                            ? '${row['correct_count']} correct of '
                                  '${row['answered_count']} answered'
                                  '${(row['total_time_ms'] as num? ?? 0) > 0 ? ' · ${arenaTime((row['total_time_ms'] as num).toInt())}' : ''}'
                            : '${row['status']}',
                      ),
                      trailing: Text(
                        '${row['score'] ?? 0}',
                        style: theme.textTheme.titleLarge,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 16),
        FilledButton.tonalIcon(
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) =>
                  ArenaReviewScreen(kind: 'challenge', id: widget.challengeId),
            ),
          ),
          icon: const Icon(Icons.fact_check_outlined),
          label: const Text('Review answers'),
        ),
        const SizedBox(height: 8),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Back to squad'),
        ),
      ],
    );
  }
}

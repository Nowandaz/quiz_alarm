/// Review of a finished live room or squad challenge: every question, the
/// player's own answer, and the correct answer with its explanation.
/// Opened from the final leaderboard/summary and Reports > Arena.
library;

import 'package:material_ui/material_ui.dart';

import '../../services/arena_client.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/question_image.dart';
import 'arena_widgets.dart';

class ArenaReviewScreen extends StatefulWidget {
  /// 'room' for a live room, 'challenge' for a squad challenge.
  final String kind;
  final String id;

  /// Archived attempt id for reviewing an earlier rematch attempt.
  final String? attempt;
  final Map<String, dynamic>? initial;

  const ArenaReviewScreen({
    super.key,
    required this.kind,
    required this.id,
    this.attempt,
    this.initial,
  });

  @override
  State<ArenaReviewScreen> createState() => _ArenaReviewScreenState();
}

class _ArenaReviewScreenState extends State<ArenaReviewScreen> {
  Map<String, dynamic>? _review;
  String? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _review = widget.initial;
    _load();
  }

  Future<void> _load() async {
    if (_loading) return;
    _loading = true;
    try {
      final raw = widget.kind == 'challenge'
          ? await ArenaClient.challengeReview(widget.id)
          : await ArenaClient.roomReview(widget.id, attempt: widget.attempt);
      if (!mounted) return;
      setState(() {
        _review = raw;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = arenaError(e));
    } finally {
      _loading = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final review = _review;
    return Scaffold(
      appBar: AppBar(title: const Text('Review answers')),
      body: review == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.error_outline_rounded, size: 36),
                          const SizedBox(height: 10),
                          Text(_error!, textAlign: TextAlign.center),
                          const SizedBox(height: 12),
                          FilledButton(
                            onPressed: _load,
                            child: const Text('Try again'),
                          ),
                        ],
                      ),
                    ),
            )
          : RefreshIndicator(onRefresh: _load, child: _content(theme, review)),
    );
  }

  Widget _content(ThemeData theme, Map<String, dynamic> review) {
    final questions = (review['questions'] as List? ?? const [])
        .whereType<Map>()
        .map(Map<String, dynamic>.from)
        .toList();
    final room = review['room'] is Map
        ? Map<String, dynamic>.from(review['room'] as Map)
        : null;
    final play = review['play'] is Map
        ? Map<String, dynamic>.from(review['play'] as Map)
        : null;
    final challenge = review['challenge'] is Map
        ? Map<String, dynamic>.from(review['challenge'] as Map)
        : null;
    final String title;
    final String subtitle;
    if (widget.kind == 'challenge') {
      final topics = (challenge?['topics'] as List? ?? const [])
          .whereType<Map>()
          .map((t) => t['name'] as String? ?? '')
          .where((s) => s.isNotEmpty)
          .join(', ');
      title = topics.isEmpty ? 'Squad challenge' : topics;
      subtitle =
          '${challenge?['question_count'] ?? questions.length} questions'
          '${play?['score'] != null ? ' · score ${play!['score']}' : ''}'
          '${play?['correct_count'] != null ? ' · ${play!['correct_count']} correct' : ''}';
    } else {
      title = '${room?['name'] ?? 'Live room'} · ${room?['code'] ?? ''}'.trim();
      subtitle =
          '${room?['attempt'] != null ? 'Attempt ${room!['attempt']} · ' : ''}'
          '${room?['question_count'] ?? questions.length} questions'
          '${room?['host_name'] != null ? ' · host ${room!['host_name']}' : ''}';
    }
    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        8,
        16,
        24 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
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
              Text(title, style: theme.textTheme.titleLarge),
              const SizedBox(height: 4),
              Text(subtitle, style: theme.textTheme.bodySmall),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (questions.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text(
              'No questions were recorded for this game.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
          ),
        for (var i = 0; i < questions.length; i++)
          _QuestionReview(question: questions[i], index: i),
      ],
    );
  }
}

class _QuestionReview extends StatelessWidget {
  final Map<String, dynamic> question;
  final int index;
  const _QuestionReview({required this.question, required this.index});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final text = question['text'] as String? ?? '';
    final imagePath = question['image_path'] as String? ?? '';
    final options = (question['options'] as List? ?? const [])
        .whereType<String>()
        .toList();
    final yourRaw = question['your_answer'];
    final your = yourRaw is Map ? Map<String, dynamic>.from(yourRaw) : null;
    final yourText = your?['answer'] as String? ?? '';
    final correctText = question['correct_answer'] as String? ?? '';
    final explanation = question['explanation'] as String? ?? '';
    final answered = your != null;
    final correct = your?['correct'] == true;
    final position = question['position'] ?? index + 1;

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Question $position',
                    style: theme.textTheme.labelLarge,
                  ),
                ),
                if (answered)
                  Pill(
                    correct ? 'Correct' : 'Not quite',
                    color: correct ? AppColors.success : scheme.error,
                  )
                else
                  const Pill('Not answered'),
              ],
            ),
            const SizedBox(height: 8),
            Text(text, style: theme.textTheme.titleMedium),
            if (imagePath.isNotEmpty) ...[
              const SizedBox(height: 10),
              QuestionImage(imagePath, maxHeight: 180),
            ],
            if (options.isNotEmpty) ...[
              const SizedBox(height: 10),
              for (final option in options)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        option == correctText
                            ? Icons.check_circle_rounded
                            : option == yourText
                            ? Icons.cancel_rounded
                            : Icons.radio_button_unchecked_rounded,
                        size: 18,
                        color: option == correctText
                            ? AppColors.success
                            : option == yourText
                            ? scheme.error
                            : scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          option,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: option == correctText
                                ? FontWeight.w700
                                : null,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
            const SizedBox(height: 12),
            Text('Your answer', style: theme.textTheme.labelSmall),
            const SizedBox(height: 2),
            Text(
              answered
                  ? (yourText.isEmpty ? 'No answer' : yourText)
                  : 'Not answered',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: answered && !correct ? scheme.error : null,
              ),
            ),
            const SizedBox(height: 8),
            Text('Correct answer', style: theme.textTheme.labelSmall),
            const SizedBox(height: 2),
            Text(
              correctText.isEmpty ? '—' : correctText,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color: AppColors.success,
              ),
            ),
            if (answered && your['points'] != null) ...[
              const SizedBox(height: 8),
              Text(
                '+${your['points']} pts'
                '${your['elapsed_ms'] != null ? ' · ${arenaTime((your['elapsed_ms'] as num).toInt())}' : ''}',
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (explanation.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(explanation, style: theme.textTheme.bodySmall),
            ],
          ],
        ),
      ),
    );
  }
}

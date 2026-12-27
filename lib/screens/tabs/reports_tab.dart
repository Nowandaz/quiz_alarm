/// Reports tab: overall accuracy, trends against the weeks before, how
/// long alarms take to dismiss, and three short rows that open the rest:
/// "Needs revision" drops down in place, "By topic" and "History" open
/// their own screens. Trends and the topic figures are part of the paid
/// plans; everything else is open to everyone.
library;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/question_repository.dart';
import '../../models/models.dart';
import '../../services/account.dart';
import '../../services/arena_client.dart';
import '../../services/entitlements.dart';
import '../../services/question_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/coach_tour.dart';
import '../arena/arena_review_screen.dart';
import '../arena/arena_widgets.dart';
import '../history_screen.dart';
import '../practice_setup.dart';
import '../topic_stats_screen.dart';
import '../upgrade_screen.dart';

/// "1m 20s", "45s" or "2h 5m".
String formatDuration(Duration d) {
  if (d.inHours > 0) return '${d.inHours}h ${d.inMinutes % 60}m';
  if (d.inMinutes > 0) return '${d.inMinutes}m ${d.inSeconds % 60}s';
  return '${d.inSeconds}s';
}

class ReportsTab extends StatefulWidget {
  const ReportsTab({super.key});

  @override
  State<ReportsTab> createState() => _ReportsTabState();
}

class _ReportsTabState extends State<ReportsTab> {
  ReportSummary? _report;
  int _sessionCount = 0;
  bool _revisionOpen = false; // "Needs revision" starts folded away
  int _section = 0; // Progress or Arena
  String? _error;

  @override
  void initState() {
    super.initState();
    QuestionService.changes.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    QuestionService.changes.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final report = await QuestionRepository.getReport();
      final sessions = await HistoryScreen.countSessions();
      if (!mounted) return;
      setState(() {
        _report = report;
        _sessionCount = sessions;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = 'Reports could not be loaded: $e');
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    // The plan can change while the tab is open (upgrade, expiry).
    listenable: Entitlements.instance,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final theme = Theme.of(context);
    final report = _report;
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(_error!, textAlign: TextAlign.center),
        ),
      );
    }
    if (report == null) return const Center(child: CircularProgressIndicator());

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
          child: SizedBox(
            width: double.infinity,
            child: SegmentedButton<int>(
              style: ButtonStyle(
                visualDensity: VisualDensity.comfortable,
                textStyle: WidgetStatePropertyAll(theme.textTheme.labelLarge),
              ),
              segments: const [
                ButtonSegment(
                  value: 0,
                  icon: Icon(Icons.insights_rounded),
                  label: Text('Progress'),
                ),
                ButtonSegment(
                  value: 1,
                  icon: Icon(Icons.emoji_events_rounded),
                  label: Text('Arena'),
                ),
              ],
              selected: {_section},
              onSelectionChanged: (v) => setState(() => _section = v.first),
            ),
          ),
        ),
        Expanded(
          child: _section == 0
              ? _progress(context, report)
              : const ArenaHistoryView(),
        ),
      ],
    );
  }

  Widget _progress(BuildContext context, ReportSummary report) {
    final theme = Theme.of(context);
    final open = Entitlements.instance.canSeeTrends;
    final revision = report.trends.needsRevision;
    final accuracy = report.answered == 0
        ? null
        : (report.correct * 100 / report.answered).round();

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          6,
          16,
          24 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          // Headline: overall accuracy.
          GlossCard(
            key: TourKeys.reportsHero,
            child: Row(
              children: [
                ProgressRing(
                  value: report.answered == 0
                      ? 0
                      : report.correct / report.answered,
                  size: 96,
                ),
                const SizedBox(width: 20),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        accuracy == null
                            ? 'No answers yet'
                            : 'Overall accuracy',
                        style: theme.textTheme.titleLarge,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        accuracy == null
                            ? 'Answer a few questions and your progress '
                                  'shows up here.'
                            : '${report.correct} correct out of '
                                  '${report.answered} answered',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // A paid feature. Hidden until there is something to compare.
          if (!open) ...[
            const SizedBox(height: 12),
            const TrendsLockedCard(),
          ] else if (report.answered > 0) ...[
            const SizedBox(height: 12),
            _TrendsCard(trends: report.trends),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              _StatTile(
                label: 'Average time to wake',
                icon: Icons.timer_rounded,
                value: report.avgWakeTime == null
                    ? '-'
                    : formatDuration(report.avgWakeTime!),
              ),
              const SizedBox(width: 12),
              _StatTile(
                label: 'Questions per alarm',
                icon: Icons.bolt_rounded,
                value: report.avgWakeQuestions == null
                    ? '-'
                    : report.avgWakeQuestions!.toStringAsFixed(1),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6, left: 4),
            child: Text(
              report.alarmsDismissed == 0
                  ? 'The alarm figures fill in after your first alarm.'
                  : 'Averages over ${report.alarmsDismissed} dismissed '
                        'alarm${report.alarmsDismissed == 1 ? '' : 's'}.',
              style: theme.textTheme.bodySmall,
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Last 14 days', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 12),
                  _DayChart(days: report.days),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (revision.isNotEmpty)
            _RowCard(
              icon: Icons.flag_circle_outlined,
              title: 'Needs revision',
              detail: plural(revision.length, 'topic'),
              trailing: _revisionOpen
                  ? Icons.expand_less_rounded
                  : Icons.expand_more_rounded,
              onTap: () => setState(() => _revisionOpen = !_revisionOpen),
              below: !_revisionOpen
                  ? null
                  : Column(
                      children: [
                        for (final topic in revision)
                          _RevisionRow(topic: topic, figures: open),
                      ],
                    ),
            ),
          _RowCard(
            icon: Icons.topic_outlined,
            title: 'By topic',
            detail: plural(report.topics.length, 'topic'),
            trailing: open ? Icons.chevron_right_rounded : Icons.lock_rounded,
            onTap: () => open
                ? Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => TopicStatsScreen(topics: report.topics),
                    ),
                  )
                : showUpgrade(context),
          ),
          _RowCard(
            icon: Icons.history_rounded,
            title: 'History',
            detail: plural(_sessionCount, 'session'),
            trailing: Icons.chevron_right_rounded,
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (_) => const HistoryScreen()),
            ),
          ),
        ],
      ),
    );
  }
}

/// One tappable line of the Reports page: "By topic - 14 topics >".
/// [below] is shown under it inside the same card (the dropped-down
/// part of "Needs revision").
class _RowCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String detail;
  final IconData trailing;
  final VoidCallback onTap;
  final Widget? below;
  const _RowCard({
    required this.icon,
    required this.title,
    required this.detail,
    required this.trailing,
    required this.onTap,
    this.below,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          ListTile(
            leading: Icon(icon),
            title: Text(title, style: theme.textTheme.titleMedium),
            subtitle: Text(detail),
            trailing: Icon(trailing),
            onTap: onTap,
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            alignment: Alignment.topCenter,
            child: below == null
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 12, 10),
                    child: below,
                  ),
          ),
        ],
      ),
    );
  }
}

/// A topic that did badly in the last 14 days. Tapping it opens practice
/// for it. The figures are left out on plans without them.
class _RevisionRow extends StatelessWidget {
  final TopicTrend topic;
  final bool figures;
  const _RevisionRow({required this.topic, required this.figures});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => showPracticeSetup(
        context,
        initialTopics: {topic.id},
        title: topic.topic,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          children: [
            Expanded(child: Text(topic.topic)),
            if (figures)
              Text(
                '${(topic.accuracy * 100).round()}%  '
                '(${topic.correct}/${topic.answered})',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            const SizedBox(width: 6),
            const PractiseHint(),
          ],
        ),
      ),
    );
  }
}

class _StatTile extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  const _StatTile({
    required this.label,
    required this.value,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurface;
    return Expanded(
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(icon, color: color, size: 20),
              ),
              const SizedBox(height: 12),
              Text(
                value,
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(label, style: theme.textTheme.bodySmall),
            ],
          ),
        ),
      ),
    );
  }
}

/// One bar per day: full height = answers that day, green part = correct.
class _DayChart extends StatelessWidget {
  final List<DayStat> days;
  const _DayChart({required this.days});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final peak = days.fold<int>(0, (m, d) => d.answered > m ? d.answered : m);
    const height = 110.0;

    return SizedBox(
      child: Column(
        children: [
          SizedBox(
            height: height,
            child: peak == 0
                ? const Center(child: Text('No answers in this period yet.'))
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      for (final d in days)
                        Expanded(
                          child: Tooltip(
                            message:
                                '${DateFormat('d MMM').format(d.day)}: '
                                '${d.correct} of ${d.answered} correct',
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 3,
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(4),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  children: [
                                    Container(
                                      height:
                                          height *
                                          (d.answered - d.correct) /
                                          peak,
                                      color: scheme.onSurface.withValues(
                                        alpha: 0.18,
                                      ),
                                    ),
                                    Container(
                                      height: height * d.correct / peak,
                                      color: scheme.primary,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              for (final d in days)
                Expanded(
                  child: Text(
                    '${d.day.day}',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelSmall,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(width: 10, height: 10, color: scheme.primary),
              const SizedBox(width: 4),
              Text('Correct', style: theme.textTheme.labelSmall),
              const SizedBox(width: 14),
              Container(
                width: 10,
                height: 10,
                color: scheme.onSurface.withValues(alpha: 0.18),
              ),
              const SizedBox(width: 4),
              Text('Wrong', style: theme.textTheme.labelSmall),
            ],
          ),
        ],
      ),
    );
  }
}

/// How the last 14 days compare with the 14 before, this week with last
/// week, and which topics moved. A row with nothing to say is left out.
class _TrendsCard extends StatelessWidget {
  final ReportTrends trends;
  const _TrendsCard({required this.trends});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final t = trends;
    final accuracy = t.accuracy;
    final small = theme.textTheme.bodySmall;

    Widget heading(String text) => Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 2),
      child: Text(text, style: theme.textTheme.titleSmall),
    );

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Trends', style: theme.textTheme.titleMedium),
            if (t.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'Nothing answered in the last four weeks. Practise a few '
                  'questions and your trends show up here.',
                  style: small,
                ),
              ),
            if (accuracy != null) ...[
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Text(
                    '$accuracy%',
                    style: theme.textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Accuracy, last 14 days',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text(_sentence(t.comparison!), style: small),
                      ],
                    ),
                  ),
                  if (t.previousAnswered > 0)
                    Icon(
                      t.comparison!.startsWith('up')
                          ? Icons.trending_up_rounded
                          : t.comparison!.startsWith('down')
                          ? Icons.trending_down_rounded
                          : Icons.trending_flat_rounded,
                      color: scheme.onSurfaceVariant,
                    ),
                ],
              ),
            ],
            if (t.thisWeek > 0 || t.lastWeek > 0) ...[
              const Divider(height: 24),
              Row(
                children: [
                  Expanded(
                    child: _WeekCount(label: 'This week', count: t.thisWeek),
                  ),
                  Expanded(
                    child: _WeekCount(label: 'Last week', count: t.lastWeek),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  for (var i = 0; i < 7; i++)
                    _DayDot(letter: 'MTWTFSS'[i], practised: t.weekDays[i]),
                ],
              ),
              const SizedBox(height: 6),
              // Under the dots, not beside them: a narrow phone has no
              // room for both on one line.
              Text(
                'You practised on ${t.daysPractised} of 7 days this week.',
                style: small,
              ),
            ],
            if (t.improving.isNotEmpty) ...[
              heading('Improving most'),
              for (final topic in t.improving)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    children: [
                      Expanded(child: Text(topic.topic)),
                      Text(
                        '${(topic.previousAccuracy * 100).round()}% to '
                        '${(topic.accuracy * 100).round()}%',
                        style: small,
                      ),
                      const SizedBox(width: 8),
                      Pill(
                        'Up ${topic.change}',
                        icon: Icons.trending_up_rounded,
                        color: AppColors.success,
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  /// "up 8 points..." with a capital and a full stop.
  static String _sentence(String text) =>
      '${text[0].toUpperCase()}${text.substring(1)}.';
}

/// "This week" over a count of questions.
class _WeekCount extends StatelessWidget {
  final String label;
  final int count;
  const _WeekCount({required this.label, required this.count});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: theme.textTheme.bodySmall),
        Text(
          plural(count, 'question'),
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}

/// One day of the week: filled when something was answered that day.
class _DayDot extends StatelessWidget {
  final String letter;
  final bool practised;
  const _DayDot({required this.letter, required this.practised});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 24,
      height: 24,
      margin: const EdgeInsets.only(right: 5),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: practised ? scheme.primary : Colors.transparent,
        border: Border.all(
          color: practised ? scheme.primary : scheme.outlineVariant,
        ),
      ),
      child: Text(
        letter,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w800,
          color: practised ? scheme.onPrimary : scheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// Reports > Arena: finished live rooms and played squad challenges.
/// Tapping one opens the full question/answer/correct-answer review.
class ArenaHistoryView extends StatefulWidget {
  const ArenaHistoryView({super.key});

  @override
  State<ArenaHistoryView> createState() => _ArenaHistoryViewState();
}

class _ArenaHistoryViewState extends State<ArenaHistoryView> {
  Map<String, dynamic>? _data;
  String? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_loading) return;
    if (!Account.instance.isSignedIn) {
      if (mounted) {
        setState(() {
          _data = const {'rooms': [], 'challenges': []};
          _error = null;
        });
      }
      return;
    }
    _loading = true;
    try {
      final raw = await ArenaClient.history();
      if (!mounted) return;
      setState(() {
        _data = raw;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = arenaError(e));
    } finally {
      _loading = false;
    }
  }

  Future<void> _open(String kind, String id, Object? canReview) async {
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
        builder: (_) => ArenaReviewScreen(kind: kind, id: id),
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (!Account.instance.isSignedIn) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            ArenaClient.signInHint,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium,
          ),
        ),
      );
    }
    final data = _data;
    if (data == null && _error == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final rooms = ((data?['rooms'] as List?) ?? const [])
        .whereType<Map>()
        .map(Map<String, dynamic>.from)
        .toList();
    final challenges = ((data?['challenges'] as List?) ?? const [])
        .whereType<Map>()
        .map(Map<String, dynamic>.from)
        .toList();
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
          if (_error != null && data == null)
            Center(
              child: FilledButton(
                onPressed: _load,
                child: const Text('Try again'),
              ),
            )
          else if (rooms.isEmpty && challenges.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 36),
              child: Column(
                children: [
                  Icon(
                    Icons.emoji_events_rounded,
                    size: 42,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'No Arena games yet',
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Host or join a live room, or play a squad challenge, '
                    'and your results appear here to review.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            )
          else ...[
            if (rooms.isNotEmpty) ...[
              Text('Live rooms', style: theme.textTheme.titleMedium),
              const SizedBox(height: 6),
              for (final room in rooms) _roomCard(theme, room),
              const SizedBox(height: 10),
            ],
            if (challenges.isNotEmpty) ...[
              Text('Squad challenges', style: theme.textTheme.titleMedium),
              const SizedBox(height: 6),
              for (final challenge in challenges)
                _challengeCard(theme, challenge),
            ],
          ],
        ],
      ),
    );
  }

  Widget _roomCard(ThemeData theme, Map<String, dynamic> room) {
    final id = room['id'] as String? ?? '';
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
          '${room['code'] ?? ''} · Host ${room['host_name'] ?? 'Learner'} · '
          '$label${date.isEmpty ? '' : ' · $date'}\n'
          '$correct/$answered correct · $score pts',
        ),
        isThreeLine: true,
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => _open('room', id, room['can_review']),
      ),
    );
  }

  Widget _challengeCard(ThemeData theme, Map<String, dynamic> c) {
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
        onTap: () => _open('challenge', id, c['can_review']),
      ),
    );
  }
}

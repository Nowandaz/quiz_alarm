/// Small shared pieces of the Arena screens: formatting, picking topics
/// from the bank's outline (metadata only - never Arena questions), and
/// the report dialog.
library;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../services/arena_client.dart';
import '../../services/bank_provider.dart';
import '../../widgets/topic_picker.dart';

String arenaTime(int ms) {
  if (ms <= 0) return '0s';
  if (ms < 60000) return '${(ms / 1000).toStringAsFixed(1)}s';
  final m = ms ~/ 60000;
  final s = (ms % 60000) ~/ 1000;
  return '${m}m ${s}s';
}

String arenaDate(DateTime? when) {
  if (when == null) return '';
  final local = when.toLocal();
  final now = DateTime.now();
  final sameDay =
      local.year == now.year &&
      local.month == now.month &&
      local.day == now.day;
  final hh = local.hour.toString().padLeft(2, '0');
  final mm = local.minute.toString().padLeft(2, '0');
  if (sameDay) return '$hh:$mm';
  return '${local.day}/${local.month} $hh:$mm';
}

DateTime? parseArenaTime(dynamic value) {
  if (value is! String || value.isEmpty) return null;
  return DateTime.tryParse(value);
}

String arenaError(Object e) =>
    e is ArenaException ? e.message : 'Something went wrong. Try again.';

void arenaSnack(BuildContext context, String message) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// Tests replace this to capture shared text without a platform channel.
@visibleForTesting
Future<void> Function(String text, {String? subject, String? title})?
debugArenaShare;

/// Opens the phone's native share sheet with [text]. Failures (for example
/// a platform without a share sheet, or widget tests) are shown as a snack
/// instead of crashing the screen.
Future<void> shareArenaText(
  BuildContext context, {
  required String text,
  String? subject,
  String? title,
}) async {
  try {
    final hook = debugArenaShare;
    if (hook != null) {
      await hook(text, subject: subject, title: title);
      return;
    }
    await SharePlus.instance.share(
      ShareParams(text: text, subject: subject, title: title),
    );
  } catch (_) {
    if (context.mounted) {
      arenaSnack(context, 'Could not open the share sheet.');
    }
  }
}

class ArenaTopicChoice {
  final List<String> topics;
  final List<String> units;
  const ArenaTopicChoice(this.topics, this.units);
}

/// Picks topics from the bank's outline (metadata only - never Arena
/// questions) using the same searchable tree as Practice. Returns null
/// when cancelled. [allowUnits] is kept for callers that can only use
/// topics; whole units are selected by ticking their topics.
Future<ArenaTopicChoice?> showArenaTopicPicker(
  BuildContext context, {
  String title = 'Choose topics',
  bool allowUnits = true,
  Iterable<String> initial = const [],
}) {
  var current = <String>{...initial};
  return showModalBottomSheet<ArenaTopicChoice>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheetState) {
        Widget picker = TopicPicker(
          selected: current,
          onChanged: (s) => setSheetState(() => current = {...s}),
        );
        // Widget tests and isolated sheets may not have the app's bank
        // provider above them yet.
        var hasBank = true;
        try {
          ctx.read<BankProvider>();
        } catch (_) {
          hasBank = false;
        }
        if (!hasBank) {
          picker = ChangeNotifierProvider(
            create: (_) => BankProvider(),
            child: picker,
          );
        }
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx).size.height * 0.85,
            ),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                0,
                16,
                16 + MediaQuery.viewInsetsOf(ctx).bottom,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(title, style: Theme.of(ctx).textTheme.titleLarge),
                  const SizedBox(height: 4),
                  Text(
                    current.isEmpty
                        ? 'Search and tick at least one topic or unit.'
                        : '${current.length} topic'
                              '${current.length == 1 ? '' : 's'} selected',
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  Flexible(child: SingleChildScrollView(child: picker)),
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed: current.isEmpty
                        ? null
                        : () => Navigator.pop(
                            ctx,
                            ArenaTopicChoice(current.toList(), const []),
                          ),
                    child: Text(
                      current.isEmpty
                          ? 'Pick at least one topic'
                          : 'Use selection',
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}

/// Reports a player/member. [source] is room, squad or challenge.
Future<void> showArenaReportDialog(
  BuildContext context, {
  required String source,
  required String sourceId,
  required String userId,
  required String displayName,
}) async {
  String reason = 'cheating';
  final noteCtrl = TextEditingController();
  var sending = false;
  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) => AlertDialog(
        title: Text('Report $displayName'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DropdownButtonFormField<String>(
                initialValue: reason,
                decoration: const InputDecoration(labelText: 'Reason'),
                items: const [
                  DropdownMenuItem(value: 'cheating', child: Text('Cheating')),
                  DropdownMenuItem(value: 'abuse', child: Text('Abuse')),
                  DropdownMenuItem(value: 'spam', child: Text('Spam')),
                  DropdownMenuItem(
                    value: 'impersonation',
                    child: Text('Impersonation'),
                  ),
                  DropdownMenuItem(value: 'other', child: Text('Other')),
                ],
                onChanged: (v) =>
                    setDialogState(() => reason = v ?? 'cheating'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: noteCtrl,
                maxLength: 500,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Note (optional)',
                  alignLabelWithHint: true,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: sending ? null : () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: sending
                ? null
                : () async {
                    setDialogState(() => sending = true);
                    try {
                      await ArenaClient.reportUser(
                        source: source,
                        sourceId: sourceId,
                        userId: userId,
                        reason: reason,
                        note: noteCtrl.text.trim(),
                      );
                      if (ctx.mounted) Navigator.pop(ctx);
                      if (context.mounted) {
                        arenaSnack(
                          context,
                          'Report sent. Thanks for flagging it.',
                        );
                      }
                    } catch (e) {
                      if (!context.mounted) return;
                      if (ctx.mounted) {
                        setDialogState(() => sending = false);
                      }
                      arenaSnack(context, arenaError(e));
                    }
                  },
            child: const Text('Send report'),
          ),
        ],
      ),
    ),
  );
  noteCtrl.dispose();
}

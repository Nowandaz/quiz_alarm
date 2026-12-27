/// Shared dialog for choosing an Arena username: required during sign-up,
/// prompted on first Arena entry for existing accounts, and editable from
/// Settings. Returns the saved username, or null when dismissed.
library;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../services/arena_client.dart';
import '../services/username.dart';
import '../screens/arena/arena_widgets.dart';

Future<String?> showUsernameDialog(
  BuildContext context, {
  String? current,
  String title = 'Choose your username',
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _UsernameDialog(current: current, title: title),
  );
}

class _UsernameDialog extends StatefulWidget {
  final String? current;
  final String title;
  const _UsernameDialog({this.current, required this.title});

  @override
  State<_UsernameDialog> createState() => _UsernameDialogState();
}

class _UsernameDialogState extends State<_UsernameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.current ?? '',
  );
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final username = _controller.text.trim();
    final problem = usernameProblem(username);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ArenaClient.setUsername(username);
      if (mounted) Navigator.pop(context, username);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = arenaError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Usernames are unique and shown in Arena rooms and squads.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _controller,
              enabled: !_saving,
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              maxLength: 20,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9_]')),
                LengthLimitingTextInputFormatter(20),
              ],
              textInputAction: TextInputAction.done,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              onSubmitted: (_) => _save(),
              decoration: InputDecoration(
                labelText: 'Username',
                hintText: 'e.g. ada_lovelace',
                helperText: '3-20 letters, numbers or underscores',
                errorText: _error,
                errorMaxLines: 3,
                prefixIcon: const Icon(Icons.alternate_email_rounded),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Not now'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving...' : 'Save username'),
        ),
      ],
    );
  }
}

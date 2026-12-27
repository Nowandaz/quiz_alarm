/// Arena username rules shared by sign-up, Settings and the first-entry
/// prompt. Usernames are unique regardless of letter case and are shown
/// next to display names in Arena.
library;

final RegExp _validUsername = RegExp(r'^[A-Za-z0-9_]{3,20}$');

/// Null when [value] is a valid username, otherwise a sentence to show.
String? usernameProblem(String value) {
  final clean = value.trim();
  if (clean.isEmpty) return 'Choose a username.';
  if (!_validUsername.hasMatch(clean)) {
    return 'Use 3 to 20 letters, numbers or underscores.';
  }
  return null;
}

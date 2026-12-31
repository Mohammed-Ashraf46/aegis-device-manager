/// Small shared validators used by forms in both apps.
library;

abstract class Validators {
  static const int maxLabelLength = 64;

  static String? deviceLabel(String? value) {
    final text = (value ?? '').trim();
    if (text.isEmpty) return 'Give this device a name';
    if (text.length > maxLabelLength) return 'Keep it under $maxLabelLength characters';
    return null;
  }

  static String? email(String? value) {
    final text = (value ?? '').trim();
    if (text.isEmpty) return 'Enter your email';
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(text)) {
      return 'That email does not look right';
    }
    return null;
  }

  static String? password(String? value) {
    final text = value ?? '';
    if (text.length < 8) return 'Use at least 8 characters';
    return null;
  }

  static String? supportNote(String? value) {
    final text = (value ?? '').trim();
    if (text.length > 280) return 'Keep the note under 280 characters';
    return null;
  }
}

/// Human-readable byte sizes for file lists.
String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  const units = ['KB', 'MB', 'GB', 'TB'];
  double value = bytes / 1024;
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${value.toStringAsFixed(value >= 100 ? 0 : 1)} ${units[unit]}';
}

String formatRelativeTime(DateTime timestamp, DateTime now) {
  final diff = now.difference(timestamp);
  if (diff.isNegative) return 'just now';
  if (diff.inSeconds < 60) return '${diff.inSeconds}s ago';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
  if (diff.inHours < 24) return '${diff.inHours}h ago';
  return '${diff.inDays}d ago';
}

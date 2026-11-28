import 'package:intl/intl.dart';

import 'package:love_vibe_pro/utils/date_util.dart';

/// "Blocked today at 2:35 PM" / "Blocked yesterday" / "Blocked on Nov 3, 2026".
String? blockedSinceLabel(String? raw) {
  if (raw == null || raw.trim().isEmpty) return null;
  final t = DateUtil.parseServerTime(raw);
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(t.year, t.month, t.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return 'Blocked today at ${DateFormat.jm().format(t)}';
  if (diff == 1) return 'Blocked yesterday at ${DateFormat.jm().format(t)}';
  if (diff < 7) return 'Blocked $diff days ago';
  return 'Blocked on ${DateFormat('MMM d, yyyy').format(t)}';
}

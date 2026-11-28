import 'package:flutter/material.dart';

import 'package:love_vibe_pro/screens/profile/widgets/profile_plans_sheet.dart';

bool _truthy(dynamic v) => v == 1 || v == true || v?.toString() == '1';

/// A feed post shows "Subscribe" instead of "Follow" only when the creator
/// has an active plan AND turned on "Show subscribe button on posts".
bool feedShowsSubscribe(Map post) =>
    _truthy(post['author_has_plan']) && _truthy(post['author_feed_action_subscribe']);

/// Opens the creator's subscription plans (the same sheet as their profile).
Future<void> openSubscribePlans(BuildContext context, Map post, {VoidCallback? onSubscribed}) {
  final creatorId = int.tryParse((post['user_id'] ?? post['uid'] ?? '0').toString()) ?? 0;
  final name = (post['author_name'] ?? post['author_username'] ?? '').toString();
  final avatar = (post['author_avatar'] ?? '').toString();
  return showModalBottomSheet(
    context: context,
    backgroundColor: const Color(0xFF111118),
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (ctx) => ProfilePlansSheet(
      creatorId: creatorId,
      creatorName: name,
      creatorAvatar: avatar.isNotEmpty ? avatar : null,
      onSubscribed: () {
        Navigator.pop(ctx);
        onSubscribed?.call();
      },
    ),
  );
}

import 'package:flutter/material.dart';
import 'package:love_vibe_pro/services/api_service.dart';
import 'package:love_vibe_pro/widgets/neon_toast.dart';

/// Report a person from places without the full Manage-user sheet
/// (live streams, random video calls). Lands in the admin panel's
/// User Reports with [where] noted in the details.
class ReportUserDialog {
  ReportUserDialog._();

  static const _reasons = [
    'Nudity or sexual content',
    'Harassment or bullying',
    'Hate speech',
    'Violence or threats',
    'Spam',
    'Scam / Fraud',
    'Underage user',
    'Other',
  ];

  /// Returns true when the report was sent.
  static Future<bool> show(
    BuildContext context, {
    required String userId,
    required String userName,
    required String where,
  }) async {
    if (userId.isEmpty) return false;
    String? reason;
    final details = TextEditingController();
    final picked = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
          child: Container(
            margin: const EdgeInsets.all(10),
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
            decoration: BoxDecoration(
              color: const Color(0xFF151022),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: const Color(0xFFFF9F43).withValues(alpha: 0.35)),
            ),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    const Icon(Icons.flag_rounded, color: Color(0xFFFF9F43)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text('Report $userName',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800)),
                    ),
                  ]),
                  const SizedBox(height: 4),
                  Text('Our team reviews every report. $userName won\'t know it was you.',
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.5), fontSize: 12.5)),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final r in _reasons)
                        ChoiceChip(
                          label: Text(r),
                          selected: reason == r,
                          onSelected: (_) => setS(() => reason = r),
                          labelStyle: TextStyle(
                            color: reason == r ? Colors.black : Colors.white,
                            fontWeight: FontWeight.w600,
                            fontSize: 12.5,
                          ),
                          selectedColor: const Color(0xFFFF9F43),
                          backgroundColor: Colors.white.withValues(alpha: 0.07),
                          side: BorderSide.none,
                          showCheckmark: false,
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: details,
                    maxLines: 3,
                    minLines: 1,
                    maxLength: 300,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      hintText: 'Anything else? (optional)',
                      hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.35)),
                      filled: true,
                      fillColor: Colors.white.withValues(alpha: 0.06),
                      counterStyle: TextStyle(color: Colors.white.withValues(alpha: 0.3)),
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                    ),
                  ),
                  const SizedBox(height: 6),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: reason == null ? null : () => Navigator.pop(ctx, true),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFFF9F43),
                        foregroundColor: Colors.black,
                        disabledBackgroundColor: Colors.white12,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      child: const Text('Send report', style: TextStyle(fontWeight: FontWeight.w800)),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (picked != true || reason == null) return false;
    final extra = details.text.trim();
    try {
      final res = await ApiService().reportUser(
        targetUserId: userId,
        reason: reason!,
        details: '[$where] ${extra.isEmpty ? '' : extra}'.trim(),
      );
      final ok = res['status'] == 'success';
      if (context.mounted) {
        ok
            ? NeonToast.success(context, 'Report sent. Thank you.')
            : NeonToast.error(context, (res['message'] ?? 'Could not send report').toString());
      }
      return ok;
    } catch (_) {
      if (context.mounted) NeonToast.error(context, 'Could not send report');
      return false;
    }
  }
}

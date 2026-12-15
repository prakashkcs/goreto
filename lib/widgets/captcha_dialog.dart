import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:love_vibe_pro/main.dart' show navigatorKey;

/// Security check shown when the server asks for one (email sign-up, or
/// login after several wrong passwords). Resolves to (id, answer), or null
/// when the user cancels.
class CaptchaDialog extends StatefulWidget {
  final Map<String, dynamic> captcha;
  final String message;
  final Future<Map<String, dynamic>?> Function() refresh;

  const CaptchaDialog({
    super.key,
    required this.captcha,
    required this.message,
    required this.refresh,
  });

  static Future<(String, String)?> show({
    required Map<String, dynamic> captcha,
    required String message,
    required Future<Map<String, dynamic>?> Function() refresh,
  }) async {
    final ctx = navigatorKey.currentContext;
    if (ctx == null) return null;
    return showDialog<(String, String)>(
      context: ctx,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.7),
      builder: (_) => CaptchaDialog(captcha: captcha, message: message, refresh: refresh),
    );
  }

  @override
  State<CaptchaDialog> createState() => _CaptchaDialogState();
}

class _CaptchaDialogState extends State<CaptchaDialog> {
  late Map<String, dynamic> _captcha = widget.captcha;
  final _ctrl = TextEditingController();
  bool _loading = false;

  Uint8List? get _image {
    final raw = (_captcha['image'] ?? '').toString();
    final i = raw.indexOf('base64,');
    if (i < 0) return null;
    try {
      return base64Decode(raw.substring(i + 7));
    } catch (_) {
      return null;
    }
  }

  Future<void> _reload() async {
    setState(() => _loading = true);
    final c = await widget.refresh();
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (c != null) _captcha = c;
      _ctrl.clear();
    });
  }

  void _submit() {
    final v = _ctrl.text.trim();
    if (v.length < 4) return;
    Navigator.pop(context, ((_captcha['id'] ?? '').toString(), v));
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final img = _image;
    return Dialog(
      backgroundColor: const Color(0xFF17121F),
      insetPadding: const EdgeInsets.symmetric(horizontal: 28),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: const Color(0xFFD946EF).withValues(alpha: 0.35)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(colors: [Color(0xFFFF2E93), Color(0xFFB04DFF)]),
              ),
              child: const Icon(Icons.verified_user_rounded, color: Colors.white, size: 26),
            ),
            const SizedBox(height: 12),
            const Text('Security check',
                style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Text(widget.message,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 13.5, height: 1.4)),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      height: 76,
                      color: const Color(0xFF181226),
                      alignment: Alignment.center,
                      child: _loading || img == null
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFFD946EF)))
                          : Image.memory(img, fit: BoxFit.contain, gaplessPlayback: true),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: 'New code',
                  onPressed: _loading ? null : _reload,
                  icon: const Icon(Icons.refresh_rounded, color: Colors.white70),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _ctrl,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              maxLength: 8,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  color: Colors.white, fontSize: 20, letterSpacing: 6, fontWeight: FontWeight.w700),
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                counterText: '',
                hintText: 'Type the code',
                hintStyle: const TextStyle(color: Colors.white30, fontSize: 15, letterSpacing: 0),
                filled: true,
                fillColor: const Color(0xFF221A2E),
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancel', style: TextStyle(color: Colors.white54)),
                  ),
                ),
                Expanded(
                  child: GestureDetector(
                    onTap: _submit,
                    child: Container(
                      height: 46,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(23),
                        gradient: const LinearGradient(colors: [Color(0xFFFF2E93), Color(0xFFB04DFF)]),
                      ),
                      child: const Text('Continue',
                          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

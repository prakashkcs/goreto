import 'package:flutter/material.dart';
import 'package:love_vibe_pro/services/nickname_store.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:provider/provider.dart';
import 'package:love_vibe_pro/services/api_service.dart';
import 'package:love_vibe_pro/services/profile_service.dart';
import 'package:love_vibe_pro/services/socket_service.dart';
import 'package:love_vibe_pro/providers/match_provider.dart';
import 'package:love_vibe_pro/widgets/neon_toast.dart';
import 'package:love_vibe_pro/widgets/discovery_strip.dart';

/// A premium bottom sheet for managing interactions with another user.
/// Shows options like Block, Mute, Report, Disconnect Proposal, Share.
class ManageUserSheet extends StatefulWidget {
  final String userId;
  final String userName;
  final String? userAvatar;

  /// Callback when a destructive action is taken (block, disconnect) —
  /// parent may want to pop or refresh.
  final VoidCallback? onActionTaken;
  /// Called after a successful block (e.g. to close that user's profile).
  final VoidCallback? onBlocked;

  /// When viewing a cross-gender profile the primary button is "Send Proposal",
  /// so the Follow action moves here into the 3-dot menu.
  final bool showFollow;
  final bool isFollowing;
  final VoidCallback? onFollow;

  /// When the owner set Follow as the cross-gender primary button, the
  /// "Send Proposal" action lives here in the 3-dot menu instead.
  final bool showProposal;
  final VoidCallback? onSendProposal;

  /// From a chat: offer "Nickname" (saved on this phone only).
  final bool showNickname;

  const ManageUserSheet({
    super.key,
    required this.userId,
    required this.userName,
    this.userAvatar,
    this.onActionTaken,
    this.onBlocked,
    this.showFollow = false,
    this.isFollowing = false,
    this.onFollow,
    this.showProposal = false,
    this.onSendProposal,
    this.showNickname = false,
  });

  /// Convenience method to show the sheet from anywhere.
  static void show(
    BuildContext context, {
    required String userId,
    required String userName,
    String? userAvatar,
    VoidCallback? onActionTaken,
    VoidCallback? onBlocked,
    bool showFollow = false,
    bool isFollowing = false,
    VoidCallback? onFollow,
    bool showProposal = false,
    VoidCallback? onSendProposal,
    bool showNickname = false,
  }) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => ManageUserSheet(
        userId: userId,
        userName: userName,
        userAvatar: userAvatar,
        onActionTaken: onActionTaken,
        onBlocked: onBlocked,
        showFollow: showFollow,
        isFollowing: isFollowing,
        onFollow: onFollow,
        showProposal: showProposal,
        onSendProposal: onSendProposal,
        showNickname: showNickname,
      ),
    );
  }

  @override
  State<ManageUserSheet> createState() => _ManageUserSheetState();
}

class _ManageUserSheetState extends State<ManageUserSheet> {
  final ApiService _api = ApiService();

  bool _isLoading = true;
  bool _isBlocked = false;
  bool _isMuted = false;
  bool _isProposalConnected = false;
  bool _isActionLoading = false;
  // True when the current user has marked this target as 'paid chat only',
  // forcing PPM even if they're mutual friends. Loaded from the server so
  // it survives reinstalls.
  bool _ppmOverrideOn = false;
  bool _ppmCheckedRemote = false;
  // "Make paid chat only" is a monetization feature — only KYC-verified users
  // (creators) may use it.
  bool _isKycVerified = false;

  @override
  void initState() {
    super.initState();
    _loadKyc();
    _loadStatus();
  }

  Future<void> _loadKyc() async {
    bool isVerified(String? s) {
      final k = (s ?? '').toLowerCase();
      return k == 'verified' || k == 'approved';
    }

    try {
      final me = await ProfileService.instance.getCachedProfile();
      var verified = isVerified(me?.kycStatus);
      if (mounted) setState(() => _isKycVerified = verified);
      // The cached profile can be stale (KYC approved after last cache write),
      // which would wrongly hide the "Make paid chat only" option. Confirm with
      // a fresh profile fetch when the cache doesn't already say verified.
      if (!verified) {
        final fresh =
            await ProfileService.instance.getMyProfile(forceRefresh: true);
        verified = isVerified(fresh.kycStatus);
        if (mounted) setState(() => _isKycVerified = verified);
      }
    } catch (_) {}
  }

  Future<void> _loadStatus() async {
    // Kick off override fetch in parallel; doesn't gate the main UI.
    _api.getPpmOverride(int.tryParse(widget.userId) ?? 0).then((on) {
      if (mounted) {
        setState(() {
          _ppmOverrideOn = on;
          _ppmCheckedRemote = true;
        });
      }
    }).catchError((_) {});

    try {
      final status =
          await _api.getUserActionStatus(targetUserId: widget.userId);
      if (mounted) {
        setState(() {
          _isBlocked = status['is_blocked'] == true;
          _isMuted = status['is_muted'] == true;
          _isProposalConnected = (status['is_proposal_connected'] == true ||
              status['has_pending_proposal'] == true);
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _togglePpmOverride() async {
    final id = int.tryParse(widget.userId) ?? 0;
    if (id <= 0) return;
    final willForce = !_ppmOverrideOn;
    setState(() {
      _isActionLoading = true;
      _ppmOverrideOn = willForce;
    });
    final result = await _api.setPpmOverride(
      targetUserId: id,
      force: willForce,
    );
    if (!mounted) return;
    setState(() => _isActionLoading = false);
    if (result['status'] == 'success') {
      // Tell the other user in real time so their chat restriction updates
      // immediately (e.g. clears the "buy chat package" gate when free chat is
      // re-enabled) without them having to reopen the chat.
      SocketService.instance.sendMessageAction({
        'receiver_id': widget.userId,
        'action': 'paid_chat',
        'enabled': willForce ? 1 : 0,
      });
      NeonToast.success(
        context,
        willForce
            ? '${widget.userName} must now start a paid chat.'
            : '${widget.userName} can chat normally.',
      );
    } else {
      // Revert optimistic flip on failure.
      setState(() => _ppmOverrideOn = !willForce);
      NeonToast.error(
        context,
        result['message']?.toString() ?? 'Could not update setting',
      );
    }
  }

  Future<void> _toggleBlock() async {
    final willBlock = !_isBlocked;
    final confirmed = await _showConfirmDialog(
      title: willBlock
          ? 'Block ${widget.userName}?'
          : 'Unblock ${widget.userName}?',
      message: willBlock
          ? 'They won\'t be able to find your profile, send you messages, or interact with you.'
          : 'They will be able to see your profile and interact with you again.',
      confirmText: willBlock ? 'Block' : 'Unblock',
      isDestructive: willBlock,
    );
    if (confirmed != true) return;

    setState(() => _isActionLoading = true);
    try {
      final ok = willBlock
          ? await _api.blockUser(blockedId: widget.userId)
          : await _api.unblockUser(blockedId: widget.userId);
      // It used to say "blocked" even when the server refused.
      if (!ok) throw Exception('server refused');
      DiscoveryStrip.reload.value++;
      if (mounted) {
        setState(() {
          _isBlocked = willBlock;
          _isActionLoading = false;
        });
        NeonToast.show(
          context,
          willBlock
              ? '${widget.userName} blocked'
              : '${widget.userName} unblocked',
          type: willBlock ? NeonToastType.error : NeonToastType.success,
        );

        // Globally flush the Nearby feed memory cache and re-pull from server
        // to securely banish the user graphics from all interactive menus
        try {
          Provider.of<MatchProvider>(context, listen: false).loadNearbyUsers();
        } catch (_) {}

        if (willBlock && widget.onBlocked != null) {
          Navigator.of(context).pop(); // close this sheet
          widget.onBlocked!.call();
        } else {
          widget.onActionTaken?.call();
        }
      }
    } catch (_) {
      if (mounted) {
        setState(() => _isActionLoading = false);
        NeonToast.error(
            context, 'Failed to ${willBlock ? "block" : "unblock"} user');
      }
    }
  }

  Future<void> _toggleMute() async {
    final willMute = !_isMuted;
    setState(() => _isActionLoading = true);
    try {
      if (willMute) {
        await _api.muteUser(targetUserId: widget.userId);
      } else {
        await _api.unmuteUser(targetUserId: widget.userId);
      }
      if (mounted) {
        setState(() {
          _isMuted = willMute;
          _isActionLoading = false;
        });
        NeonToast.show(
          context,
          willMute ? '${widget.userName} muted' : '${widget.userName} unmuted',
          type: NeonToastType.info,
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _isActionLoading = false);
        NeonToast.error(
            context, 'Failed to ${willMute ? "mute" : "unmute"} user');
      }
    }
  }

  Future<void> _disconnectProposal() async {
    final confirmed = await _showConfirmDialog(
      title: 'Disconnect from ${widget.userName}?',
      message:
          'This will break your proposal connection. You can send a new proposal later.',
      confirmText: 'Disconnect',
      isDestructive: true,
    );
    if (confirmed != true) return;

    setState(() => _isActionLoading = true);
    try {
      final result = await _api.disconnectProposal(targetUserId: widget.userId);
      if (mounted) {
        setState(() {
          _isProposalConnected = false;
          _isLoading = true; // Reload to get fresh status
          _isActionLoading = false;
        });
        _loadStatus();
        NeonToast.show(
          context,
          result['message'] ?? 'Proposal disconnected',
          type: NeonToastType.info,
        );
        widget.onActionTaken?.call();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isActionLoading = false);
        NeonToast.error(context, 'Failed to disconnect');
      }
    }
  }

  Future<void> _reportUser() async {
    final result = await _showReportDialog();
    if (result == null) return;

    setState(() => _isActionLoading = true);
    try {
      final response = await _api.reportUser(
        targetUserId: widget.userId,
        reason: result['reason']!,
        details: result['details'],
      );
      if (mounted) {
        setState(() => _isActionLoading = false);
        if (response['status'] == 'success') {
          NeonToast.success(context, 'Report submitted. Thank you.');
          if (mounted) Navigator.pop(context);
        } else {
          NeonToast.error(context, response['message'] ?? 'Failed to report');
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isActionLoading = false);
        final msg = e.toString().replaceFirst('Exception: ', '');
        NeonToast.error(context, msg);
      }
    }
  }

  void _shareProfile() {
    final profileUrl = 'https://goreto.org/ekloadmin/profile/${widget.userId}';
    Share.share(
      'Check out ${widget.userName}\'s profile on Goreto! $profileUrl',
      subject: '${widget.userName} on Goreto',
    );
  }

  void _copyProfileLink() {
    final profileUrl = 'https://goreto.org/ekloadmin/profile/${widget.userId}';
    Clipboard.setData(ClipboardData(text: profileUrl));
    NeonToast.success(context, 'Profile link copied!');
  }

  // ════════════════════════════════════════════════════════
  // DIALOGS
  // ════════════════════════════════════════════════════════

  Future<bool?> _showConfirmDialog({
    required String title,
    required String message,
    required String confirmText,
    bool isDestructive = false,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1A2E),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(
            color: isDestructive
                ? const Color(0xFFEF4444)
                : const Color(0xFF6366F1),
            width: 1.2,
          ),
        ),
        title: Text(title,
            style: const TextStyle(color: Colors.white, fontSize: 18)),
        content: Text(message,
            style: TextStyle(color: Colors.white.withValues(alpha: 0.7))),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child:
                const Text('Cancel', style: TextStyle(color: Colors.white54)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: isDestructive
                  ? const Color(0xFFEF4444)
                  : const Color(0xFF6366F1),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
            ),
            child:
                Text(confirmText, style: const TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  Future<Map<String, String>?> _showReportDialog() {
    String? selectedReason;
    final detailsController = TextEditingController();
    final reasons = [
      'Spam',
      'Harassment',
      'Fake Profile',
      'Inappropriate Content',
      'Child sexual abuse / exploitation (CSAE)',
      'Scam / Fraud',
      'Underage User',
      'Other',
    ];

    return showDialog<Map<String, String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF1A1A2E),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: const BorderSide(color: Color(0xFFF59E0B), width: 1.2),
          ),
          title: Row(
            children: [
              const Icon(Icons.flag_rounded,
                  color: Color(0xFFF59E0B), size: 22),
              const SizedBox(width: 8),
              Text('Report ${widget.userName}',
                  style: const TextStyle(color: Colors.white, fontSize: 18)),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Select a reason:',
                  style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.6), fontSize: 13),
                ),
                const SizedBox(height: 10),
                ...reasons.map((reason) => RadioListTile<String>(
                      value: reason,
                      groupValue: selectedReason,
                      onChanged: (v) =>
                          setDialogState(() => selectedReason = v),
                      title: Text(reason,
                          style: const TextStyle(
                              color: Colors.white, fontSize: 14)),
                      activeColor: const Color(0xFFF59E0B),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      visualDensity:
                          const VisualDensity(horizontal: -4, vertical: -4),
                    )),
                const SizedBox(height: 12),
                TextField(
                  controller: detailsController,
                  maxLines: 3,
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                  decoration: InputDecoration(
                    hintText: 'Additional details (optional)',
                    hintStyle:
                        TextStyle(color: Colors.white.withValues(alpha: 0.3)),
                    filled: true,
                    fillColor: Colors.white.withValues(alpha: 0.05),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(
                          color: Colors.white.withValues(alpha: 0.1)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(
                          color: Colors.white.withValues(alpha: 0.1)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: Color(0xFFF59E0B)),
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child:
                  const Text('Cancel', style: TextStyle(color: Colors.white54)),
            ),
            ElevatedButton(
              onPressed: selectedReason == null
                  ? null
                  : () => Navigator.pop(ctx, {
                        'reason': selectedReason!,
                        'details': detailsController.text.trim(),
                      }),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFF59E0B),
                disabledBackgroundColor: Colors.white.withValues(alpha: 0.1),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
              ),
              child: const Text('Submit Report',
                  style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
  }

  // ════════════════════════════════════════════════════════
  // BUILD
  // ════════════════════════════════════════════════════════

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFF111118),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(
          top: BorderSide(color: Color(0xFF6366F1), width: 1.5),
        ),
      ),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Handle bar
            Container(
              margin: const EdgeInsets.only(top: 10, bottom: 4),
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            // Header
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 20,
                    backgroundColor: const Color(0xFF2A2A3A),
                    backgroundImage: widget.userAvatar != null &&
                            widget.userAvatar!.startsWith('http')
                        ? NetworkImage(widget.userAvatar!)
                        : null,
                    child: widget.userAvatar == null ||
                            !widget.userAvatar!.startsWith('http')
                        ? const Icon(Icons.person,
                            color: Colors.white38, size: 20)
                        : null,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Manage ${widget.userName}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          'Choose an action below',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.4),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_isActionLoading)
                    const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Color(0xFF6366F1),
                      ),
                    ),
                ],
              ),
            ),
            const Divider(height: 1, color: Colors.white12),

            if (_isLoading)
              const Padding(
                padding: EdgeInsets.all(30),
                child: CircularProgressIndicator(color: Color(0xFF6366F1)),
              )
            else ...[
              // Follow / Unfollow — shown here for cross-gender profiles where
              // the primary on-profile button is "Send Proposal" instead.
              if (widget.showFollow)
                _buildOption(
                  icon: widget.isFollowing
                      ? Icons.person_remove_alt_1
                      : Icons.person_add_alt_1,
                  label: widget.isFollowing ? 'Unfollow' : 'Follow',
                  subtitle: widget.isFollowing
                      ? 'Stop seeing their posts in your feed'
                      : 'Follow to see their posts in your feed',
                  color: const Color(0xFF3B82F6),
                  onTap: _isActionLoading
                      ? null
                      : () {
                          widget.onFollow?.call();
                          Navigator.pop(context);
                        },
                ),

              // Send Proposal — shown here for cross-gender profiles where the
              // primary on-profile button is "Follow" instead.
              if (widget.showProposal)
                _buildOption(
                  icon: Icons.favorite_rounded,
                  label: 'Send Proposal',
                  subtitle: 'Send ${widget.userName} a proposal',
                  color: const Color(0xFFFF2D55),
                  onTap: _isActionLoading
                      ? null
                      : () {
                          widget.onSendProposal?.call();
                          Navigator.pop(context);
                        },
                ),

              // Block / Unblock
              _buildOption(
                icon: _isBlocked ? Icons.check_circle_outline : Icons.block,
                label: _isBlocked ? 'Unblock' : 'Block',
                subtitle: _isBlocked
                    ? 'Allow them to interact with you again'
                    : 'Prevent them from contacting you',
                color: const Color(0xFFEF4444),
                onTap: _isActionLoading ? null : _toggleBlock,
              ),

              // Mute / Unmute
              _buildOption(
                icon: _isMuted ? Icons.volume_up : Icons.volume_off,
                label: _isMuted ? 'Unmute' : 'Mute',
                subtitle: _isMuted
                    ? 'Receive notifications from them again'
                    : 'Stop notifications from this user',
                color: const Color(0xFFF59E0B),
                onTap: _isActionLoading ? null : _toggleMute,
              ),

              // PPM override — force this user into paid chat even if friend.
              // KYC-verified users only (monetization feature).
              if (_ppmCheckedRemote && _isKycVerified)
                _buildOption(
                  icon: _ppmOverrideOn
                      ? Icons.lock_open_rounded
                      : Icons.paid_rounded,
                  label: _ppmOverrideOn
                      ? 'Allow free chat'
                      : 'Make paid chat only',
                  subtitle: _ppmOverrideOn
                      ? 'Drop the paid-chat lock for this user.'
                      : 'Force this user to buy a time package even if you become friends.',
                  color: const Color(0xFF22C55E),
                  onTap: _isActionLoading ? null : _togglePpmOverride,
                ),

              // Disconnect Proposal (only if connected)
              if (_isProposalConnected)
                _buildOption(
                  icon: Icons.heart_broken,
                  label: 'Disconnect Proposal',
                  subtitle: 'Break your proposal connection',
                  color: const Color(0xFFEC4899),
                  onTap: _isActionLoading ? null : _disconnectProposal,
                ),

              if (widget.showNickname)
                _buildOption(
                  icon: Icons.badge_rounded,
                  label: 'Nickname',
                  subtitle: NicknameStore.of(widget.userId) != null
                      ? 'Shown as "${NicknameStore.of(widget.userId)}" · only you see it'
                      : 'Give ${widget.userName} a name only you see',
                  color: const Color(0xFFB04DFF),
                  onTap: () {
                    final nav = Navigator.of(context);
                    final rootCtx = nav.context;
                    nav.pop();
                    NicknameStore.edit(rootCtx, widget.userId, widget.userName);
                  },
                ),

              // Report
              _buildOption(
                icon: Icons.flag_rounded,
                label: 'Report',
                subtitle: 'Report inappropriate behavior',
                color: const Color(0xFFF97316),
                onTap: _isActionLoading ? null : _reportUser,
              ),

              const Divider(height: 1, color: Colors.white12, indent: 60),

              // Share
              _buildOption(
                icon: Icons.share_rounded,
                label: 'Share Profile',
                subtitle: 'Share this profile with friends',
                color: const Color(0xFF06B6D4),
                onTap: _shareProfile,
              ),

              // Copy Link
              _buildOption(
                icon: Icons.link_rounded,
                label: 'Copy Profile Link',
                subtitle: 'Copy the profile URL to clipboard',
                color: const Color(0xFF8B5CF6),
                onTap: _copyProfileLink,
              ),
            ],

            const SizedBox(height: 8),

            // Cancel button
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: SizedBox(
                width: double.infinity,
                child: TextButton(
                  onPressed: () => Navigator.pop(context),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(
                          color: Colors.white.withValues(alpha: 0.1)),
                    ),
                  ),
                  child: const Text(
                    'Cancel',
                    style: TextStyle(color: Colors.white54, fontSize: 15),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOption({
    required IconData icon,
    required String label,
    required String subtitle,
    required Color color,
    VoidCallback? onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        splashColor: color.withValues(alpha: 0.1),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: color, size: 20),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.4),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right,
                color: Colors.white.withValues(alpha: 0.2),
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

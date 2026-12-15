import 'package:love_vibe_pro/services/feedback_fx.dart';

import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:video_player/video_player.dart';
import 'package:love_vibe_pro/services/chat_service.dart';
import 'package:love_vibe_pro/services/sound_service.dart';
import 'package:love_vibe_pro/services/api_service.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:love_vibe_pro/services/fast_audio_source.dart';
import 'package:love_vibe_pro/widgets/neon_toast.dart';
import 'package:love_vibe_pro/screens/profile_screen.dart';
import 'package:flutter/services.dart';

import 'dart:ui' as ui;

// ═══════════════════════════════════════════════════════════════════════════════
//  StoryViewScreen  –  Multi-story viewer with neon cyberpunk UI
// ═══════════════════════════════════════════════════════════════════════════════

class StoryViewScreen extends StatefulWidget {
  /// All stories for the tapped user, played in sequence.
  final List<dynamic> stories;
  final String username;

  const StoryViewScreen({
    super.key,
    required this.stories,
    required this.username,
  });

  @override
  State<StoryViewScreen> createState() => _StoryViewScreenState();
}

class _StoryViewScreenState extends State<StoryViewScreen>
    with SingleTickerProviderStateMixin {
  int _currentIndex = 0;
  VideoPlayerController? _videoController;
  AnimationController? _progressController;

  final ApiService _api = ApiService();
  String _currentUserId = '';
  // Story ids we've already counted a view for this session (avoid dup calls).
  final Set<String> _viewedStoryIds = {};
  // Whether any story was deleted — signals the home feed to refresh on exit.
  bool _didDelete = false;

  String get _currentStoryId =>
      (_currentStory['id'] ?? _currentStory['story_id'] ?? '').toString();
  String get _currentStoryOwnerId =>
      (_currentStory['user_id'] ?? _currentStory['userId'] ?? '').toString();
  bool get _isOwnStory =>
      _currentUserId.isNotEmpty && _currentUserId == _currentStoryOwnerId;

  /// Actively animating flying emojis
  final List<_FlyingEmojiEntry> _flyingEmojis = [];

  /// My reaction per story id (seeded from the server's my_reaction).
  final Map<String, String> _myReactions = {};

  /// Stories whose owner already got a "Reacted ❤️ to your story" message
  /// from this viewing, so tapping several emojis doesn't spam their chat.
  final Set<String> _reactionDmSent = {};

  String get _myReaction =>
      _myReactions[_currentStoryId] ??
      (_currentStory['my_reaction'] ?? '').toString();

  /// Name, avatar and image of the current story's owner, for chat messages.
  ({String name, String avatar, String media}) _ownerInfo() {
    String pick(List<String> keys) {
      for (final k in keys) {
        final v = _currentStory[k];
        if (v != null && v.toString().isNotEmpty) return v.toString();
      }
      return '';
    }

    return (
      name: pick(['user_name', 'userName', 'name']),
      avatar: pick(['user_avatar', 'userAvatar', 'profile_pic']),
      media: pick(['media_url', 'mediaUrl', 'url']),
    );
  }

  // Reply bar
  final TextEditingController _replyController = TextEditingController();
  final FocusNode _replyFocus = FocusNode();
  bool _isSendingReply = false;

  // Music
  AudioPlayer? _musicPlayer;
  String _currentMusicTitle = '';
  int _musicGen =
      0; // incremented each time music changes to cancel stale fetches

  static const Duration _defaultStoryDuration = Duration(seconds: 6);

  // ── URL helpers ─────────────────────────────────────────────────────────────

  /// Cleans a URL that may be stored as a JSON array string, e.g. '["url"]'.
  String _getCleanUrl(dynamic story) {
    final raw =
        (story['media_url'] ??
                story['file_url'] ??
                story['image'] ??
                story['image_url'] ??
                '')
            .toString();
    if (raw.startsWith('[')) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List && decoded.isNotEmpty) return decoded[0].toString();
      } catch (_) {}
    }
    return raw;
  }

  bool _isVideoUrl(String url) {
    final lower = url.toLowerCase();
    return lower.endsWith('.mp4') ||
        lower.endsWith('.mov') ||
        lower.endsWith('.m4v') ||
        lower.endsWith('.webm');
  }

  // ── Convenience getters ─────────────────────────────────────────────────────

  dynamic get _currentStory => widget.stories[_currentIndex];
  String get _currentUrl => _getCleanUrl(_currentStory);
  bool get _isCurrentVideo =>
      (_currentStory['type']?.toString() == 'video') ||
      _isVideoUrl(_currentUrl);

  // ── Lifecycle ───────────────────────────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    _progressController =
        AnimationController(vsync: this, duration: _defaultStoryDuration)
          ..addStatusListener((status) {
            if (status == AnimationStatus.completed) _nextStory();
          });
    _loadCurrentStory();
    _loadCurrentUserId();
    _replyFocus.addListener(() {
      if (_replyFocus.hasFocus) {
        _progressController?.stop();
      } else {
        _progressController?.forward();
      }
    });
  }

  Future<void> _loadCurrentUserId() async {
    final prefs = await SharedPreferences.getInstance();
    final uid = prefs.getString('user_id') ?? '';
    if (mounted) setState(() => _currentUserId = uid);
  }

  /// Records a view for the current story (server ignores the owner's own view).
  void _recordCurrentView() {
    final id = _currentStoryId;
    if (id.isEmpty || _viewedStoryIds.contains(id)) return;
    _viewedStoryIds.add(id);
    _api.recordStoryView(id);
  }

  Future<void> _confirmDeleteStory() async {
    _progressController?.stop();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1A1A),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: Color(0xFFFF0055), width: 1),
        ),
        title: const Text(
          'Delete story?',
          style: TextStyle(color: Colors.white),
        ),
        content: const Text(
          'This story will be permanently removed.',
          style: TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text(
              'Cancel',
              style: TextStyle(color: Colors.white54),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Delete',
              style: TextStyle(
                color: Color(0xFFFF0055),
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _deleteStory();
    } else {
      _progressController?.forward();
    }
  }

  Future<void> _deleteStory() async {
    final id = _currentStoryId;
    if (id.isEmpty) return;
    final ok = await _api.deleteStory(id);
    if (!mounted) return;
    if (ok) {
      _didDelete = true;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Story deleted'),
          duration: Duration(seconds: 2),
        ),
      );
      widget.stories.removeAt(_currentIndex);
      if (widget.stories.isEmpty) {
        Navigator.pop(context, true);
        return;
      }
      if (_currentIndex >= widget.stories.length) {
        _currentIndex = widget.stories.length - 1;
      }
      _loadCurrentStory();
      setState(() {});
    } else {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Failed to delete story')));
      _progressController?.forward();
    }
  }

  Widget _buildOwnerViewersBar() {
    final count =
        int.tryParse((_currentStory['view_count'] ?? 0).toString()) ?? 0;
    final reacts =
        int.tryParse((_currentStory['reaction_count'] ?? 0).toString()) ?? 0;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: GestureDetector(
        onTap: _showViewersSheet,
        child: Container(
          height: 50,
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(30),
            border: Border.all(color: const Color(0xFF00E5FF), width: 1.5),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(
                Icons.visibility_outlined,
                color: Colors.white,
                size: 20,
              ),
              const SizedBox(width: 8),
              Text(
                count == 1 ? '1 viewer' : '$count viewers',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (reacts > 0) ...[
                Text(
                  '  ·  ',
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.5)),
                ),
                const Icon(
                  Icons.favorite_rounded,
                  color: Color(0xFFFF007F),
                  size: 17,
                ),
                const SizedBox(width: 4),
                Text(
                  '$reacts',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(width: 6),
              const Icon(
                Icons.keyboard_arrow_up_rounded,
                color: Colors.white54,
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Opens the story owner's profile. The story (timer, video, music) pauses
  /// while the profile is open and carries on when the user comes back.
  Future<void> _openOwnerProfile() async {
    final ownerId = (_currentStory['user_id'] ?? _currentStory['userId'] ?? '')
        .toString()
        .trim();
    if (ownerId.isEmpty || ownerId == '0') return;
    FeedbackFx.play(Fx.open);
    _progressController?.stop();
    _videoController?.pause();
    _musicPlayer?.pause();
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ProfileScreen(userId: ownerId)),
    );
    if (!mounted) return;
    _videoController?.play();
    _musicPlayer?.resume();
    _progressController?.forward();
  }

  Future<void> _showViewersSheet() async {
    _progressController?.stop();
    final id = _currentStoryId;
    await showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF12121A),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.9,
        minChildSize: 0.4,
        builder: (ctx, scroll) => FutureBuilder<Map<String, dynamic>>(
          future: _api.getStoryViewers(id),
          builder: (ctx, snap) {
            final viewers = List<dynamic>.from(
              (snap.data?['viewers'] as List?) ?? const [],
            );
            // People who reacted come first; count each emoji for the summary.
            final tally = <String, int>{};
            for (final v in viewers) {
              final r = (v is Map ? v['reaction'] : null)?.toString() ?? '';
              if (r.isNotEmpty) tally[r] = (tally[r] ?? 0) + 1;
            }
            int hasR(dynamic v) =>
                ((v is Map ? v['reaction'] : null)?.toString() ?? '').isEmpty
                ? 1
                : 0;
            viewers.sort((a, b) => hasR(a).compareTo(hasR(b)));
            final reactedCount = tally.values.fold<int>(0, (a, b) => a + b);
            return Column(
              children: [
                Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(top: 10, bottom: 6),
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.visibility_outlined,
                        color: Color(0xFF00E5FF),
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${viewers.length} ${viewers.length == 1 ? 'viewer' : 'viewers'}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (reactedCount > 0) ...[
                        const SizedBox(width: 12),
                        const Icon(
                          Icons.favorite_rounded,
                          color: Color(0xFFFF007F),
                          size: 18,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '$reactedCount',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (tally.isNotEmpty)
                  SizedBox(
                    height: 40,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      children:
                          (tally.entries.toList()
                                ..sort((a, b) => b.value.compareTo(a.value)))
                              .map(
                                (e) => Container(
                                  margin: const EdgeInsets.only(right: 8),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.07),
                                    borderRadius: BorderRadius.circular(20),
                                    border: Border.all(
                                      color: Colors.white.withValues(
                                        alpha: 0.1,
                                      ),
                                    ),
                                  ),
                                  child: Text(
                                    '${e.key}  ${e.value}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              )
                              .toList(),
                    ),
                  ),
                if (snap.connectionState == ConnectionState.waiting)
                  const Expanded(
                    child: Center(
                      child: CircularProgressIndicator(
                        color: Color(0xFFFF007F),
                      ),
                    ),
                  )
                else if (viewers.isEmpty)
                  const Expanded(
                    child: Center(
                      child: Text(
                        'No viewers yet',
                        style: TextStyle(color: Colors.white54),
                      ),
                    ),
                  )
                else
                  Expanded(
                    child: ListView.builder(
                      controller: scroll,
                      itemCount: viewers.length,
                      itemBuilder: (c, i) {
                        final v = viewers[i] as Map<String, dynamic>;
                        final avatar = (v['avatar'] ?? '').toString();
                        final name = (v['name'] ?? 'User').toString();
                        final reaction = (v['reaction'] ?? '').toString();
                        return ListTile(
                          leading: CircleAvatar(
                            radius: 20,
                            backgroundColor: const Color(0xFF2A2A2A),
                            backgroundImage:
                                avatar.isNotEmpty && avatar.startsWith('http')
                                ? CachedNetworkImageProvider(avatar)
                                : null,
                            child: avatar.isEmpty
                                ? Text(
                                    name.isNotEmpty
                                        ? name[0].toUpperCase()
                                        : '?',
                                    style: const TextStyle(color: Colors.white),
                                  )
                                : null,
                          ),
                          title: Text(
                            name,
                            style: const TextStyle(color: Colors.white),
                          ),
                          trailing: reaction.isNotEmpty
                              ? Text(
                                  reaction,
                                  style: const TextStyle(fontSize: 22),
                                )
                              : null,
                        );
                      },
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
    if (mounted) _progressController?.forward();
  }

  void _loadCurrentStory() {
    _progressController?.reset();
    _videoController?.dispose();
    _videoController = null;
    _recordCurrentView();

    if (_isCurrentVideo) {
      _videoController =
          VideoPlayerController.networkUrl(Uri.parse(_currentUrl))
            ..initialize().then((_) {
              if (!mounted) return;
              final dur = _videoController!.value.duration;
              _progressController?.duration = dur.inSeconds > 0
                  ? dur
                  : _defaultStoryDuration;
              _videoController!.setLooping(false);
              _videoController!.play();
              _progressController?.forward();
              setState(() {});
            });
    } else {
      _progressController?.duration = _defaultStoryDuration;
      _progressController?.forward();
    }

    // Play the attached custom audio clip directly (≤60s, looped). Default
    // iTunes music has been removed — only user-uploaded trending audio plays.
    final musicUrl = (_currentStory['music_url'] ?? '').toString().trim();
    final music = (_currentStory['music'] ?? _currentStory['music_title'] ?? '')
        .toString()
        .trim();
    if (musicUrl.isNotEmpty) {
      _playMusicUrl(musicUrl, music);
    } else {
      _musicGen++;
      final old = _musicPlayer;
      _musicPlayer = null;
      old?.stop();
      old?.dispose();
      if (mounted) setState(() => _currentMusicTitle = '');
    }

    setState(() {});
  }

  /// Plays the story's attached custom audio clip directly (looped, ≤60s).
  Future<void> _playMusicUrl(String url, String title) async {
    final gen = ++_musicGen;

    final old = _musicPlayer;
    _musicPlayer = null;
    old?.stop();
    old?.dispose();

    if (mounted) setState(() => _currentMusicTitle = title);

    try {
      final player = AudioPlayer();
      if (gen != _musicGen) {
        player.dispose();
        return;
      }
      _musicPlayer = player;
      await player.setReleaseMode(ReleaseMode.loop);
      await player.play(await FastAudio.source(url));
    } catch (_) {
      if (gen == _musicGen && mounted) setState(() => _currentMusicTitle = '');
    }
  }

  void _nextStory() {
    if (_currentIndex < widget.stories.length - 1) {
      setState(() => _currentIndex++);
      _loadCurrentStory();
    } else {
      Navigator.pop(context, _didDelete);
    }
  }

  void _prevStory() {
    if (_currentIndex > 0) {
      setState(() => _currentIndex--);
      _loadCurrentStory();
    } else {
      // Restart current story
      _progressController?.reset();
      _progressController?.forward();
    }
  }

  void _onEmojiTap(String emoji) {
    SoundService().playReact();
    HapticFeedback.selectionClick();
    // Persist the reaction so the story owner can see who reacted (and with what).
    final id = _currentStoryId;
    if (id.isNotEmpty && !_isOwnStory) {
      _api.reactToStory(id, emoji);
      setState(() => _myReactions[id] = emoji);
      // Like other apps, the owner also gets it in chat:
      // "Reacted ❤️ to your story" with the story thumbnail.
      final ownerId = _currentStoryOwnerId;
      if (ownerId.isNotEmpty && _reactionDmSent.add(id)) {
        final o = _ownerInfo();
        () async {
          try {
            await ChatService.instance.sendMessage(
              receiverId: ownerId,
              content: emoji,
              recipientName: o.name,
              recipientAvatar: o.avatar,
              storyReplyMedia: o.media,
            );
          } catch (_) {
            // The reaction itself is saved; the chat copy is best-effort.
          }
        }();
      }
    }
    final key = UniqueKey();
    setState(() {
      _flyingEmojis.add(
        _FlyingEmojiEntry(
          key: key,
          emoji: emoji,
          offset: Random().nextDouble() * 80 - 40, // ±40 px horizontal jitter
          onDone: (k) {
            if (mounted) {
              setState(() => _flyingEmojis.removeWhere((e) => e.key == k));
            }
          },
        ),
      );
    });
  }

  @override
  void dispose() {
    _musicGen++; // cancel any in-flight iTunes fetch
    _progressController?.dispose();
    _videoController?.dispose();
    _musicPlayer?.stop();
    _musicPlayer?.dispose();
    _replyController.dispose();
    _replyFocus.dispose();
    super.dispose();
  }

  Future<void> _sendReply() async {
    final text = _replyController.text.trim();
    if (text.isEmpty || _isSendingReply) return;
    final ownerId = (_currentStory['user_id'] ?? _currentStory['userId'] ?? '')
        .toString();
    if (ownerId.isEmpty) return;

    setState(() => _isSendingReply = true);
    _replyFocus.unfocus();
    try {
      // Pass the story owner's name/avatar so the new conversation shows the
      // real person immediately (not a "User <id>" placeholder).
      final o = _ownerInfo();
      await ChatService.instance.sendMessage(
        receiverId: ownerId,
        content: text,
        recipientName: o.name,
        recipientAvatar: o.avatar,
        storyReplyMedia: o.media,
      );
      _replyController.clear();
      HapticFeedback.lightImpact();
      if (mounted) {
        final who = o.name.isNotEmpty ? o.name.split(' ').first : 'them';
        NeonToast.success(context, 'Reply sent to $who');
      }
    } catch (e) {
      if (mounted) NeonToast.error(context, "Couldn't send: $e");
    } finally {
      if (mounted) setState(() => _isSendingReply = false);
    }
  }

  // ── Build ───────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    return Scaffold(
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset: false,
      body: Stack(
        children: [
          // 1. Media content
          GestureDetector(
            onTapDown: (d) {
              FeedbackFx.play(Fx.swipe);
              if (d.localPosition.dx < size.width / 2) {
                _prevStory();
              } else {
                _nextStory();
              }
            },
            child: _buildMedia(),
          ),

          // 2. Gradient overlays (top + bottom vignette)
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.6),
                      Colors.transparent,
                      Colors.transparent,
                      Colors.black.withValues(alpha: 0.85),
                    ],
                    stops: const [0.0, 0.2, 0.6, 1.0],
                  ),
                ),
              ),
            ),
          ),

          // 3. Progress bars
          Positioned(
            top: MediaQuery.of(context).padding.top + 6,
            left: 12,
            right: 12,
            child: Row(
              children: List.generate(widget.stories.length, (i) {
                return Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: _StoryProgressBar(
                      controller: i == _currentIndex
                          ? _progressController
                          : null,
                      isCompleted: i < _currentIndex,
                    ),
                  ),
                );
              }),
            ),
          ),

          // 4. Header (avatar + username + close)
          Positioned(
            top: MediaQuery.of(context).padding.top + 20,
            left: 12,
            right: 12,
            child: _buildHeader(),
          ),

          // 5. Flying emoji animations
          ..._flyingEmojis.map((e) => e.buildWidget(size)),

          // 5b. Music badge — sit clearly ABOVE the emoji-react bottom bar
          // (nav-bar inset + bottom-bar height) so the audio name isn't hidden
          // behind the reaction emojis.
          if (_currentMusicTitle.isNotEmpty)
            Positioned(
              bottom: MediaQuery.of(context).padding.bottom + 160,
              left: 0,
              right: 0,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(30),
                    border: Border.all(
                      color: const Color(0xFFFF007F).withValues(alpha: 0.5),
                      width: 1,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.music_note_rounded,
                        color: Color(0xFFFF007F),
                        size: 14,
                      ),
                      const SizedBox(width: 6),
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: size.width * 0.55,
                        ),
                        child: Text(
                          _currentMusicTitle,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

          // 6. Bottom bar (emoji reacts + reply) — float above keyboard
          Positioned(
            bottom:
                MediaQuery.of(context).viewInsets.bottom +
                MediaQuery.of(context).padding.bottom +
                10,
            left: 0,
            right: 0,
            child: _buildBottomBar(),
          ),
        ],
      ),
    );
  }

  // ── Widgets ─────────────────────────────────────────────────────────────────

  Widget _buildMedia() {
    if (_isCurrentVideo) {
      if (_videoController != null && _videoController!.value.isInitialized) {
        // contain = show the whole video without cropping or stretching.
        return ColoredBox(
          color: Colors.black,
          child: Center(
            child: AspectRatio(
              aspectRatio: _videoController!.value.aspectRatio,
              child: VideoPlayer(_videoController!),
            ),
          ),
        );
      }
      // While the video loads, show its still frame instead of a black screen.
      final thumb = (_currentStory['thumbnail_url'] ?? '').toString();
      return SizedBox.expand(
        child: ColoredBox(
          color: Colors.black,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (thumb.startsWith('http'))
                CachedNetworkImage(
                  imageUrl: thumb,
                  fit: BoxFit.contain,
                  errorWidget: (_, __, ___) => const SizedBox.shrink(),
                ),
              const Center(
                child: CircularProgressIndicator(color: Color(0xFFFF007F)),
              ),
            ],
          ),
        ),
      );
    }

    // Photo story
    if (_currentUrl.isEmpty) {
      return const SizedBox.expand(
        child: ColoredBox(
          color: Colors.black12,
          child: Center(
            child: Icon(
              Icons.image_not_supported,
              color: Colors.white38,
              size: 64,
            ),
          ),
        ),
      );
    }

    return ColoredBox(
      color: Colors.black,
      child: SizedBox.expand(
        child: CachedNetworkImage(
          imageUrl: _currentUrl,
          fit: BoxFit.contain, // show the whole photo — no crop, no stretch
          memCacheWidth: 800, // Task 5: Global memory strategy
          placeholder: (p1_0, p1_1) => const ColoredBox(
            color: Colors.black,
            child: Center(
              child: CircularProgressIndicator(color: Color(0xFFFF007F)),
            ),
          ),
          errorWidget: (p2_0, p2_1, p2_2) => const ColoredBox(
            color: Colors.black12,
            child: Center(
              child: Icon(Icons.broken_image, color: Colors.white54, size: 52),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    final story = _currentStory;
    final avatarUrl =
        (story['author_avatar'] ??
                story['user_avatar'] ??
                story['avatar_url'] ??
                story['user_image'] ??
                '')
            .toString();
    // Prefer the story owner's display name over the @username handle.
    final displayName =
        (story['user_name'] ??
                story['name'] ??
                story['full_name'] ??
                story['author_name'] ??
                widget.username)
            .toString();

    return Row(
      children: [
        // Back button
        GestureDetector(
          onTap: () => Navigator.pop(context, _didDelete),
          child: Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.35),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.arrow_back_ios_new,
              color: Colors.white,
              size: 18,
            ),
          ),
        ),
        const SizedBox(width: 10),

        // Avatar + name: tap to open the owner's profile.
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _openOwnerProfile,
            child: Row(
              children: [
                // Avatar with neon ring
                if (avatarUrl.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.all(2),
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        colors: [Color(0xFFFF007F), Color(0xFF00E5FF)],
                      ),
                    ),
                    child: ClipOval(
                      child: CachedNetworkImage(
                        imageUrl: avatarUrl,
                        width: 34,
                        height: 34,
                        fit: BoxFit.cover,
                        memCacheWidth: 200,
                        errorWidget: (p3_0, p3_1, p3_2) => Container(
                          width: 34,
                          height: 34,
                          color: Colors.grey.shade800,
                          child: const Icon(
                            Icons.person,
                            color: Colors.white54,
                            size: 20,
                          ),
                        ),
                      ),
                    ),
                  ),

                const SizedBox(width: 8),

                // Username + story count
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        displayName,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                          shadows: [
                            Shadow(color: Colors.black87, blurRadius: 6),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (widget.stories.length > 1)
                        Text(
                          '${_currentIndex + 1} of ${widget.stories.length}',
                          style: const TextStyle(
                            color: Colors.white60,
                            fontSize: 11,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        // Delete button — only on your own story
        if (_isOwnStory)
          GestureDetector(
            onTap: _confirmDeleteStory,
            child: Container(
              margin: const EdgeInsets.only(left: 4),
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.35),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.delete_outline_rounded,
                color: Colors.white,
                size: 20,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildBottomBar() {
    // Your own story: show a viewers bar (who saw / reacted) instead of reply.
    if (_isOwnStory) return _buildOwnerViewersBar();
    const emojis = ['❤️', '😍', '🔥', '😂', '😮', '😢', '👏'];
    final mine = _myReaction;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // ── Quick reactions: frosted pill, my pick highlighted ──
        Padding(
          padding: const EdgeInsets.only(bottom: 12, left: 12, right: 12),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(32),
            child: BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(32),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.12),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: emojis.map((emoji) {
                    final picked = emoji == mine;
                    return GestureDetector(
                      onTap: () => _onEmojiTap(emoji),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        curve: Curves.easeOutBack,
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        padding: const EdgeInsets.all(7),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: picked
                              ? const LinearGradient(
                                  colors: [
                                    Color(0xFFFF007F),
                                    Color(0xFF8B5CF6),
                                  ],
                                )
                              : null,
                          boxShadow: picked
                              ? [
                                  BoxShadow(
                                    color: const Color(0xFFFF007F)
                                        .withValues(alpha: 0.5),
                                    blurRadius: 12,
                                  ),
                                ]
                              : null,
                        ),
                        child: AnimatedScale(
                          scale: picked ? 1.18 : 1.0,
                          duration: const Duration(milliseconds: 220),
                          curve: Curves.easeOutBack,
                          child: Text(
                            emoji,
                            style: const TextStyle(fontSize: 25),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
          ),
        ),

        // ── Reply field ──
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(30),
            child: BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
              child: Container(
                height: 50,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(30),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.28),
                    width: 1.2,
                  ),
                ),
                child: Row(
                  children: [
                    const SizedBox(width: 20),
                    Expanded(
                      child: TextField(
                        controller: _replyController,
                        focusNode: _replyFocus,
                        style: const TextStyle(color: Colors.white),
                        cursorColor: const Color(0xFFFF007F),
                        decoration: InputDecoration(
                          hintText: _ownerInfo().name.isNotEmpty
                              ? 'Reply to ${_ownerInfo().name.split(' ').first}...'
                              : 'Send a reply...',
                          hintStyle: const TextStyle(color: Colors.white60),
                          border: InputBorder.none,
                          isDense: true,
                        ),
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _sendReply(),
                      ),
                    ),
                    GestureDetector(
                      onTap: _sendReply,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: Container(
                          height: 38,
                          width: 38,
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: LinearGradient(
                              colors: [Color(0xFFFF007F), Color(0xFF8B5CF6)],
                            ),
                          ),
                          child: _isSendingReply
                              ? const Padding(
                                  padding: EdgeInsets.all(10),
                                  child: CircularProgressIndicator(
                                    color: Colors.white,
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(
                                  Icons.send_rounded,
                                  color: Colors.white,
                                  size: 18,
                                ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════════
//  _StoryProgressBar  –  animated gradient progress indicator per story segment
// ═══════════════════════════════════════════════════════════════════════════════

class _StoryProgressBar extends StatelessWidget {
  final AnimationController? controller;
  final bool isCompleted;

  const _StoryProgressBar({this.controller, required this.isCompleted});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: SizedBox(
        height: 3,
        child: Stack(
          children: [
            // Background track
            Container(color: Colors.white24),
            // Filled portion
            if (isCompleted)
              Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [Color(0xFFFF007F), Color(0xFF00E5FF)],
                  ),
                ),
              )
            else if (controller != null)
              AnimatedBuilder(
                animation: controller!,
                builder: (p4_0, p4_1) => FractionallySizedBox(
                  widthFactor: controller!.value,
                  alignment: Alignment.centerLeft,
                  child: Container(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        colors: [Color(0xFFFF007F), Color(0xFF00E5FF)],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════════
//  _FlyingEmojiEntry  –  data holder for a single flying emoji instance
// ═══════════════════════════════════════════════════════════════════════════════

class _FlyingEmojiEntry {
  final Key key;
  final String emoji;
  final double offset; // horizontal jitter
  final void Function(Key) onDone;

  const _FlyingEmojiEntry({
    required this.key,
    required this.emoji,
    required this.offset,
    required this.onDone,
  });

  Widget buildWidget(Size screenSize) {
    return _FlyingEmojiWidget(
      key: key,
      emoji: emoji,
      startX: screenSize.width / 2 + offset,
      onDone: onDone,
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════════
//  _FlyingEmojiWidget  –  animated emoji that flies upward and fades out
// ═══════════════════════════════════════════════════════════════════════════════

class _FlyingEmojiWidget extends StatefulWidget {
  final String emoji;
  final double startX;
  final void Function(Key) onDone;

  const _FlyingEmojiWidget({
    super.key,
    required this.emoji,
    required this.startX,
    required this.onDone,
  });

  @override
  State<_FlyingEmojiWidget> createState() => _FlyingEmojiWidgetState();
}

class _FlyingEmojiWidgetState extends State<_FlyingEmojiWidget>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _translateY;
  late final Animation<double> _opacity;
  late final Animation<double> _scale;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );

    _translateY = Tween(
      begin: 0.0,
      end: -200.0,
    ).animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeOut));
    _opacity = Tween(begin: 1.0, end: 0.0).animate(
      CurvedAnimation(
        parent: _ctrl,
        curve: const Interval(0.5, 1.0, curve: Curves.easeIn),
      ),
    );
    _scale = Tween(begin: 0.4, end: 1.2).animate(
      CurvedAnimation(
        parent: _ctrl,
        curve: const Interval(0.0, 0.3, curve: Curves.elasticOut),
      ),
    );

    _ctrl.forward().then((_) {
      if (widget.key != null) widget.onDone(widget.key!);
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Positioned(
      bottom: 100,
      left: widget.startX - 20,
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (_, child) => Transform.translate(
          offset: Offset(0, _translateY.value),
          child: Opacity(
            opacity: _opacity.value,
            child: Transform.scale(scale: _scale.value, child: child),
          ),
        ),
        child: Text(
          widget.emoji,
          style: const TextStyle(
            fontSize: 38,
            shadows: [Shadow(color: Colors.black54, blurRadius: 4)],
          ),
        ),
      ),
    );
  }
}

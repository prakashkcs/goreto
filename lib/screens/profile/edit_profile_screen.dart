import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:geolocator/geolocator.dart';
import 'package:geocoding/geocoding.dart';
import 'package:love_vibe_pro/models/user_profile.dart';
import 'package:love_vibe_pro/services/profile_service.dart';
import 'package:love_vibe_pro/services/api_service.dart';
import 'package:love_vibe_pro/widgets/neon_toast.dart';
import 'package:love_vibe_pro/widgets/creator_ui.dart';
import 'package:love_vibe_pro/widgets/default_avatar.dart';
import 'package:love_vibe_pro/services/place_name.dart';
import 'package:love_vibe_pro/config/app_env.dart';

/// Full screen profile editor
class EditProfileScreen extends StatefulWidget {
  final UserProfile currentProfile;
  final Function(UserProfile) onSave;

  const EditProfileScreen({
    super.key,
    required this.currentProfile,
    required this.onSave,
  });

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  late TextEditingController _nameCtrl;
  late TextEditingController _usernameCtrl;
  late TextEditingController _bioCtrl;
  late TextEditingController _locationCtrl;

  // Socials
  late TextEditingController _fbCtrl;
  late TextEditingController _igCtrl;
  late TextEditingController _ytCtrl;
  late TextEditingController _xCtrl;

  static const _kFbBase = 'facebook.com/';
  static const _kIgBase = 'instagram.com/';
  static const _kYtBase = 'youtube.com/@';
  static const _kXBase  = 'x.com/';

  /// Strips any URL prefix and returns just the username/handle.
  static String _stripSocialUrl(String? raw, String base) {
    if (raw == null || raw.trim().isEmpty) return '';
    String s = raw.trim();
    for (final prefix in ['https://www.$base', 'https://$base', 'http://www.$base', 'http://$base', 'www.$base', base]) {
      if (s.toLowerCase().startsWith(prefix.toLowerCase())) {
        return s.substring(prefix.length).replaceAll('/', '').trim();
      }
    }
    // Already a plain username — no dots suggesting a domain
    if (!s.contains('/') && !s.contains('.')) return s;
    // Fallback: last path segment that isn't a domain
    return s.split('/').lastWhere((p) => p.isNotEmpty, orElse: () => s);
  }

  // Match Profile Extensions
  late TextEditingController _ageCtrl;

  // Live username check (same API as Settings > Username).
  Timer? _unameDebounce;
  String _unameState = ''; // '', checking, ok, taken, invalid, same
  String get _origUsername => (widget.currentProfile.username ?? '').trim().toLowerCase();

  void _onUsernameChanged(String v) {
    _unameDebounce?.cancel();
    final u = v.trim().toLowerCase().replaceFirst(RegExp(r'^@'), '');
    if (u.isEmpty) {
      setState(() => _unameState = '');
      return;
    }
    if (u == _origUsername) {
      setState(() => _unameState = 'same');
      return;
    }
    if (!RegExp(r'^[a-z0-9_]{3,30}$').hasMatch(u)) {
      setState(() => _unameState = 'invalid');
      return;
    }
    setState(() => _unameState = 'checking');
    _unameDebounce = Timer(const Duration(milliseconds: 550), () async {
      final res = await ApiService().postUsername({'action': 'check', 'username': u});
      if (!mounted || _usernameCtrl.text.trim().toLowerCase().replaceFirst(RegExp(r'^@'), '') != u) return;
      setState(() => _unameState = res['available'] == true ? 'ok' : 'taken');
    });
  }

  Widget _usernameStatus() {
    late final IconData icon;
    late final Color color;
    late final String text;
    switch (_unameState) {
      case 'checking':
        icon = Icons.more_horiz_rounded;
        color = Colors.white54;
        text = 'Checking…';
        break;
      case 'ok':
        icon = Icons.check_circle_rounded;
        color = const Color(0xFF22C55E);
        text = 'Available';
        break;
      case 'taken':
        icon = Icons.cancel_rounded;
        color = const Color(0xFFFF3B5C);
        text = 'Already taken';
        break;
      case 'invalid':
        icon = Icons.info_rounded;
        color = const Color(0xFFF59E0B);
        text = '3–30 letters, numbers or _ only';
        break;
      case 'same':
        icon = Icons.person_rounded;
        color = Colors.white54;
        text = 'This is your username';
        break;
      default:
        return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 6, left: 4),
      child: Row(
        children: [
          Icon(icon, color: color, size: 14),
          const SizedBox(width: 5),
          Text(text, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }

  /// Date of birth (saved to the profile; the server keeps it 18+).
  DateTime? _dob;
  DateTime? _dobLoaded;
  late TextEditingController _incomeCtrl;
  String _gender = 'male';
  bool _isMatchVisible = true;
  bool _fetchingLocation = false;

  final Set<String> _selectedLookingFor = {};
  final Set<String> _selectedInterests = {};
  final Set<String> _selectedQualities = {};
  final List<File?> _bankStatements = [null, null, null];
  String _incomeStatus = 'none';

  static const _kDefaultInterests = [
    'Music 🎵',
    'Travel ✈️',
    'Art 🎨',
    'Gaming 🎮',
    'Fitness 💪',
    'Movies 🎬',
    'Cooking 🍳',
    'Photography 📸',
    'Books 📚',
    'Dance 💃',
    'Nature 🌿',
    'Tech 💻',
    'Fashion 👗',
    'Sports ⚽',
    'Yoga 🧘',
  ];
  static const _kDefaultQualities = [
    'Caring 💝',
    'Funny 😄',
    'Ambitious 🚀',
    'Creative 🎨',
    'Honest 🤝',
    'Adventurous 🏔️',
    'Intellectual 🧠',
    'Kind 😇',
    'Loyal 🛡️',
    'Optimistic ☀️',
    'Confident 💎',
    'Humble 🙏',
    'Passionate 🔥',
    'Romantic 🌹',
    'Spontaneous ⚡',
  ];
  static const _kLookingForOptions = [
    'Serious Relationship 💍',
    'Casual Dating 🌙',
    'Friendship 🤝',
    'Travel Partner ✈️',
    'Study Buddy 📚',
    'Gym Partner 💪',
    'Adventure Buddy 🏔️',
    'Creative Collab 🎨',
    'Gaming Partner 🎮',
    'Coffee Dates ☕',
    'Movie Nights 🎬',
    'Deep Talks 🧠',
  ];

  File? _newProfilePic;
  File? _coverFile;
  String _coverUrl = '';
  bool _isSaving = false;
  final ImagePicker _picker = ImagePicker();

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.currentProfile.name);
    _usernameCtrl = TextEditingController(text: widget.currentProfile.username);
    _bioCtrl = TextEditingController(text: widget.currentProfile.bio);
    _locationCtrl = TextEditingController(text: widget.currentProfile.location);

    final links = widget.currentProfile.socialLinks;
    _fbCtrl = TextEditingController(text: _stripSocialUrl(links['facebook'], _kFbBase));
    _igCtrl = TextEditingController(text: _stripSocialUrl(links['instagram'], _kIgBase));
    _ytCtrl = TextEditingController(text: _stripSocialUrl(links['youtube'], _kYtBase));
    _xCtrl  = TextEditingController(text: _stripSocialUrl(links['x'], _kXBase));

    _coverUrl = widget.currentProfile.cover.isNotEmpty
        ? widget.currentProfile.cover
        : widget.currentProfile.coverPicUrl;

    // Normalize cover URL if it's a relative path
    if (_coverUrl.isNotEmpty && !_coverUrl.startsWith('http')) {
      AppEnv.getBaseUrlAsync().then((baseUrl) {
        if (mounted) {
          final root = baseUrl.replaceAll('/api/v1', '');
          setState(() {
            _coverUrl = _coverUrl.startsWith('/')
                ? '$root$_coverUrl'
                : '$root/$_coverUrl';
          });
        }
      });
    }

    _ageCtrl = TextEditingController();
    _incomeCtrl = TextEditingController();
    _dob = DateTime.tryParse(widget.currentProfile.dob);
    _dobLoaded = _dob;
    if (_dob != null) _ageCtrl.text = '${_ageOf(_dob!)}';

    _loadMatchProfileStatus();
  }

  Future<void> _loadMatchProfileStatus() async {
    try {
      final data = await ApiService().getMyMatchProfile();
      if (mounted) {
        if (data['profile'] != null) {
          final p = data['profile'];
          if (_dob == null) _ageCtrl.text = (p['age'] ?? '').toString();
          _incomeCtrl.text = (p['income'] ?? '').toString();
          _gender = p['gender'] ?? 'male';
          _incomeStatus = p['income_status'] ?? 'none';
          _isMatchVisible = (p['is_visible']?.toString() ?? '1') != '0';

          if (p['looking_for'] != null) {
            final val = p['looking_for'];
            if (val is List) {
              _selectedLookingFor.addAll(
                val.map((e) => e.toString().trim()).where((e) => e.isNotEmpty),
              );
            } else if (val is String && val.isNotEmpty) {
              _selectedLookingFor.addAll(
                val.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty),
              );
            }
          }
          if (p['interests'] != null) {
            final val = p['interests'];
            if (val is List) {
              _selectedInterests.addAll(
                val.map((e) => e.toString().trim()).where((e) => e.isNotEmpty),
              );
            } else if (val is String && val.isNotEmpty) {
              _selectedInterests.addAll(
                val.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty),
              );
            }
          }
          if (p['qualities'] != null) {
            final val = p['qualities'];
            if (val is List) {
              _selectedQualities.addAll(
                val.map((e) => e.toString().trim()).where((e) => e.isNotEmpty),
              );
            } else if (val is String && val.isNotEmpty) {
              _selectedQualities.addAll(
                val.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty),
              );
            }
          }
        }
        setState(() {});
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _usernameCtrl.dispose();
    _bioCtrl.dispose();
    _locationCtrl.dispose();
    _fbCtrl.dispose();
    _igCtrl.dispose();
    _ytCtrl.dispose();
    _xCtrl.dispose();
    _ageCtrl.dispose();
    _unameDebounce?.cancel();
    _incomeCtrl.dispose();
    super.dispose();
  }

  Future<void> _autoFetchLocation() async {
    setState(() => _fetchingLocation = true);
    try {
      LocationPermission perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        if (mounted) setState(() => _fetchingLocation = false);
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
      );
      final placemarks = await placemarkFromCoordinates(
        pos.latitude,
        pos.longitude,
      );
      if (placemarks.isNotEmpty && mounted) {
        final loc = placeLabel(placemarks);
        setState(() {
          _locationCtrl.text = loc;
        });
        NeonToast.success(context, 'Location detected: $loc');
      }
    } catch (e) {
      if (mounted) NeonToast.error(context, 'Location detection failed: $e');
    }
    if (mounted) setState(() => _fetchingLocation = false);
  }

  Future<void> _pickBankStatement(int index) async {
    final f = await _picker.pickImage(
      source: ImageSource.gallery,
      imageQuality: 85,
    );
    if (f != null && mounted) {
      setState(() => _bankStatements[index] = File(f.path));
    }
  }

  Future<void> _cancelIncomeReview() async {
    final userId = await ApiService().getCurrentUserId();
    if (userId.isEmpty) return;

    NeonToast.show(context, 'Cancelling review...', type: NeonToastType.info);

    await ApiService().cancelIncomeReview(userId: userId);

    if (mounted) {
      setState(() {
        _incomeStatus = 'none';
        _bankStatements.fillRange(0, 3, null);
      });
      NeonToast.success(
        context,
        'Income review cancelled. You can now edit and resubmit.',
      );
    }
  }

  Future<void> _pickImage(bool isCover, ImageSource source) async {
    final pickedFile = await _picker.pickImage(source: source, imageQuality: 90);
    if (pickedFile == null) return;

    final croppedFile = await ImageCropper().cropImage(
      sourcePath: pickedFile.path,
      aspectRatio: isCover
          ? const CropAspectRatio(ratioX: 16, ratioY: 9) // matches cover banner
          : const CropAspectRatio(ratioX: 1, ratioY: 1), // matches round avatar
      compressQuality: 85,
      uiSettings: [
        AndroidUiSettings(
          toolbarTitle: isCover ? 'Crop Cover Photo' : 'Crop Profile Photo',
          toolbarColor: const Color(0xFF0D0B14),
          toolbarWidgetColor: Colors.white,
          backgroundColor: const Color(0xFF0D0B14),
          activeControlsWidgetColor: const Color(0xFFFF007F),
          lockAspectRatio: true,
          // Hide uCrop's bottom bar — it overlaps the Android nav bar.
          hideBottomControls: true,
        ),
        IOSUiSettings(
          title: isCover ? 'Crop Cover Photo' : 'Crop Profile Photo',
          aspectRatioLockEnabled: true,
          resetAspectRatioEnabled: false,
          aspectRatioPickerButtonHidden: true,
        ),
      ],
    );
    if (croppedFile == null) return;

    setState(() {
      if (isCover) {
        _coverFile = File(croppedFile.path);
      } else {
        _newProfilePic = File(croppedFile.path);
      }
    });
  }

  Future<void> _showImageSourcePicker(bool isCover) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1E1E1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (context) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.photo_library, color: Colors.white),
                title: const Text(
                  'Choose from Gallery',
                  style: TextStyle(color: Colors.white),
                ),
                onTap: () {
                  Navigator.of(context).pop();
                  _pickImage(isCover, ImageSource.gallery);
                },
              ),
              ListTile(
                leading: const Icon(Icons.photo_camera, color: Colors.white),
                title: const Text(
                  'Take Photo',
                  style: TextStyle(color: Colors.white),
                ),
                onTap: () {
                  Navigator.of(context).pop();
                  _pickImage(isCover, ImageSource.camera);
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _save() async {
    if (_isSaving) return;
    if (_unameState == 'taken' || _unameState == 'invalid') {
      NeonToast.error(context, _unameState == 'taken' ? 'That username is already taken' : 'Username: 3–30 letters, numbers or _ only');
      return;
    }

    // Validate match profile selections only if user has started selecting items
    bool matchProfileValid = true;
    if (_selectedLookingFor.isNotEmpty &&
        (_selectedLookingFor.length < 3 || _selectedLookingFor.length > 5)) {
      NeonToast.error(context, 'Please select 3 to 5 items for "Looking For".');
      matchProfileValid = false;
    }
    if (_selectedInterests.isNotEmpty &&
        (_selectedInterests.length < 3 || _selectedInterests.length > 5)) {
      NeonToast.error(context, 'Please select 3 to 5 items for "Interests".');
      matchProfileValid = false;
    }
    if (_selectedQualities.isNotEmpty &&
        (_selectedQualities.length < 3 || _selectedQualities.length > 5)) {
      NeonToast.error(context, 'Please select 3 to 5 items for "Qualities".');
      matchProfileValid = false;
    }

    setState(() => _isSaving = true);
    try {
      final service = ProfileService.instance;
      String? pUrl;
      String? cUrl;

      if (_newProfilePic != null) {
        pUrl = await service.uploadAvatar(_newProfilePic!);
        if (pUrl != null && pUrl.isNotEmpty) {
          setState(() => _newProfilePic = null);
          final cached = await service.getCachedProfile();
          if (cached != null) {
            await service.cacheProfile(
              cached.copyWith(avatar: pUrl, profilePicUrl: pUrl),
            );
          }
        }
      }

      if (_coverFile != null) {
        cUrl = await service.uploadCover(_coverFile!);
        if (cUrl != null && cUrl.isNotEmpty) {
          setState(() {
            _coverUrl = cUrl!;
            _coverFile = null;
          });
          final cached = await service.getCachedProfile();
          if (cached != null) {
            await service.cacheProfile(
              cached.copyWith(cover: cUrl, coverPicUrl: cUrl),
            );
          }
        }
      }

      // Accepts "ram", "@ram" or a pasted link; always saves a clean URL.
      String buildUrl(String input, String base) {
        var u = _stripSocialUrl(input, base).trim();
        u = u.replaceAll(RegExp(r'\s+'), '').replaceFirst(RegExp(r'^@+'), '');
        u = u.replaceAll(RegExp(r'/+$'), '');
        return u.isEmpty ? '' : 'https://$base$u';
      }
      final socialLinks = {
        'facebook':  buildUrl(_fbCtrl.text, _kFbBase),
        'instagram': buildUrl(_igCtrl.text, _kIgBase),
        'youtube':   buildUrl(_ytCtrl.text, _kYtBase),
        'x':         buildUrl(_xCtrl.text,  _kXBase),
      };
      // Empty values are sent too, so clearing a field removes the link.

      await service.updateProfile(
        name: _nameCtrl.text.trim(),
        username: _usernameCtrl.text.trim(),
        bio: _bioCtrl.text.trim(),
        location: _locationCtrl.text.trim(),
        avatar: pUrl,
        cover: cUrl,
        socialLinks: socialLinks,
      );

      // Refresh latest backend profile
      final updated = await service.getMyProfile(forceRefresh: true);

      // Date of birth (only when changed). The server refuses under 18.
      if (_dob != null && _dob != _dobLoaded) {
        final d = _dob!;
        final res = await ApiService().updateProfileFields({
          'date_of_birth':
              '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}',
        });
        final failed = res['status'] == 'error' || res['success'] == false;
        if (failed && mounted) {
          NeonToast.error(context, (res['message'] ?? 'Could not save date of birth').toString());
        } else {
          _dobLoaded = _dob;
        }
      }

      // Update match profile silently (only if selections are valid)
      if (matchProfileValid) {
        try {
          await ApiService().saveMatchProfile(
            interests: _selectedInterests.toList(),
            qualities: _selectedQualities.toList(),
            lookingFor: _selectedLookingFor.toList(),
            age: _ageCtrl.text.trim(),
            location: _locationCtrl.text.trim(),
            bio: _bioCtrl.text.trim(),
            gender: _gender,
            income: _incomeCtrl.text.trim(),
            isVisible: _isMatchVisible,
            incomeProofs: _bankStatements,
          );
        } catch (e) {}
      }

      if (mounted) {
        widget.onSave(updated);
        Navigator.pop(context, true);
        NeonToast.success(context, 'Profile updated successfully!');
      }
    } catch (e) {
      if (mounted) NeonToast.error(context, 'Error saving profile: $e');
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentAvatarUrl = widget.currentProfile.avatar.isNotEmpty
        ? widget.currentProfile.avatar
        : widget.currentProfile.profilePicUrl;

    return CreatorPage(
      title: 'Edit profile',
      subtitle: 'How people see you on Goreto',
      glow: CreatorColors.pink,
      action: GestureDetector(
        onTap: _isSaving ? null : _save,
        child: Container(
          width: 38,
          height: 38,
          decoration: const BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(colors: [CreatorColors.pink, CreatorColors.purple]),
          ),
          child: _isSaving
              ? const Padding(
                  padding: EdgeInsets.all(10),
                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                )
              : const Icon(Icons.check_rounded, color: Colors.white, size: 20),
        ),
      ),
      bottom: Container(
        padding: EdgeInsets.fromLTRB(16, 10, 16, 10 + MediaQuery.of(context).padding.bottom),
        decoration: BoxDecoration(
          color: CreatorColors.bg,
          border: Border(top: BorderSide(color: Colors.white.withValues(alpha: 0.06))),
        ),
        child: GradientButton(
          label: 'Save changes',
          icon: Icons.check_rounded,
          loading: _isSaving,
          onTap: _save,
        ),
      ),
      children: [
        // ── Cover + photo ──
        LayoutBuilder(builder: (context, c) {
          final coverH = c.maxWidth * 9 / 16;
          return SizedBox(
            height: coverH + 56,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                GestureDetector(
                  onTap: () => _showImageSourcePicker(true),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(22),
                    child: SizedBox(
                      height: coverH,
                      width: double.infinity,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          const DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [Color(0xFF2A1640), Color(0xFF0F1A2E)],
                              ),
                            ),
                          ),
                          if (_coverFile != null)
                            Image.file(_coverFile!, fit: BoxFit.cover)
                          else if (_coverUrl.isNotEmpty)
                            CachedNetworkImage(
                              imageUrl: _coverUrl,
                              fit: BoxFit.cover,
                              errorWidget: (_, __, ___) => const SizedBox.shrink(),
                            )
                          else
                            Center(
                              child: Icon(Icons.panorama_rounded,
                                  color: Colors.white.withValues(alpha: 0.25), size: 48),
                            ),
                          const DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                stops: [0.5, 1.0],
                                colors: [Colors.transparent, Color(0xAA000000)],
                              ),
                            ),
                          ),
                          Positioned(
                            top: 10,
                            right: 10,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(12),
                                color: Colors.black.withValues(alpha: 0.5),
                                border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.photo_camera_rounded, color: Colors.white, size: 14),
                                  SizedBox(width: 5),
                                  Text('Change cover',
                                      style: TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700)),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: coverH - 52,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: GestureDetector(
                      onTap: () => _showImageSourcePicker(false),
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: const SweepGradient(colors: [
                                CreatorColors.pink,
                                CreatorColors.purple,
                                Color(0xFF00E5FF),
                                CreatorColors.pink,
                              ]),
                              boxShadow: [
                                BoxShadow(color: CreatorColors.pink.withValues(alpha: 0.4), blurRadius: 18),
                              ],
                            ),
                            child: Container(
                              padding: const EdgeInsets.all(3),
                              decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.black),
                              child: ClipOval(
                                child: SizedBox(
                                  width: 96,
                                  height: 96,
                                  child: _newProfilePic != null
                                      ? Image.file(_newProfilePic!, fit: BoxFit.cover)
                                      : (currentAvatarUrl.isNotEmpty && !currentAvatarUrl.startsWith('http')
                                          ? Image.file(File(currentAvatarUrl), fit: BoxFit.cover)
                                          : ProfileAvatar(
                                              url: currentAvatarUrl,
                                              size: 96,
                                              gender: widget.currentProfile.gender,
                                            )),
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            right: 2,
                            bottom: 2,
                            child: Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: const LinearGradient(colors: [CreatorColors.pink, CreatorColors.purple]),
                                border: Border.all(color: Colors.black, width: 3),
                              ),
                              child: const Icon(Icons.photo_camera_rounded, color: Colors.white, size: 15),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        }),

        // ── Basics ──
        const CreatorLabel('Basics', icon: Icons.person_outline_rounded, color: CreatorColors.pink),
        GlassCard(
          child: Column(
            children: [
              _buildTextField('Name', _nameCtrl, icon: Icons.badge_outlined),
              const SizedBox(height: 14),
              NeonField(
                label: 'Username',
                controller: _usernameCtrl,
                icon: Icons.alternate_email_rounded,
                maxLength: 30,
                onChanged: _onUsernameChanged,
              ),
              _usernameStatus(),
              const SizedBox(height: 14),
              _buildTextField('Bio', _bioCtrl, maxLines: 3, icon: Icons.edit_note_rounded),
            ],
          ),
        ),

        // ── Location ──
        const CreatorLabel('Location', icon: Icons.location_on_outlined, color: CreatorColors.cyan),
        GlassCard(
          child: Column(
            children: [
              _buildTextField('Location', _locationCtrl, icon: Icons.location_on_rounded, readOnly: true),
              const SizedBox(height: 12),
              GestureDetector(
                onTap: _fetchingLocation ? null : _autoFetchLocation,
                child: Container(
                  height: 44,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    color: CreatorColors.cyan.withValues(alpha: 0.10),
                    border: Border.all(color: CreatorColors.cyan.withValues(alpha: 0.45)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (_fetchingLocation)
                        const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2, color: CreatorColors.cyan),
                        )
                      else
                        const Icon(Icons.my_location_rounded, color: CreatorColors.cyan, size: 18),
                      const SizedBox(width: 8),
                      const Text('Detect my location',
                          style: TextStyle(color: CreatorColors.cyan, fontSize: 13.5, fontWeight: FontWeight.w800)),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),

        // ── Match profile ──
        const SizedBox(height: 22),
        GlassCard(child: _buildMatchProfileSection()),

        // ── Social links ──
        const CreatorLabel('Social links', icon: Icons.link_rounded, color: CreatorColors.purple),
        GlassCard(
          child: Column(
            children: [
              _buildSocialField('Facebook', _fbCtrl, Icons.facebook_rounded, _kFbBase),
              const SizedBox(height: 12),
              _buildSocialField('Instagram', _igCtrl, Icons.camera_alt_rounded, _kIgBase),
              const SizedBox(height: 12),
              _buildSocialField('YouTube', _ytCtrl, Icons.smart_display_rounded, _kYtBase),
              const SizedBox(height: 12),
              _buildSocialField('X (Twitter)', _xCtrl, null, _kXBase),
              const SizedBox(height: 8),
              Text('Type your username or paste your profile link.',
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.4), fontSize: 11.5)),
            ],
          ),
        ),
        const SizedBox(height: 12),
      ],
    );
  }

  static int _ageOf(DateTime dob) {
    final now = DateTime.now();
    var a = now.year - dob.year;
    if (now.month < dob.month || (now.month == dob.month && now.day < dob.day)) a--;
    return a;
  }

  Future<void> _pickDob() async {
    final now = DateTime.now();
    final last = DateTime(now.year - 18, now.month, now.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: _dob != null && _dob!.isBefore(last) ? _dob! : last,
      firstDate: DateTime(now.year - 90),
      lastDate: last,
      helpText: 'Your date of birth',
      builder: (ctx, child) => Theme(
        data: Theme.of(ctx).copyWith(
          colorScheme: const ColorScheme.dark(
            primary: CreatorColors.pink,
            onPrimary: Colors.white,
            surface: Color(0xFF17121F),
            onSurface: Colors.white,
          ),
        ),
        child: child!,
      ),
    );
    if (picked != null) {
      setState(() {
        _dob = picked;
        _ageCtrl.text = '${_ageOf(picked)}';
      });
    }
  }

  Widget _buildDobPicker() {
    final d = _dob;
    final label = d == null
        ? 'Add your date of birth'
        : '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    return GestureDetector(
      onTap: _pickDob,
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          color: const Color(0xFF1C1726),
          border: Border.all(color: const Color(0xFFFFB020).withValues(alpha: 0.35)),
        ),
        child: Row(
          children: [
            const Icon(Icons.cake_rounded, color: Color(0xFFFFB020), size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Date of birth',
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 11.5)),
                  const SizedBox(height: 2),
                  Text(label,
                      style: TextStyle(
                          color: d == null ? Colors.white54 : Colors.white,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700)),
                ],
              ),
            ),
            if (d != null)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  color: const Color(0xFFFFB020).withValues(alpha: 0.15),
                ),
                child: Text('${_ageOf(d)} yrs',
                    style: const TextStyle(color: Color(0xFFFFB020), fontSize: 12, fontWeight: FontWeight.w800)),
              ),
            const SizedBox(width: 6),
            const Icon(Icons.edit_calendar_rounded, color: Colors.white38, size: 18),
          ],
        ),
      ),
    );
  }

  Widget _buildMatchProfileSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Align(
          alignment: Alignment.centerLeft,
          child: Text(
            'Match Profile',
            style: TextStyle(
              color: Color(0xFFFF007F),
              fontWeight: FontWeight.bold,
              fontSize: 18,
            ),
          ),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: _isMatchVisible
                  ? const Color(0xFF00E5FF).withValues(alpha: 0.5)
                  : Colors.white12,
              width: 1.5,
            ),
          ),
          child: Row(
            children: [
              Icon(
                _isMatchVisible
                    ? Icons.visibility_rounded
                    : Icons.visibility_off_rounded,
                color:
                    _isMatchVisible ? const Color(0xFF00E5FF) : Colors.white30,
                size: 22,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Share Profile on Match',
                      style: TextStyle(
                        color: _isMatchVisible ? Colors.white : Colors.white54,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _isMatchVisible
                          ? 'Others can discover your profile'
                          : 'Your profile is hidden',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.35),
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              Switch(
                value: _isMatchVisible,
                onChanged: (v) => setState(() => _isMatchVisible = v),
                activeThumbColor: const Color(0xFF00E5FF),
                activeTrackColor: const Color(0xFF00E5FF).withValues(alpha: 0.3),
                inactiveThumbColor: Colors.white30,
                inactiveTrackColor: Colors.white12,
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _buildDobPicker(),
        const SizedBox(height: 16),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Expanded(
                child: GestureDetector(
                  onTap: () => setState(() => _gender = 'male'),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    decoration: BoxDecoration(
                      color: _gender == 'male'
                          ? const Color(0xFF3B82F6).withValues(alpha: 0.8)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      '♂️ Male',
                      style: TextStyle(
                        color:
                            _gender == 'male' ? Colors.white : Colors.white54,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: GestureDetector(
                  onTap: () => setState(() => _gender = 'female'),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    decoration: BoxDecoration(
                      color: _gender == 'female'
                          ? const Color(0xFFFF007F).withValues(alpha: 0.8)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      '♀️ Female',
                      style: TextStyle(
                        color:
                            _gender == 'female' ? Colors.white : Colors.white54,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _buildTextField(
          'Monthly Income (Optional)',
          _incomeCtrl,
          icon: Icons.account_balance_wallet,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        ),
        if (_incomeStatus == 'verified' || _incomeStatus == 'approved')
          const Padding(
            padding: EdgeInsets.only(top: 8, left: 4),
            child: Row(
              children: [
                Icon(Icons.verified, color: Color(0xFF00E5FF), size: 14),
                SizedBox(width: 4),
                Text(
                  'Verified Income (Updating will require re-verification)',
                  style: TextStyle(color: Color(0xFF00E5FF), fontSize: 12),
                ),
              ],
            ),
          )
        else if (_incomeStatus.isNotEmpty && _incomeStatus != 'none')
          Padding(
            padding: const EdgeInsets.only(top: 8, left: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  _incomeStatus == 'pending'
                      ? 'Verification pending...'
                      : 'Needs verification',
                  style: TextStyle(
                    color: _incomeStatus == 'pending'
                        ? const Color(0xFFFFD700)
                        : Colors.white54,
                    fontSize: 12,
                  ),
                ),
                if (_incomeStatus == 'pending')
                  TextButton(
                    onPressed: _cancelIncomeReview,
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text(
                      'Cancel & Edit',
                      style: TextStyle(color: Color(0xFFFF007F), fontSize: 12),
                    ),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 16),
        const Text(
          'Upload 3 months bank statement (Optional)',
          style: TextStyle(color: Colors.white70, fontSize: 13),
        ),
        const SizedBox(height: 8),
        Row(
          children: List.generate(3, (index) {
            return Expanded(
              child: GestureDetector(
                onTap: () => _pickBankStatement(index),
                child: Container(
                  height: 80,
                  margin: EdgeInsets.only(right: index < 2 ? 8 : 0),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.05),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: _bankStatements[index] != null
                          ? const Color(0xFFFF007F)
                          : Colors.white12,
                    ),
                    image: _bankStatements[index] != null
                        ? DecorationImage(
                            image: FileImage(_bankStatements[index]!),
                            fit: BoxFit.cover,
                          )
                        : null,
                  ),
                  child: _bankStatements[index] == null
                      ? const Center(
                          child: Icon(
                            Icons.add_photo_alternate,
                            color: Colors.white30,
                          ),
                        )
                      : null,
                ),
              ),
            );
          }),
        ),
        const SizedBox(height: 24),
        _buildChipSection(
          'Looking For',
          _kLookingForOptions,
          _selectedLookingFor,
          max: 3,
        ),
        _buildChipSection('Interests', _kDefaultInterests, _selectedInterests),
        _buildChipSection('Qualities', _kDefaultQualities, _selectedQualities),
      ],
    );
  }

  Widget _buildChipSection(
    String title,
    List<String> options,
    Set<String> selectedSet, {
    int max = 15,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            color: Color(0xFF00E5FF),
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 10,
          children: options.map((item) {
            final isSelected = selectedSet.contains(item);
            return GestureDetector(
              onTap: () {
                setState(() {
                  if (isSelected) {
                    selectedSet.remove(item);
                  } else {
                    if (selectedSet.length < 5) {
                      selectedSet.add(item);
                    } else {
                      if (mounted) {
                        NeonToast.show(
                          context,
                          'You can only select up to 5 options.',
                          type: NeonToastType.error,
                        );
                      }
                    }
                  }
                });
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: isSelected
                      ? const Color(0xFF00E5FF).withValues(alpha: 0.15)
                      : Colors.white.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: isSelected
                        ? const Color(0xFF00E5FF).withValues(alpha: 0.5)
                        : Colors.white12,
                    width: isSelected ? 1.5 : 1,
                  ),
                ),
                child: Text(
                  item,
                  style: TextStyle(
                    color:
                        isSelected ? const Color(0xFF00E5FF) : Colors.white70,
                    fontSize: 13,
                    fontWeight:
                        isSelected ? FontWeight.w600 : FontWeight.normal,
                  ),
                ),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 24),
      ],
    );
  }

  Widget _buildSocialField(
    String label,
    TextEditingController controller,
    IconData? icon,
    String urlBase,
  ) {
    final color = switch (label.toLowerCase().split(' ').first) {
      'facebook' => const Color(0xFF1877F2),
      'instagram' => const Color(0xFFE4405F),
      'youtube' => const Color(0xFFFF0000),
      _ => Colors.white,
    };
    return NeonField(
      label: label,
      hint: 'username',
      controller: controller,
      prefixText: urlBase,
      prefix: Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
        child: Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9),
            color: color.withValues(alpha: 0.18),
          ),
          alignment: Alignment.center,
          child: icon == null
              ? const Text('𝕏', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900))
              : Icon(icon, color: color, size: 17),
        ),
      ),
    );
  }

  Widget _buildTextField(
    String label,
    TextEditingController controller, {
    int maxLines = 1,
    IconData? icon,
    bool readOnly = false,
    TextInputType? keyboardType,
    List<TextInputFormatter>? inputFormatters,
  }) {
    return NeonField(
      label: label,
      controller: controller,
      icon: icon,
      maxLines: maxLines,
      readOnly: readOnly,
      keyboard: keyboardType ?? (maxLines > 1 ? TextInputType.multiline : TextInputType.text),
      inputFormatters: inputFormatters,
    );
  }

}

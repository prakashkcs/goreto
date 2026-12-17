import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:love_vibe_pro/services/api_service.dart';

enum UploadStatus { idle, uploading, done, failed }

class UploadTask {
  final String mediaType;
  final String? mediaPath;
  final String caption;
  final String? hashtags;
  final String? soundName;
  final int? soundId;
  final bool muteAudio;
  final bool subscriberOnly;
  final String? thumbnailPath;
  final Map<String, String>? fx;
  final int? soundOffsetMs;
  final List<String>? extraClips;
  final String? clipsMeta;
  final String? overlayPath;
  final String? bgStyle;

  UploadTask({
    required this.mediaType,
    this.mediaPath,
    required this.caption,
    this.hashtags,
    this.soundName,
    this.soundId,
    this.muteAudio = false,
    this.subscriberOnly = false,
    this.thumbnailPath,
    this.fx,
    this.soundOffsetMs,
    this.extraClips,
    this.clipsMeta,
    this.overlayPath,
    this.bgStyle,
  });
}

class UploadManager extends ChangeNotifier {
  static final UploadManager instance = UploadManager._();
  UploadManager._();

  UploadStatus _status = UploadStatus.idle;
  UploadStatus get status => _status;

  double _progress = 0;
  double get progress => _progress;

  String? _error;
  String? get error => _error;

  int _resultPostId = 0;
  int get resultPostId => _resultPostId;

  /// The upload shown in the home banner (kept after a failure for Retry).
  UploadTask? _task;
  UploadTask? get task => _task;

  /// Send the last failed upload again.
  void retry() {
    final t = _task;
    if (t != null && _status == UploadStatus.failed) startUpload(t);
  }

  void startUpload(UploadTask task) {
    _task = task;
    _status = UploadStatus.uploading;
    _progress = 0;
    _error = null;
    _resultPostId = 0;
    notifyListeners();
    _doUpload(task);
  }

  Future<void> _doUpload(UploadTask task) async {
    try {
      final api = ApiService();
      Map<String, dynamic>? result;

      String normalizeType(String t) {
        switch (t.toLowerCase()) {
          case 'reel':
            return 'video';
          case 'image':
            return 'photo';
          default:
            return t.toLowerCase();
        }
      }

      final backendType = normalizeType(task.mediaType);

      if (task.mediaType == 'text' ||
          task.mediaPath == null ||
          task.mediaPath!.isEmpty) {
        result = await api.uploadTextPost(
          task.caption,
          backendType,
          hashtags: task.hashtags,
          subscriberOnly: task.subscriberOnly,
          bgStyle: task.bgStyle ?? '0',
          soundId: task.soundId,
          soundName: task.soundName,
        );
      } else {
        result = await api.uploadPost(
          File(task.mediaPath!),
          task.caption,
          backendType,
          hashtags: task.hashtags,
          soundName: task.soundName,
          soundId: task.soundId,
          muteAudio: task.muteAudio,
          subscriberOnly: task.subscriberOnly,
          thumbnailPath: task.thumbnailPath,
          fx: task.fx,
          soundOffsetMs: task.soundOffsetMs,
          extraClips: task.extraClips,
          clipsMeta: task.clipsMeta,
          overlayPath: task.overlayPath,
          onProgress: (sent, total) {
            if (total > 0) {
              _progress = sent / total;
              notifyListeners();
            }
          },
        );
      }

      _resultPostId = _extractPostId(result);
      _status = UploadStatus.done;
      notifyListeners();
      Future.delayed(const Duration(seconds: 4), () {
        if (_status == UploadStatus.done) dismiss();
      });
    } catch (e) {
      _error = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
      _status = UploadStatus.failed;
      notifyListeners();
    }
  }

  void dismiss() {
    _task = null;
    _status = UploadStatus.idle;
    _progress = 0;
    _error = null;
    _resultPostId = 0;
    notifyListeners();
  }

  int _extractPostId(Map<String, dynamic>? r) {
    if (r == null) return 0;
    dynamic v = r['post_id'] ?? r['id'];
    if (v == null && r['post'] is Map) v = (r['post'] as Map)['id'];
    if (v == null && r['data'] is Map) {
      final d = r['data'] as Map;
      v = d['post_id'] ??
          d['id'] ??
          (d['post'] is Map ? (d['post'] as Map)['id'] : null);
    }
    return int.tryParse('${v ?? 0}') ?? 0;
  }
}

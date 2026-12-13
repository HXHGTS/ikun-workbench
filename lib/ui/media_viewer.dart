import 'dart:io';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import '../core/grounding_sources.dart';
import '../core/rust_bridge.dart';
import 'glass_widgets.dart';

class ImageLightboxDialog extends StatelessWidget {
  final String filePath;
  final String title;
  final Future<void> Function()? onSave;

  /// 图搜接地来源。官方要求：必须给出指向「包含源图的网页」的
  /// 可点击链接（sourceUri），不得用图片直链或中间查看器替代。
  final List<GroundingSource> sources;

  const ImageLightboxDialog({
    super.key,
    required this.filePath,
    required this.title,
    this.onSave,
    this.sources = const [],
  });

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.black.withValues(alpha: 0.88),
      insetPadding: const EdgeInsets.all(14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: Stack(
        children: [
          Positioned.fill(
            child: InteractiveViewer(
              minScale: 0.5,
              maxScale: 5.0,
              child: Center(
                child: Image.file(
                  File(filePath),
                  fit: BoxFit.contain,
                  errorBuilder: (_, e, __) => Text(
                    '图片加载失败: $e',
                    style: const TextStyle(color: Colors.white70),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: 10,
            left: 14,
            right: 14,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      shadows: [Shadow(color: Colors.black, blurRadius: 6)],
                    ),
                  ),
                ),
                if (onSave != null) ...[
                  const SizedBox(width: 8),
                  GlassButton(
                    primary: true,
                    onTap: () => onSave!(),
                    child: const Text('⬇ 保存相册'),
                  ),
                ],
                const SizedBox(width: 8),
                GlassButton(
                  onTap: () => Navigator.of(context).pop(),
                  child: const Text('✕'),
                ),
              ],
            ),
          ),
          if (sources.isNotEmpty)
            Positioned(
              left: 14,
              right: 14,
              bottom: 14,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.58),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '图片来源（Google 图搜）',
                      style: TextStyle(color: Colors.white70, fontSize: 11),
                    ),
                    const SizedBox(height: 6),
                    for (final s in sources.take(5))
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => NativeBridge.openUrl(s.clickableUri ?? ''),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Row(
                            children: [
                              const Icon(Icons.link, color: Color(0xFF8A93FF), size: 15),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  (s.title == null || s.title!.isEmpty)
                                      ? (s.clickableUri ?? '')
                                      : '${s.title} · ${s.domain ?? Uri.tryParse(s.clickableUri ?? '')?.host ?? ''}',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Color(0xFF8A93FF),
                                    fontSize: 12,
                                    decoration: TextDecoration.underline,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class VideoPlayerDialog extends StatefulWidget {
  final String filePath;
  final String title;
  final Future<void> Function()? onSave;

  const VideoPlayerDialog({
    super.key,
    required this.filePath,
    required this.title,
    this.onSave,
  });

  @override
  State<VideoPlayerDialog> createState() => _VideoPlayerDialogState();
}

class _VideoPlayerDialogState extends State<VideoPlayerDialog> {
  late final VideoPlayerController _ctrl;
  bool _ready = false;
  String? _err;

  @override
  void initState() {
    super.initState();
    _ctrl = VideoPlayerController.file(File(widget.filePath));
    _ctrl.initialize().then((_) {
      if (!mounted) return;
      _ctrl.setLooping(true);
      _ctrl.play();
      setState(() => _ready = true);
    }).catchError((e) {
      if (!mounted) return;
      setState(() => _err = e.toString());
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  String _fmtDur(Duration d) {
    final m = d.inMinutes.toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF14162E),
      insetPadding: const EdgeInsets.all(16),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.25)),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 780, maxHeight: 640),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (widget.onSave != null) ...[
                    const SizedBox(width: 8),
                    GlassButton(
                      primary: true,
                      onTap: () => widget.onSave!(),
                      child: const Text('⬇ 保存相册'),
                    ),
                  ],
                  const SizedBox(width: 8),
                  GlassButton(
                    onTap: () => Navigator.of(context).pop(),
                    child: const Text('✕'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Flexible(
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.black,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: _err != null
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Text('视频解码失败: $_err', style: const TextStyle(color: Color(0xFFFF8A9E))),
                          ),
                        )
                      : !_ready
                          ? const Center(child: CircularProgressIndicator(color: Color(0xFF8A93FF)))
                          : Center(
                              child: AspectRatio(
                                aspectRatio: _ctrl.value.aspectRatio > 0 ? _ctrl.value.aspectRatio : 16 / 9,
                                child: VideoPlayer(_ctrl),
                              ),
                            ),
                ),
              ),
              if (_ready) ...[
                const SizedBox(height: 10),
                ValueListenableBuilder<VideoPlayerValue>(
                  valueListenable: _ctrl,
                  builder: (_, val, __) {
                    return Row(
                      children: [
                        IconButton(
                          onPressed: () => val.isPlaying ? _ctrl.pause() : _ctrl.play(),
                          icon: Icon(
                            val.isPlaying ? Icons.pause_circle_filled : Icons.play_circle_filled,
                            color: Colors.white,
                            size: 30,
                          ),
                        ),
                        Expanded(
                          child: VideoProgressIndicator(
                            _ctrl,
                            allowScrubbing: true,
                            colors: const VideoProgressColors(
                              playedColor: Color(0xFF8A93FF),
                              bufferedColor: Colors.white24,
                              backgroundColor: Colors.white12,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          '${_fmtDur(val.position)} / ${_fmtDur(val.duration)}',
                          style: const TextStyle(color: Colors.white70, fontSize: 12),
                        ),
                      ],
                    );
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

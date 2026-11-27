import 'dart:io';
import 'package:flutter/material.dart';
import '../core/models.dart';
import '../core/storage.dart';
import 'glass_widgets.dart';

class HistoryDrawer extends StatefulWidget {
  final Future<void> Function(MediaResult rec) onLoadToGallery;
  final Future<String> Function(MediaResult rec) onSaveToAlbum;
  final void Function(String msg, {bool isErr}) onToast;

  const HistoryDrawer({
    super.key,
    required this.onLoadToGallery,
    required this.onSaveToAlbum,
    required this.onToast,
  });

  @override
  State<HistoryDrawer> createState() => _HistoryDrawerState();
}

class _HistoryDrawerState extends State<HistoryDrawer> {
  List<HistoryRecord> _list = [];
  bool _loading = true;
  bool _selMode = false;
  bool _batchBusy = false;
  final Set<int> _selIds = {};

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    setState(() => _loading = true);
    try {
      final rows = await AppStorage.listHistory();
      if (!mounted) return;
      setState(() {
        _list = rows;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      widget.onToast('读取历史失败：$e', isErr: true);
    }
  }

  Future<void> _saveOne(HistoryRecord rec) async {
    try {
      final path = await widget.onSaveToAlbum(rec.toMediaResult());
      widget.onToast('✅ 已保存到相册：$path');
    } catch (e) {
      widget.onToast('保存失败：$e', isErr: true);
    }
  }

  Future<void> _saveSelected() async {
    if (_selIds.isEmpty || _batchBusy) {
      widget.onToast('请先勾选要保存的记录', isErr: true);
      return;
    }
    setState(() => _batchBusy = true);
    int ok = 0, fail = 0;
    final targets = _list.where((r) => r.id != null && _selIds.contains(r.id)).toList();
    for (final rec in targets) {
      try {
        await widget.onSaveToAlbum(rec.toMediaResult());
        ok++;
      } catch (_) {
        fail++;
      }
    }
    if (!mounted) return;
    setState(() => _batchBusy = false);
    widget.onToast(
      fail == 0 ? '✅ 已全部保存至系统相册（$ok 条）' : '保存完成：成功 $ok 条，失败 $fail 条',
      isErr: fail > 0 && ok == 0,
    );
  }

  Future<void> _deleteSelected() async {
    if (_selIds.isEmpty) {
      widget.onToast('请先勾选要删除的记录', isErr: true);
      return;
    }
    await AppStorage.deleteHistoryIds(_selIds.toList());
    _selIds.clear();
    await _reload();
    widget.onToast('已删除所选记录 ✓');
  }

  Future<void> _clearAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1F2348),
        title: const Text('清空历史', style: TextStyle(color: Colors.white)),
        content: const Text('确定清空全部历史记录与本地媒体缓存？不可恢复。', style: TextStyle(color: Colors.white70)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认清空', style: TextStyle(color: Color(0xFFFF8A9E))),
          ),
        ],
      ),
    );
    if (ok == true) {
      await AppStorage.clearHistory();
      _selIds.clear();
      await _reload();
      widget.onToast('历史已清空');
    }
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    return Drawer(
      width: width > 560 ? 440 : width * 0.90,
      backgroundColor: const Color(0xFF171A38).withValues(alpha: 0.96),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Text(
                    '🕘 生成历史',
                    style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                  const Spacer(),
                  if (!_selMode) ...[
                    GlassButton(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      onTap: () => setState(() {
                        _selMode = true;
                        _selIds.clear();
                      }),
                      child: const Text('☑ 多选'),
                    ),
                    const SizedBox(width: 6),
                    GlassButton(
                      danger: true,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      onTap: _clearAll,
                      child: const Text('清空'),
                    ),
                    const SizedBox(width: 6),
                  ],
                  GlassButton(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    onTap: () => Navigator.of(context).pop(),
                    child: const Text('✕'),
                  ),
                ],
              ),
              if (_selMode) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    GlassButton(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                      onTap: () => setState(() {
                        for (final r in _list) {
                          if (r.id != null) _selIds.add(r.id!);
                        }
                      }),
                      child: const Text('全选'),
                    ),
                    GlassButton(
                      primary: true,
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                      onTap: _batchBusy ? null : _saveSelected,
                      child: Text(_batchBusy ? '保存中…' : '⬇ 保存所选(${_selIds.length})'),
                    ),
                    GlassButton(
                      danger: true,
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                      onTap: _deleteSelected,
                      child: Text('删除(${_selIds.length})'),
                    ),
                    GlassButton(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                      onTap: () => setState(() {
                        _selMode = false;
                        _selIds.clear();
                      }),
                      child: const Text('取消'),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 8),
              Text(
                '原生 SQLite 索引 + 本地原文件直存（最多 ${AppStorage.maxHistory} 条）。点右下角 ⬇ 可直接保存到系统相册。',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.62), fontSize: 11.5),
              ),
              const SizedBox(height: 10),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator(color: Color(0xFF8A93FF)))
                    : _list.isEmpty
                        ? Center(
                            child: Text(
                              '还没有生成记录',
                              style: TextStyle(color: Colors.white.withValues(alpha: 0.5)),
                            ),
                          )
                        : GridView.builder(
                            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 2,
                              crossAxisSpacing: 8,
                              mainAxisSpacing: 8,
                              childAspectRatio: 1,
                            ),
                            itemCount: _list.length,
                            itemBuilder: (_, idx) {
                              final rec = _list[idx];
                              final id = rec.id ?? -1;
                              final selected = _selIds.contains(id);
                              final f = File(rec.filePath);
                              final exists = rec.filePath.isNotEmpty && f.existsSync();

                              return GestureDetector(
                                onTap: () async {
                                  if (_selMode) {
                                    setState(() {
                                      if (selected) {
                                        _selIds.remove(id);
                                      } else if (id >= 0) {
                                        _selIds.add(id);
                                      }
                                    });
                                    return;
                                  }
                                  await widget.onLoadToGallery(rec.toMediaResult());
                                  if (mounted) Navigator.of(context).pop();
                                },
                                child: Container(
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(12),
                                    color: Colors.black.withValues(alpha: 0.35),
                                    border: Border.all(
                                      color: _selMode && selected
                                          ? const Color(0xFF5DD6A2)
                                          : Colors.white.withValues(alpha: 0.22),
                                      width: _selMode && selected ? 2.2 : 1,
                                    ),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      if (rec.kind == TaskKind.image && exists)
                                        Image.file(f, fit: BoxFit.cover, cacheWidth: 360)
                                      else
                                        Container(
                                          color: const Color(0xFF232752),
                                          child: Column(
                                            mainAxisAlignment: MainAxisAlignment.center,
                                            children: [
                                              Icon(
                                                rec.kind == TaskKind.video
                                                    ? Icons.movie_creation_outlined
                                                    : Icons.broken_image_outlined,
                                                color: Colors.white70,
                                                size: 32,
                                              ),
                                              const SizedBox(height: 4),
                                              Text(
                                                rec.kind == TaskKind.video ? 'MP4 视频' : '文件已失效',
                                                style: const TextStyle(color: Colors.white70, fontSize: 11),
                                              ),
                                            ],
                                          ),
                                        ),
                                      // 底部渐变信息条
                                      Positioned(
                                        left: 0,
                                        right: 0,
                                        bottom: 0,
                                        child: Container(
                                          padding: const EdgeInsets.fromLTRB(6, 12, 34, 5),
                                          decoration: const BoxDecoration(
                                            gradient: LinearGradient(
                                              begin: Alignment.topCenter,
                                              end: Alignment.bottomCenter,
                                              colors: [Colors.transparent, Color(0xCC0A0C20)],
                                            ),
                                          ),
                                          child: Text(
                                            '${rec.model.isNotEmpty ? rec.model : rec.platform}${rec.kind == TaskKind.video ? ' 🎬' : ''}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(color: Colors.white, fontSize: 10.5),
                                          ),
                                        ),
                                      ),
                                      if (_selMode)
                                        Positioned(
                                          top: 6,
                                          right: 6,
                                          child: Container(
                                            width: 22,
                                            height: 22,
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              color: selected ? const Color(0xFF5DD6A2) : Colors.black54,
                                              border: Border.all(color: Colors.white),
                                            ),
                                            child: selected
                                                ? const Icon(Icons.check, size: 14, color: Color(0xFF101228))
                                                : null,
                                          ),
                                        )
                                      else ...[
                                        // 右上删除
                                        Positioned(
                                          top: 5,
                                          right: 5,
                                          child: _MiniOverlayBtn(
                                            icon: Icons.close,
                                            onTap: () async {
                                              if (rec.id != null) {
                                                await AppStorage.deleteHistoryIds([rec.id!]);
                                                await _reload();
                                              }
                                            },
                                          ),
                                        ),
                                        // 右下直存系统相册
                                        if (exists)
                                          Positioned(
                                            bottom: 5,
                                            right: 5,
                                            child: _MiniOverlayBtn(
                                              icon: Icons.download_rounded,
                                              accent: true,
                                              onTap: () => _saveOne(rec),
                                            ),
                                          ),
                                      ],
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniOverlayBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final bool accent;

  const _MiniOverlayBtn({
    required this.icon,
    required this.onTap,
    this.accent = false,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 24,
        height: 24,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: accent
              ? const Color(0xFF8A93FF).withValues(alpha: 0.90)
              : Colors.black.withValues(alpha: 0.62),
          border: Border.all(color: Colors.white.withValues(alpha: 0.55), width: 0.8),
        ),
        child: Icon(icon, size: 14, color: Colors.white),
      ),
    );
  }
}

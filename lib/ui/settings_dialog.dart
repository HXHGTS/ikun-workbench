import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../core/app_version.dart';
import '../core/models.dart';
import '../core/rust_bridge.dart';
import '../core/storage.dart';
import 'glass_widgets.dart';

class SettingsDialog extends StatefulWidget {
  final WorkbenchState state;
  final VoidCallback onStateChanged;
  final Future<void> Function() onWipeAll;
  final void Function(String msg, {bool isErr}) onToast;

  const SettingsDialog({
    super.key,
    required this.state,
    required this.onStateChanged,
    required this.onWipeAll,
    required this.onToast,
  });

  @override
  State<SettingsDialog> createState() => _SettingsDialogState();
}

class _SettingsDialogState extends State<SettingsDialog> {
  late TextEditingController _hostCtrl;
  late TextEditingController _portCtrl;
  late TextEditingController _userCtrl;
  late TextEditingController _passCtrl;
  bool _exportKeys = false;
  String? _sysProxyInfo;
  bool _testingNet = false;
  String? _netTestResult;

  @override
  void initState() {
    super.initState();
    final px = widget.state.proxy;
    _hostCtrl = TextEditingController(text: px.host);
    _portCtrl = TextEditingController(text: px.port.toString());
    _userCtrl = TextEditingController(text: px.username);
    _passCtrl = TextEditingController(text: px.password);
    _refreshSystemProxy();
  }

  @override
  void dispose() {
    _hostCtrl.dispose();
    _portCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _refreshSystemProxy() async {
    final st = await NativeBridge.inspectSystemProxy();
    if (!mounted) return;
    setState(() {
      if (st.enabled) {
        _sysProxyInfo = '已检测到系统代理：${st.detail ?? st.url}';
      } else {
        _sysProxyInfo = Platform.isAndroid
            ? '未检测到 HTTP 系统代理（如开启了 VPN TUN 模式将自动走隧道直连）'
            : '未检测到开启的系统代理（将直连或沿用环境变量）';
      }
    });
  }

  Future<void> _testProxyConnectivity() async {
    setState(() {
      _testingNet = true;
      _netTestResult = null;
    });
    try {
      final cfg = widget.state.curCfg;
      final testUrl = widget.state.platform == ProviderId.gemini
          ? 'https://generativelanguage.googleapis.com/v1beta/models'
          : (cfg.baseUrl.isNotEmpty ? cfg.baseUrl : 'https://openrouter.ai/api/v1/models');
      final r = await RustHttpClient.request(
        method: 'GET',
        url: testUrl,
        proxy: widget.state.proxy,
        timeoutMs: 15000,
      );
      if (!mounted) return;
      setState(() {
        _testingNet = false;
        if (r.status > 0) {
          _netTestResult = '✅ 链路通畅 · HTTP ${r.status} · 用时 ${r.elapsedMs}ms（${widget.state.proxy.mode.label}）';
        } else {
          _netTestResult = '❌ 连接失败：${r.error ?? '未知错误'}';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testingNet = false;
        _netTestResult = '❌ 异常：$e';
      });
    }
  }

  Future<void> _pickCustomWallpaper() async {
    final res = await FilePicker.pickFile(type: FileType.image);
    if (res == null || res.path == null) return;
    final appDir = await getApplicationSupportDirectory();
    final dst = p.join(appDir.path, 'custom_wallpaper${p.extension(res.path!)}');
    await File(res.path!).copy(dst);
    widget.state.wallpaper.mode = 'custom';
    widget.state.wallpaper.customPath = dst;
    await AppStorage.saveState(widget.state);
    widget.onStateChanged();
    if (mounted) setState(() {});
    widget.onToast('自定义壁纸已保存 ✓');
  }

  Future<void> _exportConfig() async {
    try {
      final jsonStr = widget.state.toJsonString(includeKeys: _exportKeys);
      final bytes = utf8.encode(jsonStr);
      final uri = await FilePicker.saveFile(
        dialogTitle: '导出配置 JSON',
        fileName: 'komi_workbench_config.json',
        bytes: bytes,
      );
      if (uri != null) {
        widget.onToast('配置已导出${_exportKeys ? '（含 Key，注意保管）' : ''} ✓');
      }
    } catch (e) {
      widget.onToast('导出失败：$e', isErr: true);
    }
  }

  Future<void> _importConfig() async {
    try {
      final pf = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (pf == null || pf.path == null) return;
      final txt = await File(pf.path!).readAsString();
      final map = jsonDecode(txt) as Map<String, dynamic>;
      final imported = WorkbenchState.fromJsonMap(map);
      // 合并覆盖当前状态
      widget.state.platform = imported.platform;
      widget.state.task = imported.task;
      widget.state.platforms = imported.platforms;
      widget.state.proxy = imported.proxy;
      widget.state.wallpaper = imported.wallpaper;
      widget.state.optimizeLang = imported.optimizeLang;
      _hostCtrl.text = widget.state.proxy.host;
      _portCtrl.text = widget.state.proxy.port.toString();
      _userCtrl.text = widget.state.proxy.username;
      _passCtrl.text = widget.state.proxy.password;
      await AppStorage.saveState(widget.state);
      widget.onStateChanged();
      if (mounted) setState(() {});
      widget.onToast('配置导入完成 ✓');
    } catch (e) {
      widget.onToast('导入失败：$e', isErr: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final wp = widget.state.wallpaper;
    final px = widget.state.proxy;
    final isLandscape = MediaQuery.of(context).size.width >= MediaQuery.of(context).size.height;

    return Dialog(
      backgroundColor: const Color(0xFF191D3D).withValues(alpha: 0.96),
      insetPadding: const EdgeInsets.all(14),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.25)),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 720),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 14, 8),
              child: Row(
                children: [
                  const Text(
                    '⚙️ 设置与网络代理',
                    style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
                    ),
                    child: const Text(
                      'v$kAppVersion',
                      style: TextStyle(color: Colors.white70, fontSize: 11.5),
                    ),
                  ),
                  const Spacer(),
                  GlassButton(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    onTap: () => Navigator.of(context).pop(),
                    child: const Text('✕'),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: Colors.white12),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  _secLabel('古见同学内置壁纸（按横竖屏自动匹配完整比例）'),
                  const SizedBox(height: 8),
                  GridView.count(
                    crossAxisCount: 3,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                    childAspectRatio: 1.25,
                    children: kWallpaperPresets.map((preset) {
                      final active = wp.mode == preset.id;
                      final asset = isLandscape ? preset.landAsset : preset.portAsset;
                      return GestureDetector(
                        onTap: () async {
                          wp.mode = preset.id;
                          await AppStorage.saveState(widget.state);
                          widget.onStateChanged();
                          setState(() {});
                        },
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: active ? const Color(0xFF8A93FF) : Colors.white24,
                              width: active ? 2.2 : 1,
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Image.asset(asset, fit: BoxFit.cover),
                              Positioned(
                                left: 0,
                                right: 0,
                                bottom: 0,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                                  color: Colors.black.withValues(alpha: 0.60),
                                  child: Text(
                                    preset.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(color: Colors.white, fontSize: 10.5),
                                  ),
                                ),
                              ),
                              if (active)
                                const Positioned(
                                  top: 5,
                                  right: 5,
                                  child: Icon(Icons.check_circle, color: Color(0xFF5DD6A2), size: 18),
                                ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      GlassButton(
                        onTap: _pickCustomWallpaper,
                        child: Text(wp.mode == 'custom' ? '🖼 已选自定义壁纸（更换）' : '🖼 上传自定义本地壁纸'),
                      ),
                      const SizedBox(width: 8),
                      if (wp.mode == 'custom')
                        const Icon(Icons.check_circle, color: Color(0xFF5DD6A2), size: 18),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      const Text('🫧 磨砂强度', style: TextStyle(color: Colors.white, fontSize: 13)),
                      const SizedBox(width: 8),
                      Text('${wp.blur.round()}px', style: const TextStyle(color: Colors.white60, fontSize: 12)),
                      Expanded(
                        child: Slider(
                          value: wp.blur,
                          min: 0,
                          max: 28,
                          divisions: 28,
                          activeColor: const Color(0xFF8A93FF),
                          onChanged: (v) {
                            wp.blur = v;
                            widget.onStateChanged();
                            setState(() {});
                          },
                          onChangeEnd: (_) => AppStorage.saveState(widget.state),
                        ),
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      const Text('🌑 背景压暗', style: TextStyle(color: Colors.white, fontSize: 13)),
                      const SizedBox(width: 8),
                      Text('${(wp.dim * 100).round()}%', style: const TextStyle(color: Colors.white60, fontSize: 12)),
                      Expanded(
                        child: Slider(
                          value: wp.dim,
                          min: 0,
                          max: 0.80,
                          divisions: 16,
                          activeColor: const Color(0xFF8A93FF),
                          onChanged: (v) {
                            wp.dim = v;
                            widget.onStateChanged();
                            setState(() {});
                          },
                          onChangeEnd: (_) => AppStorage.saveState(widget.state),
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: 22, color: Colors.white12),
                  _secLabel('🌐 网络代理控制（Rust 原生栈 · 双端零 CORS）'),
                  const SizedBox(height: 8),
                  GlassSegment<ProxyMode>(
                    selected: px.mode,
                    wrap: false,
                    items: const [
                      (value: ProxyMode.system, label: '系统代理'),
                      (value: ProxyMode.custom, label: '自定义'),
                      (value: ProxyMode.none, label: '不设置'),
                    ],
                    onChanged: (m) async {
                      px.mode = m;
                      await AppStorage.saveState(widget.state);
                      widget.onStateChanged();
                      setState(() {});
                      if (m == ProxyMode.system) _refreshSystemProxy();
                    },
                  ),
                  const SizedBox(height: 10),
                  if (px.mode == ProxyMode.system)
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.06),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.white12),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              _sysProxyInfo ?? '读取系统代理中…',
                              style: const TextStyle(color: Colors.white70, fontSize: 12),
                            ),
                          ),
                          const SizedBox(width: 8),
                          GlassButton(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            onTap: _refreshSystemProxy,
                            child: const Text('🔍 刷新'),
                          ),
                        ],
                      ),
                    ),
                  if (px.mode == ProxyMode.custom) ...[
                    Row(
                      children: [
                        SizedBox(
                          width: 112,
                          child: DropdownButtonFormField<String>(
                            value: px.scheme,
                            dropdownColor: const Color(0xFF1F2348),
                            style: const TextStyle(color: Colors.white, fontSize: 13),
                            decoration: glassInputDeco('协议'),
                            items: const [
                              DropdownMenuItem(value: 'http', child: Text('HTTP')),
                              DropdownMenuItem(value: 'https', child: Text('HTTPS')),
                              DropdownMenuItem(value: 'socks5', child: Text('SOCKS5')),
                              DropdownMenuItem(value: 'socks5h', child: Text('SOCKS5H')),
                            ],
                            onChanged: (v) async {
                              if (v == null) return;
                              px.scheme = v;
                              await AppStorage.saveState(widget.state);
                              setState(() {});
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: _hostCtrl,
                            style: const TextStyle(color: Colors.white, fontSize: 13),
                            decoration: glassInputDeco('主机如 127.0.0.1'),
                            onChanged: (v) {
                              px.host = v.trim();
                              AppStorage.saveState(widget.state);
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 86,
                          child: TextField(
                            controller: _portCtrl,
                            keyboardType: TextInputType.number,
                            style: const TextStyle(color: Colors.white, fontSize: 13),
                            decoration: glassInputDeco('端口'),
                            onChanged: (v) {
                              px.port = int.tryParse(v.trim()) ?? 7890;
                              AppStorage.saveState(widget.state);
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _userCtrl,
                            style: const TextStyle(color: Colors.white, fontSize: 13),
                            decoration: glassInputDeco('用户名（可选）'),
                            onChanged: (v) {
                              px.username = v.trim();
                              AppStorage.saveState(widget.state);
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: _passCtrl,
                            obscureText: true,
                            style: const TextStyle(color: Colors.white, fontSize: 13),
                            decoration: glassInputDeco('密码（可选）'),
                            onChanged: (v) {
                              px.password = v;
                              AppStorage.saveState(widget.state);
                            },
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (px.mode == ProxyMode.none)
                    Text(
                      'Rust 网络层已显式禁用代理（.no_proxy()），所有请求直接走本机网卡路由。',
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.65), fontSize: 12),
                    ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      GlassButton(
                        onTap: _testingNet ? null : _testProxyConnectivity,
                        child: Text(_testingNet ? '测试中…' : '⚡ 测试当前网络连通性'),
                      ),
                      if (_netTestResult != null) ...[
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _netTestResult!,
                            style: const TextStyle(color: Colors.white70, fontSize: 11.5),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const Divider(height: 22, color: Colors.white12),
                  _secLabel('Batch 异步收图提醒（0.5h ~ 72h）'),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '⏰ 每 ${formatBatchHours(widget.state.batchReminderHours)} 小时提醒一次试试收图',
                          style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500),
                        ),
                      ),
                      Text(
                        '${formatBatchHours(widget.state.batchReminderHours)}h',
                        style: const TextStyle(color: Color(0xFF9FA8FF), fontSize: 13, fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    '没收到图会在该时长的整数倍（×2、×3…）继续通知你回 App 试试；不会在后台偷偷自动收图。',
                    style: TextStyle(color: Colors.white60, fontSize: 11.5, height: 1.4),
                  ),
                  SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      activeTrackColor: const Color(0xFF8A93FF),
                      inactiveTrackColor: Colors.white12,
                      thumbColor: Colors.white,
                    ),
                    child: Slider(
                      value: sanitizeBatchHours(widget.state.batchReminderHours),
                      min: 0.5,
                      max: 72.0,
                      divisions: 143,
                      label: '${formatBatchHours(widget.state.batchReminderHours)}h',
                      onChanged: (v) {
                        setState(() {
                          widget.state.batchReminderHours = sanitizeBatchHours(v);
                        });
                      },
                      onChangeEnd: (_) {
                        AppStorage.saveState(widget.state);
                        widget.onStateChanged();
                      },
                    ),
                  ),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final h in const [0.5, 1.0, 2.0, 6.0, 12.0, 24.0, 48.0, 72.0])
                        ChoiceChip(
                          label: Text('${formatBatchHours(h)}h'),
                          selected: (widget.state.batchReminderHours - h).abs() < 0.01,
                          selectedColor: const Color(0xFF8A93FF).withValues(alpha: 0.5),
                          backgroundColor: Colors.white.withValues(alpha: 0.08),
                          labelStyle: const TextStyle(color: Colors.white, fontSize: 11.5),
                          side: BorderSide(
                            color: (widget.state.batchReminderHours - h).abs() < 0.01
                                ? Colors.white.withValues(alpha: 0.7)
                                : Colors.white24,
                          ),
                          onSelected: (_) {
                            setState(() {
                              widget.state.batchReminderHours = h;
                            });
                            AppStorage.saveState(widget.state);
                            widget.onStateChanged();
                          },
                        ),
                    ],
                  ),
                  if (Platform.isAndroid) ...[
                    const Divider(height: 22, color: Colors.white12),
                    _secLabel('生成通知与保活（Android 端）'),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('🔔 生成期间常驻通知 + 前台保活', style: TextStyle(color: Colors.white, fontSize: 13)),
                      value: widget.state.notifEnabled,
                      activeColor: const Color(0xFF5DD6A2),
                      onChanged: (v) {
                        widget.state.notifEnabled = v;
                        AppStorage.saveState(widget.state);
                        setState(() {});
                      },
                    ),
                    Row(
                      children: [
                        const Text('📢 通知优先级', style: TextStyle(color: Colors.white, fontSize: 13)),
                        const Spacer(),
                        SizedBox(
                          width: 190,
                          child: DropdownButtonFormField<String>(
                            value: widget.state.notifPriority,
                            dropdownColor: const Color(0xFF1F2348),
                            style: const TextStyle(color: Colors.white, fontSize: 13),
                            decoration: glassInputDeco('优先级'),
                            items: const [
                              DropdownMenuItem(value: 'low', child: Text('低（静默常驻抽屉）')),
                              DropdownMenuItem(value: 'default', child: Text('默认')),
                              DropdownMenuItem(value: 'high', child: Text('高（横幅提醒）')),
                            ],
                            onChanged: (v) {
                              if (v == null) return;
                              widget.state.notifPriority = v;
                              AppStorage.saveState(widget.state);
                              setState(() {});
                            },
                          ),
                        ),
                      ],
                    ),
                  ],
                  const Divider(height: 22, color: Colors.white12),
                  _secLabel('配置备份与数据'),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      GlassButton(onTap: _exportConfig, child: const Text('⬇ 导出配置 JSON')),
                      GlassButton(onTap: _importConfig, child: const Text('⬆ 导入配置')),
                      GlassButton(
                        danger: true,
                        onTap: () async {
                          final ok = await showDialog<bool>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              backgroundColor: const Color(0xFF1F2348),
                              title: const Text('清空全部数据', style: TextStyle(color: Colors.white)),
                              content: const Text('确定清空所有 API Key、配置与本地历史？', style: TextStyle(color: Colors.white70)),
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
                            await widget.onWipeAll();
                            if (mounted) Navigator.of(context).pop();
                          }
                        },
                        child: const Text('💥 清空全部数据'),
                      ),
                    ],
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('导出内容包含 API Key（迁移设备用）', style: TextStyle(color: Colors.white70, fontSize: 12.5)),
                    value: _exportKeys,
                    activeColor: const Color(0xFF5DD6A2),
                    onChanged: (v) => setState(() => _exportKeys = v),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _secLabel(String t) => Text(
        t,
        style: const TextStyle(
          color: Color(0xFFD0D6FF),
          fontSize: 12,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.4,
        ),
      );
}

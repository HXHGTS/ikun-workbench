import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'models.dart';

typedef _IkunCallNative = Pointer<Utf8> Function(Pointer<Utf8> reqJson);
typedef _IkunCallDart = Pointer<Utf8> Function(Pointer<Utf8> reqJson);

typedef _IkunWinProxyNative = Pointer<Utf8> Function();
typedef _IkunWinProxyDart = Pointer<Utf8> Function();

typedef _IkunFreeNative = Void Function(Pointer<Utf8> ptr);
typedef _IkunFreeDart = void Function(Pointer<Utf8> ptr);

DynamicLibrary _openRustLib() {
  if (Platform.isAndroid) {
    return DynamicLibrary.open('libikun_core.so');
  }
  if (Platform.isWindows) {
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final adjacent = p.join(exeDir, 'ikun_core.dll');
    if (File(adjacent).existsSync()) {
      return DynamicLibrary.open(adjacent);
    }
    return DynamicLibrary.open('ikun_core.dll');
  }
  return DynamicLibrary.process();
}

String _invokeHttpInIsolate(String reqJson) {
  final lib = _openRustLib();
  final fn = lib.lookupFunction<_IkunCallNative, _IkunCallDart>('ikun_http_request');
  final freeFn = lib.lookupFunction<_IkunFreeNative, _IkunFreeDart>('ikun_free_string');
  final inPtr = reqJson.toNativeUtf8();
  Pointer<Utf8> outPtr = nullptr;
  try {
    outPtr = fn(inPtr);
    return outPtr.toDartString();
  } finally {
    malloc.free(inPtr);
    if (outPtr != nullptr) freeFn(outPtr);
  }
}

String _invokeDownloadInIsolate(String reqJson) {
  final lib = _openRustLib();
  final fn = lib.lookupFunction<_IkunCallNative, _IkunCallDart>('ikun_download_file');
  final freeFn = lib.lookupFunction<_IkunFreeNative, _IkunFreeDart>('ikun_free_string');
  final inPtr = reqJson.toNativeUtf8();
  Pointer<Utf8> outPtr = nullptr;
  try {
    outPtr = fn(inPtr);
    return outPtr.toDartString();
  } finally {
    malloc.free(inPtr);
    if (outPtr != nullptr) freeFn(outPtr);
  }
}

String _invokeWinSysProxyInIsolate() {
  final lib = _openRustLib();
  final fn = lib.lookupFunction<_IkunWinProxyNative, _IkunWinProxyDart>('ikun_get_win_system_proxy');
  final freeFn = lib.lookupFunction<_IkunFreeNative, _IkunFreeDart>('ikun_free_string');
  Pointer<Utf8> outPtr = nullptr;
  try {
    outPtr = fn();
    return outPtr.toDartString();
  } finally {
    if (outPtr != nullptr) freeFn(outPtr);
  }
}

class RustHttpResponse {
  final bool ok;
  final int status;
  final Map<String, String> headers;
  final String? bodyText;
  final String? bodyB64;
  final String? error;
  final int elapsedMs;

  RustHttpResponse({
    required this.ok,
    required this.status,
    required this.headers,
    this.bodyText,
    this.bodyB64,
    this.error,
    required this.elapsedMs,
  });

  dynamic get jsonBody {
    if (bodyText == null || bodyText!.trim().isEmpty) return null;
    try {
      return jsonDecode(bodyText!);
    } catch (_) {
      return null;
    }
  }

  static RustHttpResponse fromRawJson(String raw) {
    final m = jsonDecode(raw) as Map<String, dynamic>;
    final hdr = <String, String>{};
    final rawHdr = m['headers'] as Map<String, dynamic>? ?? {};
    for (final e in rawHdr.entries) {
      hdr[e.key] = e.value.toString();
    }
    return RustHttpResponse(
      ok: m['ok'] == true,
      status: (m['status'] as num?)?.toInt() ?? 0,
      headers: hdr,
      bodyText: m['bodyText'] as String?,
      bodyB64: m['bodyB64'] as String?,
      error: m['error'] as String?,
      elapsedMs: (m['elapsedMs'] as num?)?.toInt() ?? 0,
    );
  }
}

class SystemProxyStatus {
  final bool enabled;
  final String mode;
  final String? url;
  final String? pacUrl;
  final String? detail;

  const SystemProxyStatus({
    required this.enabled,
    required this.mode,
    this.url,
    this.pacUrl,
    this.detail,
  });
}

class MultipartUploadFile {
  final String field;
  final String filename;
  final String mime;
  final String? filePath;
  final String? dataB64;

  const MultipartUploadFile({
    required this.field,
    required this.filename,
    required this.mime,
    this.filePath,
    this.dataB64,
  });

  Map<String, dynamic> toJson() => {
        'field': field,
        'filename': filename,
        'mime': mime,
        if (filePath != null) 'filePath': filePath,
        if (dataB64 != null) 'dataB64': dataB64,
      };
}

class NativeBridge {
  static const _ch = MethodChannel('ai.ikunattacker.ikunwb/native');

  static Future<SystemProxyStatus> inspectSystemProxy() async {
    if (Platform.isAndroid) {
      try {
        final res = await _ch.invokeMapMethod<String, dynamic>('getSystemProxy');
        if (res != null) {
          final enabled = res['enabled'] == true;
          final mode = (res['mode'] as String?) ?? 'none';
          final url = res['url'] as String?;
          final pacUrl = res['pacUrl'] as String?;
          return SystemProxyStatus(
            enabled: enabled,
            mode: mode,
            url: url,
            pacUrl: pacUrl,
            detail: url ?? (pacUrl != null ? 'PAC: $pacUrl' : null),
          );
        }
      } catch (_) {}
      return const SystemProxyStatus(enabled: false, mode: 'none');
    }
    if (Platform.isWindows) {
      try {
        final raw = await Isolate.run(_invokeWinSysProxyInIsolate);
        final m = jsonDecode(raw) as Map<String, dynamic>;
        final enabled = m['enabled'] == true;
        final url = m['url'] as String?;
        final rawStr = m['raw'] as String?;
        return SystemProxyStatus(
          enabled: enabled,
          mode: enabled ? 'http' : 'none',
          url: url,
          detail: rawStr ?? url,
        );
      } catch (_) {}
    }
    return const SystemProxyStatus(enabled: false, mode: 'none');
  }

  /// 打开外部链接（图搜来源直达原网页）。
  /// Android 走原生 ACTION_VIEW；Windows/macOS/Linux 走系统默认浏览器。
  static Future<bool> openUrl(String url) async {
    final u = url.trim();
    if (u.isEmpty) return false;
    try {
      if (Platform.isAndroid) {
        final ok = await _ch.invokeMethod<bool>('openUrl', {'url': u});
        return ok ?? true;
      }
      if (Platform.isWindows) {
        await Process.start('cmd', ['/c', 'start', '', u], runInShell: true);
        return true;
      }
      if (Platform.isMacOS) {
        await Process.start('open', [u]);
        return true;
      }
      if (Platform.isLinux) {
        await Process.start('xdg-open', [u]);
        return true;
      }
    } catch (_) {}
    return false;
  }

  static Future<String> saveMediaToSystemAlbum({
    required String filePath,
    required String fileName,
    required String mime,
  }) async {
    if (Platform.isAndroid) {
      final res = await _ch.invokeMapMethod<String, dynamic>('saveToGallery', {
        'filePath': filePath,
        'name': fileName,
        'mime': mime,
      });
      return (res?['path'] as String?) ?? 'Pictures/ikun/$fileName';
    }
    // Windows / Desktop: 保存到用户 图片/ikun 或 视频/ikun 目录
    final isVideo = mime.startsWith('video');
    final home = Platform.environment['USERPROFILE'] ?? (await getApplicationDocumentsDirectory()).path;
    final subDir = isVideo ? 'Videos' : 'Pictures';
    final targetDir = Directory(p.join(home, subDir, 'ikun'));
    await targetDir.create(recursive: true);
    final dstPath = p.join(targetDir.path, fileName);
    await File(filePath).copy(dstPath);
    return dstPath;
  }

  /// 通知权限（Android 13+ 运行时权限）。返回是否已授予。
  static Future<bool> hasNotifPermission() async {
    if (!Platform.isAndroid) return true;
    try {
      final ok = await _ch.invokeMethod<bool>('hasNotifPermission');
      return ok ?? true;
    } catch (_) {
      return true;
    }
  }

  static Future<bool> requestNotifPermission() async {
    if (!Platform.isAndroid) return true;
    try {
      final ok = await _ch.invokeMethod<bool>('requestNotifPermission');
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 忽略电池优化（否则 Doze 会推迟 24h 定时任务）。
  static Future<bool> requestBatteryExemption() async {
    if (!Platform.isAndroid) return true;
    try {
      final ok = await _ch.invokeMethod<bool>('requestBatteryExemption');
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> isBatteryExempt() async {
    if (!Platform.isAndroid) return true;
    try {
      final ok = await _ch.invokeMethod<bool>('isBatteryExempt');
      return ok ?? true;
    } catch (_) {
      return true;
    }
  }

  /// 排一个到点提醒（只弹通知，不联网、不传 Key）。
  static Future<bool> scheduleBatchAlarm(BatchJob job) async {
    if (!Platform.isAndroid) return false;
    try {
      final ok = await _ch.invokeMethod<bool>('scheduleBatchAlarm', {
        'jobName': job.jobName,
        'model': job.model,
        'prompt': job.prompt,
        'platform': job.platform,
        'count': job.count,
        'createdAt': job.createdAt,
        'intervalMs': job.intervalMs,
        'dueAt': job.dueAt,
      });
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> cancelBatchAlarm(String jobName) async {
    if (!Platform.isAndroid) return;
    try {
      await _ch.invokeMethod('cancelBatchAlarm', {'jobName': jobName});
    } catch (_) {}
  }

  static Future<void> notifyShow({
    required bool enabled,
    required String priority,
    required String text,
  }) async {
    if (!Platform.isAndroid || !enabled) return;
    try {
      await _ch.invokeMethod('notifyShow', {
        'title': 'ikun新媒体制作中心',
        'text': text,
        'priority': priority,
      });
    } catch (_) {}
  }

  static Future<void> notifyUpdate({
    required bool enabled,
    required String text,
    int progress = -1,
  }) async {
    if (!Platform.isAndroid || !enabled) return;
    try {
      await _ch.invokeMethod('notifyUpdate', {
        'text': text,
        'progress': progress,
      });
    } catch (_) {}
  }

  static Future<void> notifyHide() async {
    if (!Platform.isAndroid) return;
    try {
      await _ch.invokeMethod('notifyHide');
    } catch (_) {}
  }

  static Future<void> notifyResult({
    required bool ok,
    required String text,
  }) async {
    if (!Platform.isAndroid) return;
    try {
      await _ch.invokeMethod('notifyResult', {
        'ok': ok,
        'text': text.length > 180 ? text.substring(0, 180) : text,
      });
    } catch (_) {}
  }
}

class RustHttpClient {
  static Future<Map<String, dynamic>> _resolveProxyPayload(ProxySettings settings) async {
    switch (settings.mode) {
      case ProxyMode.none:
        return {'mode': 'none'};
      case ProxyMode.custom:
        return {
          'mode': 'custom',
          'url': settings.customUrl,
          'username': settings.username,
          'password': settings.password,
        };
      case ProxyMode.system:
        String? sysUrl;
        if (Platform.isAndroid) {
          final st = await NativeBridge.inspectSystemProxy();
          sysUrl = st.url;
        }
        return {
          'mode': 'system',
          if (sysUrl != null) 'url': sysUrl,
        };
    }
  }

  static Future<RustHttpResponse> request({
    required String method,
    required String url,
    required ProxySettings proxy,
    Map<String, String> headers = const {},
    String? body,
    Map<String, String>? multipartFields,
    List<MultipartUploadFile>? multipartFiles,
    int timeoutMs = 180000,
  }) async {
    // 429 一律可重试（请求未被执行）；5xx 只对幂等的 GET 重试，
    // 避免 POST 在服务端已受理但响应丢失时重复创建任务/重复计费。
    const maxRetries = 3;
    for (var attempt = 0; ; attempt++) {
      final r = await _requestOnce(
        method: method,
        url: url,
        proxy: proxy,
        headers: headers,
        body: body,
        multipartFields: multipartFields,
        multipartFiles: multipartFiles,
        timeoutMs: timeoutMs,
      );
      final retryable = r.status == 429 || (method == 'GET' && r.status >= 500);
      if (!retryable || attempt >= maxRetries) return r;

      final retryAfter = int.tryParse(_headerValue(r.headers, 'retry-after') ?? '');
      final waitMs = retryAfter != null
          ? (retryAfter * 1000).clamp(500, 30000).toInt()
          : (1000 * (1 << attempt)).clamp(1000, 16000).toInt();
      await Future.delayed(Duration(milliseconds: waitMs));
    }
  }

  /// header 名大小写不敏感（Rust 侧返回的大小写不保证）。
  static String? _headerValue(Map<String, String> headers, String name) {
    for (final e in headers.entries) {
      if (e.key.toLowerCase() == name) return e.value;
    }
    return null;
  }

  static Future<RustHttpResponse> _requestOnce({
    required String method,
    required String url,
    required ProxySettings proxy,
    Map<String, String> headers = const {},
    String? body,
    Map<String, String>? multipartFields,
    List<MultipartUploadFile>? multipartFiles,
    int timeoutMs = 180000,
  }) async {
    final proxyPayload = await _resolveProxyPayload(proxy);
    final reqJson = jsonEncode({
      'method': method,
      'url': url,
      'headers': headers,
      if (body != null) 'body': body,
      if (multipartFields != null) 'multipartFields': multipartFields,
      if (multipartFiles != null) 'multipartFiles': multipartFiles.map((e) => e.toJson()).toList(),
      'proxy': proxyPayload,
      'timeoutMs': timeoutMs,
    });
    final raw = await Isolate.run(() => _invokeHttpInIsolate(reqJson));
    return RustHttpResponse.fromRawJson(raw);
  }

  static Future<({bool ok, int status, int bytes, String? mime, String path, String? error})> downloadFile({
    required String url,
    required String savePath,
    required ProxySettings proxy,
    Map<String, String> headers = const {},
    int timeoutMs = 300000,
  }) async {
    final proxyPayload = await _resolveProxyPayload(proxy);
    final reqJson = jsonEncode({
      'url': url,
      'headers': headers,
      'savePath': savePath,
      'proxy': proxyPayload,
      'timeoutMs': timeoutMs,
    });
    final raw = await Isolate.run(() => _invokeDownloadInIsolate(reqJson));
    final m = jsonDecode(raw) as Map<String, dynamic>;
    return (
      ok: m['ok'] == true,
      status: (m['status'] as num?)?.toInt() ?? 0,
      bytes: (m['bytes'] as num?)?.toInt() ?? 0,
      mime: m['mime'] as String?,
      path: (m['path'] as String?) ?? savePath,
      error: m['error'] as String?,
    );
  }
}

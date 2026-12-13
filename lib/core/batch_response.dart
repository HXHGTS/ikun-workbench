/// Gemini Batch 的 Operation 响应解析（纯 Dart，可脱离 Flutter 实跑测试）。
///
/// 依据官方 v1beta REST 实测形状（非 SDK 抽象）：
///
/// ```json
/// {
///   "name": "batches/abc",
///   "metadata": {
///     "state": "BATCH_STATE_SUCCEEDED",
///     "output": {"inlinedResponses": {"inlinedResponses": [
///       {"response": {...GenerateContentResponse...}, "metadata": {"key": "k1"}}
///     ]}}
///   },
///   "done": true,
///   "response": {"inlinedResponses": {"inlinedResponses": [ ... ]}}
/// }
/// ```
///
/// 三个必须记住的坑：
/// 1. state 前缀是 `BATCH_STATE_*`，不是 SDK 的 `JOB_STATE_*`；
/// 2. state 在 `metadata.state`，顶层通常没有；
/// 3. 结果双重嵌套 `inlinedResponses.inlinedResponses[]`，
///    且 REST 上**没有** `dest`（那是客户端 SDK 的抽象）。

/// 一张待落盘的图片：base64 内联数据或远程 URL 二选一。
class BatchImageRef {
  final String? b64;
  final String? url;
  final String mime;

  const BatchImageRef({this.b64, this.url, required this.mime});
}

/// 单次 Operation 查询的解析结果。
class BatchOperationResult {
  /// 归一化后的状态，统一成 `JOB_STATE_*` 前缀便于比较；取不到时为空串。
  final String state;

  /// 是否处于终态（成功/失败/取消/过期）。
  final bool isTerminal;

  /// 抽到的图片，顺序与请求一致。
  final List<BatchImageRef> images;

  /// 逐条请求级的错误（某条请求失败但整体成功时出现）。
  final List<String> itemErrors;

  /// 输出走文件时（非 inline）的文件名，如 `files/xxx`。
  final String? responsesFile;

  const BatchOperationResult({
    required this.state,
    required this.isTerminal,
    required this.images,
    required this.itemErrors,
    required this.responsesFile,
  });

  bool get isSucceeded => state == 'JOB_STATE_SUCCEEDED';
  bool get isFailed =>
      state == 'JOB_STATE_FAILED' ||
      state == 'JOB_STATE_CANCELLED' ||
      state == 'JOB_STATE_EXPIRED';
}

class BatchResponseParser {
  /// 把 `BATCH_STATE_XXX` 归一化成 `JOB_STATE_XXX`，兼容两种写法。
  static String normalizeState(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return '';
    if (s.startsWith('BATCH_STATE_')) {
      return 'JOB_STATE_${s.substring('BATCH_STATE_'.length)}';
    }
    return s;
  }

  /// 提取 metadata.key 末尾序号（如 `ikun-1712-3` → 3）。
  static int? _keyIndex(String? key) {
    if (key == null || key.isEmpty) return null;
    final m = RegExp(r'(\d+)$').firstMatch(key);
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  /// 解析一次 `GET /v1beta/batches/{id}` 的响应体。
  static BatchOperationResult parse(dynamic body) {
    if (body is! Map) {
      return const BatchOperationResult(
        state: '',
        isTerminal: false,
        images: [],
        itemErrors: [],
        responsesFile: null,
      );
    }

    final metadata = body['metadata'];
    final rawState = (body['state'] ??
            (metadata is Map ? metadata['state'] : null) ??
            '')
        .toString();
    final state = normalizeState(rawState);

    // 保险：某些响应可能只给 done:true 而不给 state（或 state 字段被裁掉）。
    // 这时若已有结果就直接按成功处理，避免再次退化成「永远当成还在跑」。
    final doneFlag = body['done'] == true;

    // 结果容器：优先 response，其次 metadata.output，最后兼容 SDK 的 dest
    final containers = <dynamic>[
      body['response'],
      metadata is Map ? metadata['output'] : null,
      body['dest'],
    ];

    List<dynamic>? items;
    String? responsesFile;
    for (final c in containers) {
      if (c is! Map) continue;
      final found = _inlinedList(c);
      if (found != null && found.isNotEmpty) {
        items = found;
        break;
      }
      final f = c['responsesFile'] ?? c['responses_file'] ?? c['fileName'];
      if (f != null && f.toString().isNotEmpty) responsesFile ??= f.toString();
    }

    final images = <BatchImageRef>[];
    final errors = <String>[];

    // 官方标准：每条内联请求可带 metadata.key，响应会原样回传。
    // 若服务端乱序返回，按 key 末尾序号排序，保证图片顺序与请求一致。
    final ordered = <({Map item, String? key})>[];
    for (final item in items ?? const <dynamic>[]) {
      if (item is! Map) continue;
      final meta = item['metadata'];
      final key = meta is Map ? meta['key']?.toString() : null;
      ordered.add((item: item, key: key));
    }
    if (ordered.isNotEmpty && ordered.every((e) => _keyIndex(e.key) != null)) {
      ordered.sort((a, b) => _keyIndex(a.key)!.compareTo(_keyIndex(b.key)!));
    }

    for (final e in ordered) {
      final item = e.item;
      final err = item['error'];
      if (err != null) {
        final msg = err is Map ? (err['message'] ?? err.toString()) : err;
        errors.add(msg.toString());
        continue;
      }
      _collectImages(item['response'] ?? item, images);
    }

    final isTerminal = state == 'JOB_STATE_SUCCEEDED' ||
        state == 'JOB_STATE_FAILED' ||
        state == 'JOB_STATE_CANCELLED' ||
        state == 'JOB_STATE_EXPIRED';

    // state 缺失但 done:true 且确实拿到了结果 → 视为成功，绝不空手顺延
    final synthesizedSuccess =
        state.isEmpty && doneFlag && (images.isNotEmpty || responsesFile != null);

    return BatchOperationResult(
      state: synthesizedSuccess ? 'JOB_STATE_SUCCEEDED' : state,
      isTerminal: isTerminal || synthesizedSuccess,
      images: images,
      itemErrors: errors,
      responsesFile: responsesFile,
    );
  }

  /// 在容器里找 inline 结果数组，兼容三种形状：
  /// - `{"inlinedResponses": {"inlinedResponses": [...]}}`（REST 双嵌套）
  /// - `{"inlinedResponses": [...]}`（简化/旧形状）
  /// - `{"inlined_responses": [...]}`（snake_case 兜底）
  static List<dynamic>? _inlinedList(Map container) {
    final node = container['inlinedResponses'] ??
        container['inlined_responses'] ??
        container['inlinedResponsesBatch'];
    if (node == null) return null;
    if (node is List) return node;
    if (node is Map) {
      final inner = node['inlinedResponses'] ?? node['inlined_responses'];
      if (inner is List) return inner;
      if (inner is Map) {
        final deeper = inner['inlinedResponses'];
        if (deeper is List) return deeper;
      }
    }
    return null;
  }

  /// 深度遍历取 inlineData 图片，跳过 thought 思考过程产出的临时图。
  static void _collectImages(dynamic node, List<BatchImageRef> out) {
    if (node is List) {
      for (final e in node) {
        _collectImages(e, out);
      }
      return;
    }
    if (node is! Map) return;

    // 带 thought=true 的 part 是思考中间产物，不能当成品图
    if (node['thought'] == true) return;

    for (final entry in node.entries) {
      final k = entry.key.toString();
      final v = entry.value;
      if ((k == 'inlineData' || k == 'inline_data') && v is Map) {
        final data = v['data'];
        if (data is String && data.isNotEmpty) {
          final mime =
              (v['mimeType'] ?? v['mime_type'] ?? 'image/png').toString();
          // 只收图片，音频/文本等跳过
          if (mime.startsWith('image/')) {
            out.add(BatchImageRef(b64: data, mime: mime));
            continue;
          }
        }
      }
      if (v is Map || v is List) _collectImages(v, out);
    }
  }
}

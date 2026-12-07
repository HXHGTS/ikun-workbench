import 'models.dart';

/// Batch 的唯一策略口（纯 Dart，不依赖 Flutter / 网络 / 数据库，可单测实跑）。
///
/// 口径铁律：
/// - Batch 只走 Gemini 官方接口，提交与收图**一律**用 [BatchPolicy.geminiBase]，
///   不读用户本地配置的 baseUrl，也不看当前选中的是哪个平台；
/// - API Key **一律**取 [BatchPolicy.geminiKeyOf]，切平台后点收图不会用错 Key。

/// Gemini 官方 Key 缺失（或为空）时的专用异常：
/// 不发请求、不落 failed、不动提醒排期，让用户先补 Key 再收。
class BatchKeyMissingException implements Exception {
  @override
  String toString() => '未填写 Gemini 官方 Key，无法收图（Batch 只走 Gemini 官方接口）';
}

class BatchPolicy {
  /// Batch 提交与收图共用的官方根地址（等于 [kGeminiOfficialBase]）。
  static const String geminiBase = kGeminiOfficialBase;

  /// 唯一的 Key 取值入口：只认 Gemini 平台配置，与当前选中平台无关。
  static String geminiKeyOf(Map<ProviderId, ProviderConfig> platforms) =>
      (platforms[ProviderId.gemini]?.key ?? '').trim();

  /// 凭据类错误（Key 错 / 无权限）：既不能当网络抖动顺延，也不能把任务判死。
  static bool isCredentialError(String msg) {
    final m = msg.toLowerCase();
    const marks = <String>[
      'api_key_invalid',
      'api key not valid',
      'invalid api key',
      'permission_denied',
      'unauthenticated',
      'http 401',
      'http 403',
      'status: 401',
      'status: 403',
    ];
    return marks.any(m.contains);
  }

  /// 网络 / 代理类错误：顺延到下一个整数倍提醒点，等用户开好代理再试。
  static bool isNetworkError(String msg) =>
      msg.contains('Socket') ||
      msg.contains('proxy') ||
      msg.contains('timeout') ||
      msg.contains('连接') ||
      msg.contains('Connection');
}

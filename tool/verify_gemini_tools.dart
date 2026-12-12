// 纯 Dart 校验：Gemini 自带工具（google_search / url_context）构造与决策。
// 用法：dart run tool/verify_gemini_tools.dart
import 'dart:io';

import '../lib/core/gemini_tools.dart';

int _fail = 0;

void check(String name, bool ok, [String? detail]) {
  if (ok) {
    stdout.writeln('  ✅ $name${detail == null ? '' : ' → $detail'}');
  } else {
    _fail++;
    stdout.writeln('  ❌ $name${detail == null ? '' : ' → $detail'}');
  }
}

void main() {
  stdout.writeln('[1] Interactions 格式（snake_case + type 判别）');
  final inter = GeminiTools.forInteraction(webSearch: true, urlContext: true);
  check('返回 2 个工具', inter.length == 2, '${inter.length}');
  check('google_search 用 {"type":"google_search"}',
      inter[0]['type'] == 'google_search');
  check('url_context 用 {"type":"url_context"}', inter[1]['type'] == 'url_context');
  check('只开搜索时仅 1 个',
      GeminiTools.forInteraction(webSearch: true, urlContext: false).length == 1);
  check('全关时为空数组',
      GeminiTools.forInteraction(webSearch: false, urlContext: false).isEmpty);

  stdout.writeln('[2] 经典 :generateContent 格式（camelCase 键）');
  final gen = GeminiTools.forGenerateContent(webSearch: true, urlContext: true);
  check('返回 2 个工具', gen.length == 2);
  check('googleSearch 是顶层键', gen[0].containsKey('googleSearch'));
  check('urlContext 是顶层键', gen[1].containsKey('urlContext'));
  check('不含 type 判别字段', !gen[0].containsKey('type'));
  check('全关时为空数组',
      GeminiTools.forGenerateContent(webSearch: false, urlContext: false).isEmpty);

  stdout.writeln('[3] 模型支持白名单');
  check('gemini-nano-banana-2.1 支持', GeminiTools.supportsWebSearch('gemini-nano-banana-2.1'));
  check('gemini-3-pro-image 支持', GeminiTools.supportsWebSearch('gemini-3-pro-image'));
  check('gemini-3.1-flash-image 支持', GeminiTools.supportsWebSearch('gemini-3.1-flash-image'));
  check('带 -preview 后缀也支持',
      GeminiTools.supportsWebSearch('gemini-3-pro-image-preview'));
  check('gemini-2.5-flash-image 不支持（已弃用，避免 400）',
      !GeminiTools.supportsWebSearch('gemini-2.5-flash-image'));
  check('imagen 不支持', !GeminiTools.supportsWebSearch('imagen-4.0-generate-001'));
  check('空模型名不支持', !GeminiTools.supportsWebSearch('  '));
  check('大小写不敏感', GeminiTools.supportsWebSearch('GEMINI-3-PRO-IMAGE'));

  stdout.writeln('[4] URL 检测');
  check('http 链接被识别', GeminiTools.containsUrl('总结 https://a.com/x 的内容'));
  check('https 链接被识别', GeminiTools.containsUrl('见 https://b.cn/y'));
  check('纯文本不误判', !GeminiTools.containsUrl('画一只猫'));
  check('空串不误判', !GeminiTools.containsUrl(''));
  check('计数：2 个链接', GeminiTools.countUrls('https://a.com 和 https://b.com') == 2);
  check('计数：0 个链接', GeminiTools.countUrls('无链接') == 0);
  check('计数：3 个链接',
      GeminiTools.countUrls('https://a.com https://b.com https://c.com') == 3);

  stdout.writeln('[5] 综合决策 decide()');
  // 开关开 + 模型支持 + 有链接 → 两者都挂
  final d1 = GeminiTools.decide(
      model: 'gemini-nano-banana-2.1',
      prompt: '参考 https://example.com 画一张信息图',
      webSearchEnabled: true);
  check('开关开+支持+有链接 → 搜索+读网页', d1.webSearch && d1.urlContext);

  // 开关开 + 模型支持 + 无链接 → 只挂搜索
  final d2 = GeminiTools.decide(
      model: 'gemini-nano-banana-2.1',
      prompt: '画今天的东京天气',
      webSearchEnabled: true);
  check('无链接时不挂 url_context', d2.webSearch && !d2.urlContext);

  // 开关关 + 有链接 → 仍挂 url_context（读网页不需要搜索计费）
  final d3 = GeminiTools.decide(
      model: 'gemini-nano-banana-2.1',
      prompt: '总结 https://example.com',
      webSearchEnabled: false);
  check('开关关闭时仍按需读网页', !d3.webSearch && d3.urlContext);

  // 开关开但模型不支持 → 不挂搜索
  final d4 = GeminiTools.decide(
      model: 'gemini-2.5-flash-image',
      prompt: '画只猫',
      webSearchEnabled: true);
  check('模型不支持时强制不挂搜索', !d4.webSearch);
  check('模型不支持但仍无链接 → 都不挂', !d4.webSearch && !d4.urlContext);

  stdout.writeln('[6] 默认值安全');
  // 默认应当关闭：避免用户无意间产生按次计费
  check('supportsWebSearch 对空输入返回 false，默认不花冤枉钱',
      GeminiTools.supportsWebSearch('') == false);

  stdout.writeln(_fail == 0 ? '\n结果：全部通过 ✅' : '\n结果：$_fail 项失败 ❌');
  exit(_fail == 0 ? 0 : 1);
}

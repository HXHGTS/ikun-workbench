// 纯 Dart 校验：Grounding with Google Image Search 的请求格式与来源解析。
// 用法：dart run tool/verify_image_search.dart
import 'dart:convert';
import 'dart:io';

import '../lib/core/gemini_tools.dart';
import '../lib/core/grounding_sources.dart';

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
  stdout.writeln('[1] 图片搜索模型白名单（官方 Preview 仅 3 个）');
  check('gemini-nano-banana-3 支持', GeminiTools.supportsImageSearch('gemini-nano-banana-3'));
  check('gemini-nano-banana-2.1 支持', GeminiTools.supportsImageSearch('gemini-nano-banana-2.1'));
  check('gemini-3.1-flash-image 支持', GeminiTools.supportsImageSearch('gemini-3.1-flash-image'));
  check('带 -preview 后缀仍支持',
      GeminiTools.supportsImageSearch('gemini-3.1-flash-image-preview'));
  check('gemini-3-pro-image 不支持图搜（只在 web 白名单）',
      !GeminiTools.supportsImageSearch('gemini-3-pro-image'));
  check('gemini-2.5-flash-image 不支持',
      !GeminiTools.supportsImageSearch('gemini-2.5-flash-image'));
  check('imagen 不支持', !GeminiTools.supportsImageSearch('imagen-4.0-generate-001'));
  check('空串不支持', !GeminiTools.supportsImageSearch(''));

  stdout.writeln('[2] Interactions 格式：search_types 数组');
  final i1 = GeminiTools.forInteraction(
      webSearch: true, urlContext: false, imageSearch: true);
  check('只产出 1 个 google_search 工具', i1.length == 1, '${i1.length}');
  check('type 为 google_search', i1[0]['type'] == 'google_search');
  final t1 = i1[0]['search_types'] as List;
  check('search_types 含 web_search', t1.contains('web_search'));
  check('search_types 含 image_search', t1.contains('image_search'));

  final i2 = GeminiTools.forInteraction(
      webSearch: false, urlContext: false, imageSearch: true);
  final t2 = i2[0]['search_types'] as List;
  check('仅图搜时只有 image_search', t2.length == 1 && t2[0] == 'image_search');

  stdout.writeln('[3] :generateContent 格式：searchTypes 对象');
  final g1 = GeminiTools.forGenerateContent(
      webSearch: true, urlContext: false, imageSearch: true);
  final gs = g1[0]['googleSearch'] as Map;
  final st = gs['searchTypes'] as Map;
  check('imageSearch 键存在', st.containsKey('imageSearch'));
  check('webSearch 键存在', st.containsKey('webSearch'));
  check('imageSearch 是空对象（官方要求 {}）', (st['imageSearch'] as Map).isEmpty);

  final g2 = GeminiTools.forGenerateContent(
      webSearch: false, urlContext: false, imageSearch: true);
  final st2 = (g2[0]['googleSearch'] as Map)['searchTypes'] as Map;
  check('仅图搜时 searchTypes 只有 imageSearch',
      st2.length == 1 && st2.containsKey('imageSearch'));

  // 只开 web search 时保持最简形态
  final g3 = GeminiTools.forGenerateContent(
      webSearch: true, urlContext: false, imageSearch: false);
  check('只开网页搜索时 googleSearch 为 {}',
      (g3[0]['googleSearch'] as Map).isEmpty);

  stdout.writeln('[4] interactions 与 generateContent 格式不可混用（防回归）');
  check('Interactions 用 search_types（下划线）',
      i1[0].containsKey('search_types') && !i1[0].containsKey('searchTypes'));
  check('generateContent 用 searchTypes（驼峰）',
      gs.containsKey('searchTypes') && !gs.containsKey('search_types'));

  stdout.writeln('[5] decide() 图搜决策');
  final d1 = GeminiTools.decide(
      model: 'gemini-3.1-flash-image',
      prompt: '画一张当前东京塔的样子',
      webSearchEnabled: false,
      imageSearchEnabled: true);
  check('开关开+支持 → 挂图搜', d1.imageSearch);
  check('未开 web 时不挂网页搜索', !d1.webSearch);

  final d2 = GeminiTools.decide(
      model: 'gemini-3-pro-image',
      prompt: 'p',
      webSearchEnabled: true,
      imageSearchEnabled: true);
  check('模型不在图搜白名单 → 强制不挂', !d2.imageSearch);
  check('但 web 搜索仍可挂（在 web 白名单）', d2.webSearch);

  final d3 = GeminiTools.decide(
      model: 'gemini-nano-banana-3',
      prompt: 'p',
      webSearchEnabled: false,
      imageSearchEnabled: false);
  check('默认全关', !d3.imageSearch && !d3.webSearch);

  stdout.writeln('[6] 来源解析：:generateContent 形态');
  final genBody = jsonDecode('''
  {"candidates":[{"content":{"parts":[{"text":"ok"}]},"groundingMetadata":{
    "webSearchQueries":["tokyo tower"],
    "imageSearchQueries":["tokyo tower exterior"],
    "groundingChunks":[
      {"image":{"sourceUri":"https://example.com/page-a","imageUri":"https://img.example.com/a.jpg","title":"Example A","domain":"example.com"}},
      {"web":{"uri":"https://example.com/b","title":"B","domain":"example.com"}}
    ]}}]}
  ''');
  final r1 = GroundingParser.parse(genBody);
  check('抽到 1 条 web 查询', r1.webSearchQueries.length == 1, r1.webSearchQueries.join(','));
  check('抽到 1 条图搜查询', r1.imageSearchQueries.length == 1);
  check('抽到 2 条来源', r1.sources.length == 2, '${r1.sources.length}');
  check('图源 clickableUri 指向网页而非图片直链',
      r1.sources[0].clickableUri == 'https://example.com/page-a',
      r1.sources[0].clickableUri);
  check('图源保留 imageUri 供缩略展示',
      r1.sources[0].imageUri == 'https://img.example.com/a.jpg');
  check('图源被标记 isImage', r1.sources[0].isImage);
  check('网页源 clickableUri 正确', r1.sources[1].clickableUri == 'https://example.com/b');
  check('有可署名来源', r1.hasAttribution);

  stdout.writeln('[7] 来源解析：Interactions steps 形态');
  final interBody = jsonDecode('''
  {"id":"v1_x","steps":[
    {"type":"google_search_call","arguments":{"queries":["tokyo"]}},
    {"type":"model_output","content":[{"type":"image","data":"QUJD"}]}
  ],"groundingMetadata":{"imageSearchQueries":["tokyo tower"],
    "groundingChunks":[{"image":{"sourceUri":"https://ex.com/p","imageUri":"https://ex.com/i.jpg"}}]}}
  ''');
  final r2 = GroundingParser.parse(interBody);
  check('从 Interactions 顶层 metadata 抽到来源', r2.sources.length == 1);
  check('图搜查询被识别', r2.imageSearchQueries.first == 'tokyo tower');

  stdout.writeln('[8] 无接地时不误报');
  final plain = jsonDecode('{"candidates":[{"content":{"parts":[{"text":"hi"}]}}]}');
  final r3 = GroundingParser.parse(plain);
  check('无来源', r3.sources.isEmpty);
  check('标记 isEmpty', r3.isEmpty);
  check('无署名需求', !r3.hasAttribution);

  stdout.writeln('[9] 畸形输入不崩');
  check('null 安全', GroundingParser.parse(null).isEmpty);
  check('字符串安全', GroundingParser.parse('oops').isEmpty);
  check('空 map 安全', GroundingParser.parse({}).isEmpty);
  check('深嵌套不无限递归', GroundingParser.parse({'a': {'b': {'c': {'d': {}}}}}).isEmpty);

  stdout.writeln(_fail == 0 ? '\n结果：全部通过 ✅' : '\n结果：$_fail 项失败 ❌');
  exit(_fail == 0 ? 0 : 1);
}

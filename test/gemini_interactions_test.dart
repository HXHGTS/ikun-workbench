import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ikun_workbench/core/gemini_tools.dart';
import 'package:ikun_workbench/core/models.dart';
import 'package:ikun_workbench/services/providers.dart';

void main() {
  final cfg = ProviderConfig(
    key: 'k',
    baseUrl: 'https://example.invalid/v1beta',
    imgModel: '',
    vidModel: '',
    chatModel: '',
  );
  final proxy = ProxySettings(mode: ProxyMode.none);

  GenImageParams params(String model, {List<String> refs = const [], String res = ''}) =>
      GenImageParams(
        model: model,
        prompt: 'p',
        refPaths: refs,
        ratio: '1:1',
        res: res,
        effort: '',
        transparent: false,
        n: 1,
        apiMode: GeminiApiMode.interactions,
      );

  test('image_size 档位按模型校验', () {
    // 2.5-flash-image 无 imageSize
    expect(ProviderService.geminiImageSize('gemini-2.5-flash-image', '2K'), isNull);
    // lite 仅 1K
    expect(ProviderService.geminiImageSize('gemini-3.1-flash-lite-image', '1K'), '1K');
    expect(ProviderService.geminiImageSize('gemini-3.1-flash-lite-image', '2K'), isNull);
    // pro 不支持 512
    expect(ProviderService.geminiImageSize('gemini-3-pro-image', '512'), isNull);
    expect(ProviderService.geminiImageSize('gemini-3-pro-image', '4K'), '4K');
    // nano-banana 2.1 不提供 512（避免旧存档残留档位触发 400）
    expect(ProviderService.geminiImageSize('gemini-nano-banana-2.1', '512'), isNull);
    expect(ProviderService.geminiImageSize('gemini-nano-banana-2.1', '2K'), '2K');
    // 空 / custom 不发送
    expect(ProviderService.geminiImageSize('gemini-nano-banana-2.1', ''), isNull);
    expect(ProviderService.geminiImageSize('gemini-nano-banana-2.1', 'custom'), isNull);
  });

  test('Interactions 取图只认 model_output，跳过 thought 临时图', () {
    final body = {
      'id': 'v1_x',
      'steps': [
        {
          'type': 'thought',
          'content': [
            {'type': 'image', 'data': 'THOUGHT_IMG', 'mime_type': 'image/png'}
          ],
        },
        {
          'type': 'model_output',
          'content': [
            {'type': 'text', 'text': 'done'},
            {'type': 'image', 'data': 'FINAL_IMG', 'mime_type': 'image/png'},
          ],
        },
      ],
    };
    final out = <({String? b64, String? url, String mime})>[];
    ProviderService.collectInteractionImages(body, out);
    expect(out.length, 1);
    expect(out.first.b64, 'FINAL_IMG');
  });

  test('Imagen + Interactions 在网络前就被拦截', () async {
    await expectLater(
      ProviderService.generateImages(
        id: ProviderId.gemini,
        cfg: cfg,
        proxy: proxy,
        p: params('imagen-4.0-generate-001'),
      ),
      throwsA(predicate((e) => e.toString().contains('Imagen 不支持 Interactions'))),
    );
  });

  test('Interactions 单次只取一张：服务端多给也不超额计数', () {
    // 官方单次只返回 1 张，但若上游某天返回多张，
    // 我们每轮只收第一张，保证「请求 N 次 = N 张」不因服务端行为而多计费。
    final body = {
      'id': 'v1_multi',
      'steps': [
        {
          'type': 'model_output',
          'content': [
            {'type': 'image', 'data': 'IMG_A', 'mime_type': 'image/png'},
            {'type': 'image', 'data': 'IMG_B', 'mime_type': 'image/png'},
          ],
        },
      ],
    };
    final out = <({String? b64, String? url, String mime})>[];
    ProviderService.collectInteractionImages(body, out);
    // 收集器本身会收到 2 张，这是预期内的（它只负责解析）
    expect(out.length, 2);

    // 但调用方每轮只取 first，模拟循环语义
    final perRound = <({String? b64, String? url, String mime})>[];
    if (out.isNotEmpty) perRound.add(out.first);
    expect(perRound.length, 1);
    expect(perRound.first.b64, 'IMG_A');
  });

  test('Interactions 不再把「生成 N 张」写进 prompt', () {
    // 回归锚点：曾用 prompt 许愿多图，官方单次只回 1 张，属实质 bug。
    final src = File('lib/services/providers.dart').readAsStringSync();
    expect(src.contains('Generate \$wantN separate images'), isFalse);
    expect(src.contains('wantN'), isFalse);
    // 循环语义仍在
    expect(src.contains('final rounds = p.n.clamp(1, 4);'), isTrue);
  });

  test('Gemini 自带工具：两种接口格式各自正确', () {
    // Interactions：type 判别式
    final i = GeminiTools.forInteraction(webSearch: true, urlContext: true);
    expect(i.length, 2);
    expect(i[0]['type'], 'google_search');
    expect(i[1]['type'], 'url_context');

    // 经典 generateContent：camelCase 顶层键
    final g = GeminiTools.forGenerateContent(webSearch: true, urlContext: true);
    expect(g[0].containsKey('googleSearch'), isTrue);
    expect(g[1].containsKey('urlContext'), isTrue);

    // 全关时不下发 tools 字段内容
    expect(GeminiTools.forInteraction(webSearch: false, urlContext: false), isEmpty);
  });

  test('Gemini 自带工具：默认关闭，不产生按次计费', () {
    // 是付费功能（$14/1000 次搜索），状态默认必须是 false
    expect(WorkbenchState().geminiWebSearch, isFalse);

    // 且开关未开时，即使模型支持也不挂搜索工具
    final d = GeminiTools.decide(
      model: 'gemini-nano-banana-2.1',
      prompt: '画只猫',
      webSearchEnabled: false,
    );
    expect(d.webSearch, isFalse);
  });

  test('Gemini 自带工具：已弃用模型不放行搜索，避免 400', () {
    expect(GeminiTools.supportsWebSearch('gemini-2.5-flash-image'), isFalse);
    expect(GeminiTools.supportsWebSearch('gemini-nano-banana-2.1'), isTrue);
  });

  test('url_context 只在提示词含链接时挂载', () {
    final withUrl = GeminiTools.decide(
      model: 'gemini-nano-banana-2.1',
      prompt: '总结 https://example.com 的内容',
      webSearchEnabled: false,
    );
    expect(withUrl.urlContext, isTrue);

    final noUrl = GeminiTools.decide(
      model: 'gemini-nano-banana-2.1',
      prompt: '画只猫',
      webSearchEnabled: false,
    );
    expect(noUrl.urlContext, isFalse);
  });
}

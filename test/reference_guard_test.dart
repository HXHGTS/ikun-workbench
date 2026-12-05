import 'package:flutter_test/flutter_test.dart';
import 'package:ikun_workbench/core/models.dart';
import 'package:ikun_workbench/services/providers.dart';

void main() {
  final cfg = ProviderConfig(key: 'test', baseUrl: 'https://example.invalid', imgModel: '', vidModel: '', chatModel: '');
  final proxy = ProxySettings(mode: ProxyMode.none);
  GenImageParams params(String model, List<String> refs) => GenImageParams(
        model: model, prompt: 'test', refPaths: refs, ratio: '1:1',
        res: '', effort: '', transparent: false, n: 1,
      );

  test('Imagen with reference fails before network access', () async {
    await expectLater(
      ProviderService.generateImages(id: ProviderId.gemini, cfg: cfg, proxy: proxy, p: params('imagen-4.0', ['ref.png'])),
      throwsA(predicate((e) => e.toString().contains('不支持当前参考图'))),
    );
  });
  test('AIHubMix non-Gemini multiple references fail before network access', () async {
    await expectLater(
      ProviderService.generateImages(id: ProviderId.aihubmix, cfg: cfg, proxy: proxy, p: params('gpt-image-1', ['a.png', 'b.png'])),
      throwsA(predicate((e) => e.toString().contains('仅支持一张参考图'))),
    );
  });
}

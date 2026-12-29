import 'package:flutter_test/flutter_test.dart';
import 'package:ikun_workbench/services/astraflow_extra.dart';

void main() {
  const ref = 'data:image/png;base64,YQ==';
  test('Grok generation and edit use distinct endpoints', () {
    final generated = buildAstraFlowExtraImageRequest(
      model: 'grok-imagine-image', prompt: 'cat', ratio: '16:9', res: '2K', n: 2,
    );
    expect(generated.path, '/images/generations');
    expect(generated.body, {'model': 'grok-imagine-image', 'prompt': 'cat', 'n': 2, 'aspect_ratio': '16:9', 'size': '2k'});
    final edit = buildAstraFlowExtraImageRequest(
      model: 'grok-imagine-image-quality', prompt: 'edit', references: [ref, ref],
    );
    expect(edit.path, '/images/edits');
    expect(edit.body['images'], [ref, ref]);
    expect(edit.body.containsKey('image'), isFalse);
  });
  test('MiniMax edit retains required image and multiple references', () {
    final request = buildAstraFlowExtraImageRequest(
      model: 'minimax-h3-image', prompt: 'edit', references: [ref, ref], ratio: '3:4', res: '4K', n: 3,
    );
    expect(request.path, '/images/edits');
    expect(request.body['image'], ref);
    expect(request.body['images'], [ref, ref]);
    expect(request.body['area'], '4K');
    expect(request.body['aspect_ratio'], '3:4');
    expect(request.body['n'], 3);
    expect(buildAstraFlowExtraImageRequest(model: 'minimax-h3-image', prompt: 'x', wh: [1024, 1024], res: 'custom').body['size'], '1024x1024');
  });
  test('Flux strips data URL prefix and uses numbered fields', () {
    final request = buildAstraFlowExtraImageRequest(
      model: 'flux-kontext-pro', prompt: 'edit', references: [ref, ref], ratio: '21:9',
    );
    expect(request.path, '/flux-kontext-pro');
    expect(request.body, {'prompt': 'edit', 'aspect_ratio': '21:9', 'input_image': 'YQ==', 'input_image_2': 'YQ=='});
  });
  test('rejects unsupported and malformed inputs', () {
    void fails(AstraFlowExtraRequest Function() f) => expect(f, throwsArgumentError);
    fails(() => buildAstraFlowExtraImageRequest(model: 'MiniMax-H3', prompt: 'x'));
    fails(() => buildAstraFlowExtraImageRequest(model: 'flux-kontext-pro', prompt: ' '));
    fails(() => buildAstraFlowExtraImageRequest(model: 'flux-kontext-pro', prompt: 'x', references: ['data:image/png;base64,@@']));
    fails(() => buildAstraFlowExtraImageRequest(model: 'flux-kontext-pro', prompt: 'x', references: List.filled(5, ref)));
    fails(() => buildAstraFlowExtraImageRequest(model: 'flux-kontext-pro', prompt: 'x', ratio: '3:1'));
    fails(() => buildAstraFlowExtraImageRequest(model: 'flux-kontext-pro', prompt: 'x', n: 2));
    fails(() => buildAstraFlowExtraImageRequest(model: 'grok-imagine-image', prompt: 'x', transparent: true));
    fails(() => buildAstraFlowExtraImageRequest(model: 'minimax-h3-image', prompt: 'x', wh: [100, 100], ratio: '1:1'));
    fails(() => buildAstraFlowExtraImageRequest(model: 'grok-imagine-image', prompt: 'x', res: '4K'));
    fails(() => buildAstraFlowExtraImageRequest(model: 'minimax-h3-image', prompt: 'x', webSearch: true));
  });
}

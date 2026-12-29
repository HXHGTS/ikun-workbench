import 'package:flutter_test/flutter_test.dart';
import 'package:ikun_workbench/services/astraflow_wan.dart';

void main() {
  test('text request preserves documented optional values', () {
    expect(
      buildAstraFlowWanImageRequest(
        model: 'wan2.7-image-pro', prompt: 'hello', size: '4K',
        n: 4, seed: 0, watermark: false, thinkingMode: true,
      ),
      {'model': 'wan2.7-image-pro', 'prompt': 'hello', 'size': '4K',
       'n': 4, 'seed': 0, 'watermark': false, 'thinking_mode': true},
    );
  });

  test('single and multiple references use the correct fields', () {
    expect(buildAstraFlowWanImageRequest(model: 'wan2.7-image',
        referenceImages: ['abc'])['image'], 'abc');
    final refs = ['a', 'b'];
    final body = buildAstraFlowWanImageRequest(model: 'wan2.7-image',
        referenceImages: refs, size: '2048x1024', ratio: '2:1');
    refs.add('c');
    expect(body['images'], ['a', 'b']);
    expect(body.containsKey('image'), isFalse);
  });

  test('validates input and unsupported features', () {
    expect(() => buildAstraFlowWanImageRequest(model: 'other', prompt: 'x'), throwsArgumentError);
    expect(() => buildAstraFlowWanImageRequest(model: 'wan2.7-image'), throwsArgumentError);
    expect(() => buildAstraFlowWanImageRequest(model: 'wan2.7-image', prompt: ' '), throwsArgumentError);
    expect(() => buildAstraFlowWanImageRequest(model: 'wan2.7-image', referenceImages: List.filled(10, 'x')), throwsArgumentError);
    expect(() => buildAstraFlowWanImageRequest(model: 'wan2.7-image', referenceImages: ['']), throwsArgumentError);
    expect(() => buildAstraFlowWanImageRequest(model: 'wan2.7-image', prompt: 'x', transparent: true), throwsUnsupportedError);
    expect(() => buildAstraFlowWanImageRequest(model: 'wan2.7-image', referenceImages: ['x'], thinkingMode: true), throwsUnsupportedError);
    expect(() => buildAstraFlowWanImageRequest(model: 'wan2.7-image', prompt: 'x', n: 5), throwsRangeError);
    expect(() => buildAstraFlowWanImageRequest(model: 'wan2.7-image', prompt: 'x', seed: -1), throwsArgumentError);
  });

  test('validates size limits and aspect ratios', () {
    expect(() => buildAstraFlowWanImageRequest(model: 'wan2.7-image', prompt: 'x', size: '4K'), throwsArgumentError);
    expect(() => buildAstraFlowWanImageRequest(model: 'wan2.7-image-pro', referenceImages: ['x'], size: '4K'), throwsArgumentError);
    expect(() => buildAstraFlowWanImageRequest(model: 'wan2.7-image', prompt: 'x', size: '768*768'), returnsNormally);
    expect(() => buildAstraFlowWanImageRequest(model: 'wan2.7-image', prompt: 'x', size: '767*768'), throwsArgumentError);
    expect(() => buildAstraFlowWanImageRequest(model: 'wan2.7-image', prompt: 'x', size: '4096*4096'), throwsArgumentError);
    expect(() => buildAstraFlowWanImageRequest(model: 'wan2.7-image-pro', prompt: 'x', size: '4096*4096'), returnsNormally);
    expect(() => buildAstraFlowWanImageRequest(model: 'wan2.7-image', prompt: 'x', size: '8192*1024'), throwsArgumentError);
    expect(() => buildAstraFlowWanImageRequest(model: 'wan2.7-image', prompt: 'x', size: '2400*300', ratio: '8:1'), returnsNormally);
    expect(() => buildAstraFlowWanImageRequest(model: 'wan2.7-image', prompt: 'x', size: '2400*300', ratio: '1:1'), throwsArgumentError);
    expect(() => buildAstraFlowWanImageRequest(model: 'wan2.7-image', prompt: 'x', ratio: '16:9'), throwsUnsupportedError);
    expect(() => buildAstraFlowWanImageRequest(model: 'wan2.7-image', prompt: 'x', ratio: '0:1'), throwsArgumentError);
    expect(() => buildAstraFlowWanImageRequest(model: 'wan2.7-image', prompt: 'x', ratio: '9:1'), throwsArgumentError);
  });
}

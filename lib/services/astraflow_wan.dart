/// Pure request-body builder for the synchronous ModelVerse Wan 2.7 API.
///
/// https://astraflow.scloudsg.com/docs/modelverse/api_doc/image_api/Wan-AI-Wan2.7-Image
/// Does not send requests, upload files, decode images, or implement async tasks
/// or sequential generation. URL accessibility and actual image format,
/// transparency, dimensions and file size must be checked by the caller.
/// There is no documented transparent-output or aspect-ratio request field.
const astraFlowWanImageEndpoint = '/v1/images/generations';

Map<String, dynamic> buildAstraFlowWanImageRequest({
  required String model,
  String? prompt,
  List<String> referenceImages = const [],
  String? size,
  String? ratio,
  bool transparent = false,
  int? n,
  int? seed,
  bool? watermark,
  bool? thinkingMode,
}) {
  if (model != 'wan2.7-image' && model != 'wan2.7-image-pro') {
    throw ArgumentError.value(model, 'model', 'Unsupported Wan image model');
  }
  if (prompt != null && prompt.trim().isEmpty) {
    throw ArgumentError.value(prompt, 'prompt', 'Must not be blank');
  }
  if (referenceImages.length > 9 ||
      referenceImages.any((image) => image.trim().isEmpty)) {
    throw ArgumentError.value(referenceImages, 'referenceImages',
        'Provide at most nine non-empty image URLs or Base64 strings');
  }
  if (prompt == null && referenceImages.isEmpty) {
    throw ArgumentError('A prompt or at least one reference image is required');
  }
  if (transparent) {
    throw UnsupportedError('Transparent output is not documented for Wan 2.7');
  }
  if (thinkingMode == true && referenceImages.isNotEmpty) {
    throw UnsupportedError('thinking_mode is ineffective with reference images');
  }
  if (n != null && (n < 1 || n > 4)) {
    throw RangeError.range(n, 1, 4, 'n');
  }
  if (seed != null && seed < 0) {
    throw ArgumentError.value(seed, 'seed', 'Must be non-negative');
  }
  final ratioMatch = ratio == null
      ? null
      : RegExp(r'^(\d+):(\d+)$').firstMatch(ratio);
  if (ratio != null && ratioMatch == null) {
    throw ArgumentError.value(ratio, 'ratio', 'Expected positive width:height');
  }
  final rw = ratioMatch == null ? null : int.tryParse(ratioMatch[1]!);
  final rh = ratioMatch == null ? null : int.tryParse(ratioMatch[2]!);
  if (ratio != null &&
      (rw == null || rh == null || rw == 0 || rh == 0 ||
          rw > rh * 8 || rh > rw * 8)) {
    throw ArgumentError.value(ratio, 'ratio', 'Must be between 1:8 and 8:1');
  }
  final effectiveSize = size ?? '2K';
  final tier = const {'1K', '2K', '4K'}.contains(effectiveSize);
  if (tier) {
    if (effectiveSize == '4K' &&
        (model != 'wan2.7-image-pro' || referenceImages.isNotEmpty)) {
      throw ArgumentError.value(size, 'size', '4K requires Pro text-to-image');
    }
    if (ratio != null && (referenceImages.isNotEmpty || rw != rh)) {
      throw UnsupportedError('Use explicit pixel size to specify a ratio');
    }
  } else {
    final match = RegExp(r'^(\d+)[*x](\d+)$').firstMatch(effectiveSize);
    final width = match == null ? null : int.tryParse(match[1]!);
    final height = match == null ? null : int.tryParse(match[2]!);
    if (width == null || height == null || width == 0 || height == 0 ||
        width > height * 8 || height > width * 8) {
      throw ArgumentError.value(size, 'size', 'Invalid dimensions or aspect ratio');
    }
    final pixels = width * height;
    final maxSide = model == 'wan2.7-image-pro' && referenceImages.isEmpty
        ? 4096
        : 2048;
    if (pixels < 768 * 768 || pixels > maxSide * maxSide) {
      throw ArgumentError.value(size, 'size', 'Pixel count is outside the model limits');
    }
    if (ratio != null && width * rh! != height * rw!) {
      throw ArgumentError.value(ratio, 'ratio', 'Does not match size');
    }
  }
  return <String, dynamic>{
    'model': model,
    if (prompt != null) 'prompt': prompt,
    if (referenceImages.length == 1) 'image': referenceImages.single,
    if (referenceImages.length > 1) 'images': List<String>.of(referenceImages),
    if (size != null) 'size': size,
    if (n != null) 'n': n,
    if (seed != null) 'seed': seed,
    if (watermark != null) 'watermark': watermark,
    if (thinkingMode != null) 'thinking_mode': thinkingMode,
  };
}

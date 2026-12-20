import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:image/image.dart' as img;

import '../core/image_limits.dart';
import 'image_cleanup_pixels.dart';

export '../core/image_limits.dart'
    show maxPhotoInputBytes, maxPhotoWorkingBytes, maxPhotoPixels, maxPhotoSide;

/// Resampling choices are explicit; interpolation cannot restore lost detail.
enum PhotoResampling { nearest, linear, cubic }

enum PhotoAction {
  inspect,
  rotate90,
  flipHorizontal,
  resize,
  centerSquareCrop,
  crop,
  adjustTone,
  reduceImpulseNoise,
  flattenBackground,
  png,
  jpeg,
}

/// Pixel coordinates in the oriented working image, not preview coordinates.
class PhotoCropRegion {
  const PhotoCropRegion({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
  });

  final int x, y, width, height;

  bool fits(int imageWidth, int imageHeight) =>
      x >= 0 &&
      y >= 0 &&
      width > 0 &&
      height > 0 &&
      x < imageWidth &&
      y < imageHeight &&
      width <= imageWidth - x &&
      height <= imageHeight - y;
}

/// Shared RGB transform for the live preview and the full-resolution raster.
class PhotoTone {
  const PhotoTone({this.brightness = 0, this.contrast = 0, this.saturation = 100});

  final int brightness, contrast, saturation;

  bool get isNeutral =>
      brightness == 0 && contrast == 0 && saturation == 100;

  /// Flutter ColorFilter-compatible row-major RGBA matrix. Bias is in
  /// 8-bit channel units; alpha is preserved. Saturation uses Rec.709 luma.
  List<double> get matrix {
    if (brightness < -100 || brightness > 100 ||
        contrast < -100 || contrast > 100 ||
        saturation < 0 || saturation > 200) {
      throw const FormatException('Photo adjustment is outside its range.');
    }
    final c = 1 + contrast / 100;
    final s = saturation / 100;
    final r = c * (1 - s) * .2126;
    final g = c * (1 - s) * .7152;
    final b = c * (1 - s) * .0722;
    final gain = c * s;
    final bias = 127.5 * (1 - c) + brightness * 2.55;
    return [
      gain + r, g, b, 0, bias,
      r, gain + g, b, 0, bias,
      r, g, gain + b, 0, bias,
      0, 0, 0, 1, 0,
    ];
  }

  /// Apply once to an RGBA working raster, preserving the source and alpha.
  void applyToRgba(Uint8List rgba) {
    final m = matrix;
    int channel(double value) => value.round().clamp(0, 255).toInt();
    for (var i = 0; i < rgba.length; i += 4) {
      final r = rgba[i], g = rgba[i + 1], b = rgba[i + 2];
      rgba[i] = channel(m[0] * r + m[1] * g + m[2] * b + m[4]);
      rgba[i + 1] = channel(m[5] * r + m[6] * g + m[7] * b + m[9]);
      rgba[i + 2] = channel(m[10] * r + m[11] * g + m[12] * b + m[14]);
    }
  }
}

class PhotoRequest {
  const PhotoRequest(
    this.bytes,
    this.action, {
    this.width,
    this.height,
    this.crop,
    this.tone,
    this.keepAspect = true,
    this.resampling = PhotoResampling.linear,
    this.quality = 90,
    this.backgroundColor = 0xFFFFFFFF,
  });
  final Uint8List bytes;
  final PhotoAction action;
  final int? width;
  final int? height;
  final PhotoCropRegion? crop;
  final PhotoTone? tone;
  final bool keepAspect;
  final PhotoResampling resampling;
  final int quality;

  /// Opaque ARGB colour used by [PhotoAction.flattenBackground].
  final int backgroundColor;
}

class PhotoResult {
  const PhotoResult(this.bytes, this.width, this.height);
  final Uint8List bytes;
  final int width;
  final int height;
}

Future<PhotoResult> processPhotoInBackground(PhotoRequest request) =>
    compute(processPhoto, request);

enum PhotoFormat { png, jpeg, webp }

/// Identifies only formats DeskSuite actually supports, independently of the
/// filename. Decoding below still verifies the complete image.
PhotoFormat detectPhotoFormat(Uint8List bytes) {
  const png = [137, 80, 78, 71, 13, 10, 26, 10];
  if (bytes.length >= png.length &&
      Iterable<int>.generate(png.length).every((i) => bytes[i] == png[i])) {
    return PhotoFormat.png;
  }
  if (bytes.length >= 3 &&
      bytes[0] == 0xff &&
      bytes[1] == 0xd8 &&
      bytes[2] == 0xff) {
    return PhotoFormat.jpeg;
  }
  if (bytes.length >= 12 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50) {
    return PhotoFormat.webp;
  }
  throw const FormatException('Choose a supported PNG, JPEG or WebP image.');
}

/// Sniff the format and check the first-frame header before allocating pixels.
/// The returned image has camera/EXIF orientation applied. Call from an
/// isolate for user files; it can require substantial CPU and memory.
img.Image decodeBoundedPhoto(Uint8List bytes, {required int byteLimit}) {
  if (bytes.isEmpty || bytes.length > byteLimit) {
    throw const FormatException('Image is empty or exceeds the size limit.');
  }
  detectPhotoFormat(bytes);
  final decoder = img.findDecoderForData(bytes);
  final info = decoder?.startDecode(bytes);
  if (decoder == null || info == null) {
    throw const FormatException('Unsupported or damaged image.');
  }
  if (info.width < 1 ||
      info.height < 1 ||
      info.width > maxPhotoSide ||
      info.height > maxPhotoSide ||
      info.width * info.height > maxPhotoPixels) {
    throw const FormatException(
      'Image exceeds the 12-megapixel or 8192-pixel-side limit.',
    );
  }
  final frame = decoder.decodeFrame(0);
  if (frame == null) throw const FormatException('Image could not be decoded.');
  return img.bakeOrientation(frame);
}

/// Returns a new RGB raster on white before JPEG encoding. This also preserves
/// the previous JPEG path's behavior for opaque or indexed input images.
img.Image photoOnWhite(img.Image source) {
  final white = img.Image(
    width: source.width,
    height: source.height,
    numChannels: 3,
  );
  img.fill(white, color: img.ColorRgb8(255, 255, 255));
  img.compositeImage(white, source);
  return white;
}

/// Checks the encoded format and dimensions before any output is handed to
/// the save picker. Full independent decoding is also covered by tests.
PhotoResult validateEncodedPhoto(
  Uint8List bytes,
  int width,
  int height,
  PhotoFormat expected,
) {
  if (bytes.isEmpty ||
      bytes.length > maxPhotoWorkingBytes ||
      detectPhotoFormat(bytes) != expected) {
    throw const FormatException(
      'The encoded image is invalid or exceeds the working limit.',
    );
  }
  final info = img.findDecoderForData(bytes)?.startDecode(bytes);
  if (info == null || info.width != width || info.height != height) {
    throw const FormatException(
      'The encoded image dimensions could not be verified.',
    );
  }
  return PhotoResult(bytes, width, height);
}

/// Decode only the first frame and work off the UI isolate via
/// [processPhotoInBackground].
PhotoResult processPhoto(PhotoRequest request) {
  final inputLimit = request.action == PhotoAction.inspect
      ? maxPhotoInputBytes
      : maxPhotoWorkingBytes;
  var image = decodeBoundedPhoto(request.bytes, byteLimit: inputLimit);
  if (request.action == PhotoAction.inspect) {
    return PhotoResult(request.bytes, image.width, image.height);
  }
  switch (request.action) {
    case PhotoAction.rotate90:
      image = img.copyRotate(image, angle: 90);
    case PhotoAction.flipHorizontal:
      image = img.flipHorizontal(image);
    case PhotoAction.centerSquareCrop:
      final size = math.min(image.width, image.height);
      image = img.copyCrop(
        image,
        x: (image.width - size) ~/ 2,
        y: (image.height - size) ~/ 2,
        width: size,
        height: size,
      );
    case PhotoAction.crop:
      final crop = request.crop;
      if (crop == null || !crop.fits(image.width, image.height)) {
        throw const FormatException('Crop must fit inside the working image.');
      }
      image = img.copyCrop(
        image,
        x: crop.x,
        y: crop.y,
        width: crop.width,
        height: crop.height,
      );
    case PhotoAction.adjustTone:
      final tone = request.tone;
      if (tone == null) {
        throw const FormatException('Choose a photo adjustment.');
      }
      image = image.convert(
        format: img.Format.uint8,
        numChannels: 4,
        noAnimation: true,
      );
      final rgba = image.toUint8List();
      tone.applyToRgba(rgba);
      image = img.Image.fromBytes(
        width: image.width,
        height: image.height,
        bytes: rgba.buffer,
        numChannels: 4,
      );
    case PhotoAction.reduceImpulseNoise:
      if (image.width * image.height > maxNoiseReductionPixels) {
        throw const FormatException(
          'Noise reduction supports images up to 4 megapixels. Resize a working copy first.',
        );
      }
      image = image.convert(
        format: img.Format.uint8,
        numChannels: 4,
        noAnimation: true,
      );
      final rgba = image.toUint8List();
      reduceImpulseNoiseRgbaInPlace(
        rgba,
        image.width,
        image.height,
      );
      // Reconstruct from processed bytes; do not rely on toUint8List()
      // returning a mutable view of the image's internal pixel storage.
      image = img.Image.fromBytes(
        width: image.width,
        height: image.height,
        bytes: rgba.buffer,
        numChannels: 4,
      );
    case PhotoAction.resize:
      final requestedWidth = request.width;
      final requestedHeight = request.height;
      if (requestedWidth == null ||
          requestedHeight == null ||
          requestedWidth < 1 ||
          requestedHeight < 1 ||
          requestedWidth > maxPhotoSide ||
          requestedHeight > maxPhotoSide) {
        throw const FormatException(
          'Enter image dimensions from 1 to 8192 pixels.',
        );
      }
      var width = requestedWidth;
      var height = requestedHeight;
      if (request.keepAspect) {
        final scale = math.min(
          requestedWidth / image.width,
          requestedHeight / image.height,
        );
        width = math.max(1, (image.width * scale).round());
        height = math.max(1, (image.height * scale).round());
      }
      if (width * height > maxPhotoPixels) {
        throw const FormatException('Output exceeds 12 megapixels.');
      }
      // The image package otherwise forces nearest-neighbour on indexed
      // palettes. Expand those pixels when a different method was requested.
      if (image.hasPalette && request.resampling != PhotoResampling.nearest) {
        image = image.convert(
          format: img.Format.uint8,
          numChannels: image.hasAlpha ? 4 : 3,
          noAnimation: true,
        );
      }
      image = img.copyResize(
        image,
        width: width,
        height: height,
        interpolation: switch (request.resampling) {
          PhotoResampling.nearest => img.Interpolation.nearest,
          PhotoResampling.linear => img.Interpolation.linear,
          PhotoResampling.cubic => img.Interpolation.cubic,
        },
      );
    case PhotoAction.flattenBackground:
      final color = request.backgroundColor;
      if (color < 0 || color > 0xFFFFFFFF || ((color >> 24) & 0xff) != 0xff) {
        throw const FormatException('Choose an opaque background colour.');
      }
      final background = img.Image(
        width: image.width,
        height: image.height,
        numChannels: 3,
      );
      img.fill(
        background,
        color: img.ColorRgb8(
          (color >> 16) & 0xff,
          (color >> 8) & 0xff,
          color & 0xff,
        ),
      );
      img.compositeImage(background, image);
      return validateEncodedPhoto(
        Uint8List.fromList(img.encodePng(background, level: 3)),
        background.width,
        background.height,
        PhotoFormat.png,
      );
    case PhotoAction.png:
      break;
    case PhotoAction.jpeg:
      if (request.quality < 1 || request.quality > 100) {
        throw const FormatException('JPEG quality must be 1–100.');
      }
      // JPEG cannot store transparency; flatten against white deliberately.
      final white = photoOnWhite(image);
      return validateEncodedPhoto(
        Uint8List.fromList(img.encodeJpg(white, quality: request.quality)),
        image.width,
        image.height,
        PhotoFormat.jpeg,
      );
    case PhotoAction.inspect:
      throw StateError('Already handled.');
  }
  final output = Uint8List.fromList(img.encodePng(image, level: 3));
  return validateEncodedPhoto(
    output,
    image.width,
    image.height,
    PhotoFormat.png,
  );
}

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// The size to decode an `iw` x `ih` image at so it still covers a
/// `boxW` x `boxH` pixel box under [BoxFit.cover]: scaled by the larger of
/// the two box-to-image ratios, so the shorter side meets the box and is
/// never under it (a smaller decode would be stretched back up, and blur).
/// An image already no larger than that is decoded as it is, never upscaled.
ui.TargetImageSize coverTargetSize(int iw, int ih, int boxW, int boxH) {
  if (iw <= 0 || ih <= 0 || boxW <= 0 || boxH <= 0) {
    return const ui.TargetImageSize();
  }
  final scale = math.max(boxW / iw, boxH / ih);
  if (scale >= 1) return ui.TargetImageSize(width: iw, height: ih);
  return ui.TargetImageSize(
    width: math.max(boxW, (iw * scale).ceil()),
    height: math.max(boxH, (ih * scale).ceil()),
  );
}

/// Decodes [imageProvider] at the smallest size that still covers a
/// [width] x [height] pixel box, keeping its aspect ratio.
///
/// [ResizeImage] cannot do this for a cropped tile: with one side given it
/// sizes that side whatever the photo's orientation, so a landscape photo in
/// a square tile came out short of the box and blurred; with both it either
/// stretches (`exact`) or fits inside the box (`fit`).
@immutable
class CoverResizeImage extends ImageProvider<CoverResizeImageKey> {
  final ImageProvider<Object> imageProvider;

  /// The box in physical pixels.
  final int width;
  final int height;

  const CoverResizeImage(
    this.imageProvider, {
    required this.width,
    required this.height,
  });

  @override
  Future<CoverResizeImageKey> obtainKey(ImageConfiguration configuration) =>
      // A SynchronousFuture stays synchronous through then, so an image the
      // cache already holds still paints on the first frame.
      imageProvider
          .obtainKey(configuration)
          .then((key) => CoverResizeImageKey(key, width, height));

  @override
  ImageStreamCompleter loadImage(
    CoverResizeImageKey key,
    ImageDecoderCallback decode,
  ) {
    Future<ui.Codec> decodeCover(
      ui.ImmutableBuffer buffer, {
      ui.TargetImageSizeCallback? getTargetSize,
    }) =>
        decode(
          buffer,
          getTargetSize: (iw, ih) => coverTargetSize(iw, ih, width, height),
        );
    return imageProvider.loadImage(key.providerKey, decodeCover);
  }

  @override
  bool operator ==(Object other) =>
      other is CoverResizeImage &&
      other.imageProvider == imageProvider &&
      other.width == width &&
      other.height == height;

  @override
  int get hashCode => Object.hash(imageProvider, width, height);

  @override
  String toString() =>
      '${objectRuntimeType(this, 'CoverResizeImage')}'
      '($imageProvider, $width x $height)';
}

@immutable
class CoverResizeImageKey {
  final Object providerKey;
  final int width;
  final int height;

  const CoverResizeImageKey(this.providerKey, this.width, this.height);

  @override
  bool operator ==(Object other) =>
      other is CoverResizeImageKey &&
      other.providerKey == providerKey &&
      other.width == width &&
      other.height == height;

  @override
  int get hashCode => Object.hash(providerKey, width, height);
}

/// A network photo cropped to fill the box it is laid out in, decoded at
/// that box's size in device pixels rather than the file's.
///
/// A gallery tile or message bubble is at most a couple of hundred dp
/// wide, and the file behind it can be a full upload (up to 2048 px) when
/// its 512 px thumbnail is not generated yet: decoding that whole for each
/// tile held up to 16 MB of pixels per photo in the image cache.
class DisplaySizedNetworkImage extends StatelessWidget {
  final String url;
  final ImageErrorWidgetBuilder? errorBuilder;

  const DisplaySizedNetworkImage(this.url, {super.key, this.errorBuilder});

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final h = constraints.maxHeight;
        final ImageProvider<Object> network = NetworkImage(url);
        final sized = w.isFinite && h.isFinite && w > 0 && h > 0;
        return Image(
          image: sized
              ? CoverResizeImage(
                  network,
                  width: (w * dpr).ceil(),
                  height: (h * dpr).ceil(),
                )
              : network,
          width: sized ? w : null,
          height: sized ? h : null,
          fit: BoxFit.cover,
          errorBuilder: errorBuilder,
        );
      },
    );
  }
}

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'photo_processor.dart';

/// Numerically precise crop with a bounded visual preview. The original is
/// never modified: the caller applies this rectangle to its working copy.
class PhotoCropDialog extends StatefulWidget {
  const PhotoCropDialog({super.key, required this.photo});

  final PhotoResult photo;

  @override
  State<PhotoCropDialog> createState() => _PhotoCropDialogState();
}

class _PhotoCropDialogState extends State<PhotoCropDialog> {
  final _x = TextEditingController(text: '0');
  final _y = TextEditingController(text: '0');
  late final _width = TextEditingController(text: '${widget.photo.width}');
  late final _height = TextEditingController(text: '${widget.photo.height}');

  @override
  void dispose() {
    _x.dispose();
    _y.dispose();
    _width.dispose();
    _height.dispose();
    super.dispose();
  }

  PhotoCropRegion? get _crop {
    final x = int.tryParse(_x.text);
    final y = int.tryParse(_y.text);
    final width = int.tryParse(_width.text);
    final height = int.tryParse(_height.text);
    if (x == null || y == null || width == null || height == null) return null;
    final crop = PhotoCropRegion(x: x, y: y, width: width, height: height);
    return crop.fits(widget.photo.width, widget.photo.height) ? crop : null;
  }

  Widget _field(String key, String label, TextEditingController controller) =>
      Expanded(
        child: TextField(
          key: Key(key),
          controller: controller,
          keyboardType: TextInputType.number,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(5),
          ],
          decoration: InputDecoration(labelText: label),
          onChanged: (_) => setState(() {}),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final photo = widget.photo;
    final crop = _crop;
    return AlertDialog(
      title: const Text('Crop image'),
      scrollable: true,
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 150,
              child: Center(
                child: AspectRatio(
                  aspectRatio: photo.width / photo.height,
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final sx = constraints.maxWidth / photo.width;
                      final sy = constraints.maxHeight / photo.height;
                      return Stack(
                        fit: StackFit.expand,
                        children: [
                          Image.memory(
                            photo.bytes,
                            fit: BoxFit.fill,
                            cacheWidth: math.min(photo.width, 600),
                            excludeFromSemantics: true,
                          ),
                          if (crop != null)
                            CustomPaint(
                              painter: _CropMask(
                                Rect.fromLTWH(
                                  crop.x * sx,
                                  crop.y * sy,
                                  crop.width * sx,
                                  crop.height * sy,
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text('${photo.width} × ${photo.height} px'),
            const SizedBox(height: 12),
            Row(
              children: [
                _field('crop-x', 'Left (px)', _x),
                const SizedBox(width: 8),
                _field('crop-y', 'Top (px)', _y),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                _field('crop-width', 'Width (px)', _width),
                const SizedBox(width: 8),
                _field('crop-height', 'Height (px)', _height),
              ],
            ),
            if (crop == null) ...[
              const SizedBox(height: 8),
              Text(
                'The crop must fit inside the image.',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('crop-apply'),
          onPressed: crop == null ? null : () => Navigator.pop(context, crop),
          child: const Text('Apply crop'),
        ),
      ],
    );
  }
}

class _CropMask extends CustomPainter {
  const _CropMask(this.crop);

  final Rect crop;

  @override
  void paint(Canvas canvas, Size size) {
    final mask = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRect(crop);
    canvas.drawPath(mask, Paint()..color = Colors.black54);
    canvas.drawRect(
      crop.deflate(0.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(_CropMask oldDelegate) => crop != oldDelegate.crop;
}

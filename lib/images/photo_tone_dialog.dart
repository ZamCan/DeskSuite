import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'photo_processor.dart';

/// Preview uses the same RGB matrix as the offline working-image processor.
/// Changing sliders does not decode or re-encode the full-size image.
class PhotoToneDialog extends StatefulWidget {
  const PhotoToneDialog({super.key, required this.photo});

  final PhotoResult photo;

  @override
  State<PhotoToneDialog> createState() => _PhotoToneDialogState();
}

class _PhotoToneDialogState extends State<PhotoToneDialog> {
  int brightness = 0;
  int contrast = 0;
  int saturation = 100;

  PhotoTone get tone => PhotoTone(
    brightness: brightness,
    contrast: contrast,
    saturation: saturation,
  );

  Widget _slider({
    required String key,
    required String label,
    required int value,
    required int min,
    required int max,
    required ValueChanged<int> onChanged,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Expanded(child: Text(label)),
          Text('$value%'),
        ],
      ),
      Slider(
        key: Key(key),
        value: value.toDouble(),
        min: min.toDouble(),
        max: max.toDouble(),
        divisions: max - min,
        semanticFormatterCallback: (value) => '$label ${value.round()} percent',
        onChanged: (value) => setState(() => onChanged(value.round())),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Adjust image'),
    scrollable: true,
    content: SizedBox(
      width: 340,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 150,
            child: Center(
              child: ColorFiltered(
                colorFilter: ColorFilter.matrix(tone.matrix),
                child: Image.memory(
                  widget.photo.bytes,
                  fit: BoxFit.contain,
                  cacheWidth: math.min(widget.photo.width, 600),
                  excludeFromSemantics: true,
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          _slider(
            key: 'photo-tone-brightness',
            label: 'Brightness',
            value: brightness,
            min: -100,
            max: 100,
            onChanged: (value) => brightness = value,
          ),
          _slider(
            key: 'photo-tone-contrast',
            label: 'Contrast',
            value: contrast,
            min: -100,
            max: 100,
            onChanged: (value) => contrast = value,
          ),
          _slider(
            key: 'photo-tone-saturation',
            label: 'Saturation',
            value: saturation,
            min: 0,
            max: 200,
            onChanged: (value) => saturation = value,
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: tone.isNeutral
            ? null
            : () => setState(() {
                brightness = 0;
                contrast = 0;
                saturation = 100;
              }),
        child: const Text('Reset'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const Key('photo-tone-apply'),
        onPressed: tone.isNeutral ? null : () => Navigator.pop(context, tone),
        child: const Text('Apply'),
      ),
    ],
  );
}

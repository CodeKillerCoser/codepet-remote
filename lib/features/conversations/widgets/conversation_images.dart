import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

Future<List<Uint8List>> pickConversationImages(List<Uint8List> current) async {
  final picker = ImagePicker();
  final remaining = 4 - current.length;
  final selected = remaining == 1
      ? [
          ?await picker.pickImage(
            source: ImageSource.gallery,
            maxWidth: 2560,
            maxHeight: 2560,
            requestFullMetadata: false,
          ),
        ]
      : await picker.pickMultiImage(
          limit: remaining,
          maxWidth: 2560,
          maxHeight: 2560,
          requestFullMetadata: false,
        );
  if (selected.length > remaining) throw const FormatException('一次最多发送 4 张图片');
  final result = [...current];
  var total = current.fold<int>(0, (sum, bytes) => sum + bytes.length);
  for (final file in selected) {
    if (await file.length() > 20 * 1024 * 1024) {
      throw const FormatException('图片过大，请先裁剪');
    }
    final bytes = await file.readAsBytes();
    // Re-encode the rendered pixels without location or camera metadata.
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      final frame = await codec.getNextFrame();
      try {
        final data = await frame.image.toByteData(
          format: ui.ImageByteFormat.png,
        );
        if (data == null || data.lengthInBytes > 5 * 1024 * 1024) {
          throw const FormatException('处理后单张图片不能超过 5 MB，请先裁剪');
        }
        total += data.lengthInBytes;
        if (total > 12 * 1024 * 1024) {
          throw const FormatException('图片合计不能超过 12 MB');
        }
        result.add(Uint8List.sublistView(data));
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }
  return result;
}

class ConversationImages extends StatelessWidget {
  const ConversationImages({
    super.key,
    required this.images,
    required this.progress,
    required this.onRemove,
    required this.onCancel,
    required this.ready,
  });
  final List<Uint8List> images;
  final double? progress;
  final ValueChanged<int>? onRemove;
  final VoidCallback onCancel;
  final bool ready;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SizedBox(
        height: 76,
        child: ListView.builder(
          padding: const EdgeInsets.only(left: 12),
          scrollDirection: Axis.horizontal,
          itemCount: images.length,
          itemBuilder: (context, index) => SizedBox(
            width: 76,
            child: Stack(
              children: [
                Positioned(
                  left: 0,
                  bottom: 0,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: InkWell(
                      onTap: () => showDialog<void>(
                        context: context,
                        builder: (context) => Dialog(
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              InteractiveViewer(
                                child: Image.memory(
                                  images[index],
                                  fit: BoxFit.contain,
                                ),
                              ),
                              Positioned(
                                right: 0,
                                top: 0,
                                child: Material(
                                  color: Theme.of(context).colorScheme.surface,
                                  shape: const CircleBorder(),
                                  child: const CloseButton(),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      child: Image.memory(
                        images[index],
                        width: 62,
                        height: 62,
                        fit: BoxFit.cover,
                        cacheWidth: 180,
                        semanticLabel: '预览图片 ${index + 1}',
                      ),
                    ),
                  ),
                ),
                Positioned(
                  right: 0,
                  top: 0,
                  child: IconButton(
                    tooltip: '移除图片 ${index + 1}',
                    onPressed: onRemove == null ? null : () => onRemove!(index),
                    icon: CircleAvatar(
                      radius: 11,
                      backgroundColor: Theme.of(context)
                          .colorScheme
                          .inverseSurface,
                      child: Icon(
                        Icons.close,
                        size: 16,
                        color: Theme.of(context).colorScheme.onInverseSurface,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      if (progress != null)
        Row(
          children: [
            const SizedBox(width: 12),
            Expanded(child: LinearProgressIndicator(value: progress)),
            TextButton(
              onPressed: onCancel,
              child: Text('取消上传 ${(progress! * 100).round()}%'),
            ),
          ],
        )
      else
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 12, 0),
          child: Text(
            ready ? '发送时将图片交给当前电脑和模型处理' : '请等会话空闲、队列清空后再发送图片',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
    ],
  );
}

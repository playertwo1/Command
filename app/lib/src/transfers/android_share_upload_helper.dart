import 'package:command/core/core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../connection/pc_store.dart';
import 'share_receiver_sheet.dart';

/// Native Android channel for receiving shared files and picking upload sources.
const MethodChannel androidShareUploadChannel = MethodChannel(
  'command/share_upload',
);

/// Maximum byte length requested per native `read` call (1 MiB).
const int androidShareUploadChunkSize = 1048576;

/// Shows a standard [SnackBar] message if [context] is still mounted.
void showShareErrorSnackBar(BuildContext context, String message) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message)),
  );
}

/// Releases a native Android `command/share_upload` handle by [id].
Future<void> releaseAndroidSharedFile(
  String id, {
  MethodChannel channel = androidShareUploadChannel,
}) {
  return channel.invokeMethod<void>('release', {'id': id});
}

/// Streams bytes from the native Android `command/share_upload` channel in
/// 1 MiB chunks, validating that each chunk matches the requested length.
Stream<List<int>> readAndroidSharedFile(
  String id,
  int size,
  int start,
  int end, {
  MethodChannel channel = androidShareUploadChannel,
}) async* {
  while (start < end) {
    final length = end - start > androidShareUploadChunkSize
        ? androidShareUploadChunkSize
        : end - start;
    final bytes = await channel.invokeMethod<Uint8List>('read', {
      'id': id,
      'size': size,
      'offset': start,
      'length': length,
    });
    if (bytes == null || bytes.length != length) {
      throw const FormatException('O arquivo compartilhado foi alterado.');
    }
    yield bytes;
    start += length;
  }
}

/// Presents [ShareReceiverSheet] in a transparent, scroll-controlled modal
/// bottom sheet.
Future<void> showShareUploadSheet({
  required BuildContext context,
  required CommandClient client,
  required SavedPc? targetPc,
  required String fileName,
  required int fileSize,
  required Stream<List<int>> Function(int start, int end) openRead,
  VoidCallback? onCompleted,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => ShareReceiverSheet(
      fileName: fileName,
      fileSize: fileSize,
      openRead: openRead,
      client: client,
      targetPc: targetPc,
      onCompleted: onCompleted,
    ),
  );
}

/// Opens [ShareReceiverSheet] for an Android `command/share_upload` source map
/// and always releases the native handle in a `finally` block.
Future<void> showAndroidShareUpload({
  required BuildContext context,
  required Map<String, dynamic> source,
  required CommandClient client,
  required SavedPc? targetPc,
  VoidCallback? onCompleted,
  MethodChannel channel = androidShareUploadChannel,
}) async {
  final id = source['id'] as String;
  final size = source['length'] as int;
  try {
    if (!context.mounted) return;
    await showShareUploadSheet(
      context: context,
      client: client,
      targetPc: targetPc,
      fileName: source['name'] as String,
      fileSize: size,
      openRead: (start, end) =>
          readAndroidSharedFile(id, size, start, end, channel: channel),
      onCompleted: onCompleted,
    );
  } finally {
    await releaseAndroidSharedFile(id, channel: channel);
  }
}

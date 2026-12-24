import 'dart:io';
import 'dart:typed_data';

import 'package:command/core/i18n/i18n.dart';
import 'package:file_picker/file_picker.dart';
import 'package:share_plus/share_plus.dart';

const int maxBackupFileBytes = 50 * 1024 * 1024;

/// Compartilha o backup (Drive, e-mail, "Salvar em arquivos"...).
Future<void> saveBackupFile(
  List<int> bytes,
  String name, {
  String mimeType = 'application/zip',
}) async {
  await SharePlus.instance.share(
    ShareParams(
      files: [
        XFile.fromData(
          Uint8List.fromList(bytes),
          name: name,
          mimeType: mimeType,
        ),
      ],
      fileNameOverrides: [name],
      subject: tr('Backup do Command'),
    ),
  );
}

/// Abre o seletor nativo de arquivos (.command, .droiddeck, .zip, .streamDeckProfile).
Future<List<int>?> pickBackupFile() async {
  final result = await FilePicker.pickFiles(type: FileType.any, withData: true);
  if (result == null || result.files.isEmpty) return null;

  final picked = result.files.single;
  if (picked.size > maxBackupFileBytes) {
    throw FormatException(tr('Arquivo grande demais (máximo 50 MB).'));
  }

  final data = picked.bytes;
  if (data != null) {
    if (data.length > maxBackupFileBytes) {
      throw FormatException(tr('Arquivo grande demais (máximo 50 MB).'));
    }
    return data;
  }

  final path = picked.path;
  if (path == null) return null;
  final file = File(path);
  if (await file.length() > maxBackupFileBytes) {
    throw FormatException(tr('Arquivo grande demais (máximo 50 MB).'));
  }
  return file.readAsBytes();
}

const bool canPickBackup = true;

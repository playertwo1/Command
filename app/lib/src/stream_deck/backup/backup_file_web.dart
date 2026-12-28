import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:command/core/i18n/i18n.dart';
import 'package:web/web.dart' as web;

const int maxBackupFileBytes = 50 * 1024 * 1024;

/// Baixa o backup pelo navegador.
Future<void> saveBackupFile(
  List<int> bytes,
  String name, {
  String mimeType = 'application/zip',
}) async {
  final blob = web.Blob(
    [Uint8List.fromList(bytes).toJS].toJS,
    web.BlobPropertyBag(type: mimeType),
  );
  final url = web.URL.createObjectURL(blob);
  final a = web.HTMLAnchorElement()
    ..href = url
    ..download = name;
  web.document.body?.append(a);
  a.click();
  a.remove();
  web.URL.revokeObjectURL(url);
}

/// Abre o seletor de arquivos do navegador. Null se o usuário cancelar.
Future<List<int>?> pickBackupFile() {
  final completer = Completer<List<int>?>();
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept =
        '.command,.droiddeck,.zip,.streamDeckProfile,.json,.companionconfig,.gz';
  input.onchange = (web.Event _) {
    final file = input.files?.item(0);
    if (file == null) {
      completer.complete(null);
      return;
    }
    if (file.size > maxBackupFileBytes) {
      completer.completeError(
        FormatException(tr('Arquivo grande demais (máximo 50 MB).')),
      );
      return;
    }
    file.arrayBuffer().toDart.then(
      (buffer) => completer.complete(buffer.toDart.asUint8List()),
      onError: (_) => completer.complete(null),
    );
  }.toJS;
  // Cancelar não dispara change em todo navegador: o futuro fica pendente, sem custo.
  input.click();
  return completer.future;
}

const bool canPickBackup = true;

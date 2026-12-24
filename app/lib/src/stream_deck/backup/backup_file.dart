/// Salvar e escolher backup .command ou .droiddeck legado. No navegador baixa/abre pelo próprio
/// navegador; no celular, salvar abre o compartilhamento do Android.
library;

export 'backup_file_io.dart'
    if (dart.library.js_interop) 'backup_file_web.dart';

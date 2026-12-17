/// Sincroniza o atributo `lang` do elemento raiz `<html>` no Flutter Web.
/// Em plataformas nativas (mobile/desktop) é no-op.
library;

export 'web_lang_stub.dart' if (dart.library.js_interop) 'web_lang_web.dart';

import 'package:web/web.dart' as web;

import 'i18n.dart';

/// Atualiza o atributo `lang` de `document.documentElement` no Flutter Web com a tag BCP 47 ativa.
void syncDocumentLang(String languageCode) {
  web.document.documentElement?.setAttribute(
    'lang',
    AppLanguage.bcp47Tag(languageCode),
  );
}

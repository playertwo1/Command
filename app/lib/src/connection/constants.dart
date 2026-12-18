class Constants {
  static const ipAddrKey = "SRV_IP_ADDR";
  static const apiKeyKey = "SRV_API_KEY";
  static const portKey = "SRV_PORT";
  static const controlPortKey = "SRV_CONTROL_PORT";

  /// Porta padrão HTTP do backend (usada pelo configurador web em loopback).
  static const defaultPort = "4787";

  /// Porta padrão HTTPS com certificate pinning do backend para clientes móveis.
  static const defaultControlPort = "4788";

  /// Site do projeto (download do Command para Windows). [siteDisplay] é a forma curta,
  /// para a pessoa digitar no navegador do PC.
  static const siteUrl = "https://me.gf2.in/Command/?lang=pt";
  static const siteDisplay = "me.gf2.in/Command";
}

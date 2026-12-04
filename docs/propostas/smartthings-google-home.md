# SmartThings e Google Home no Command

**Ordem sugerida:** 6. Caminhos independentes dentro da mesma frente de casa inteligente. Primeiro testar a rota mais simples com o Home Assistant já suportado no Command, se Rafael tiver uma integração oficial configurada. SmartThings direto e Google Home nativo ficam em avaliação sem contratação ou abertura de porta.

## SmartThings
- Para SmartThings direto, avaliar [Service Integration oficial](https://developer.smartthings.com/docs/service-integrations/control-devices) com OAuth, consentimento e acesso somente aos locais/aparelhos selecionados. Token de teste não é solução de produção. Usar C# no Bridge para guardar segredos, renovar e revogar; expor ao Flutter IDs opacos, estado e capacidades, não tokens. A [configuração oficial](https://developer.smartthings.com/docs/service-integrations/app-setup) exige plano compatível e callback HTTPS público; checar disponibilidade e custo no Brasil e não expor o Bridge Windows. PAT de curta duração fica apenas no spike. Se o fluxo não fechar sem novas exigências, documentar bloqueio; manter Home Assistant ou não integrar até nova decisão.
- MVP: luz/tomada e status real; brilho só em dispositivo compatível. Sem comandos em JSON livre, câmeras, fechaduras ou acesso à casa toda. Garantir isolamento entre PCs/contas, duplicidade por identidade, expiração e fallback de falha. Validar em fixtures antes de qualquer conta real.

## Google Home
- Ler [requisitos oficiais](https://developers.home.google.com/apis/android/get-started) para SDK Android, tipos suportados e consentimento por aparelho. Validar em spike se o Flutter precisaria de ponte nativa e se a distribuição precisa de cadastro/aprovação. Separar origem Android de eventual catálogo no Windows; nenhuma sincronização de segredos.
- A [integração cloud-to-cloud](https://developers.home.google.com/cloud-to-cloud/overview) não é um acesso genérico aos dispositivos que já aparecem no Google Home. Entregar decisão: seguir SDK, consumir uma integração já autorizada via Home Assistant ou adiar conforme restrições reais. Não prometer suporte pleno na primeira versão.

## Aceite
Permissões mínimas, revogação, token expirado, HTTP 429, aparelho duplicado/indisponível, dois PCs e feedback fiel. Documentar permissões e hardware físico realmente validado. Nenhum terceiro nem dispositivo é vinculado durante a preparação desta spec.

# feat(status): exibir latência, taxa de transferência e erros recentes de mídia/áudio e notificações

**C5 · Command · 24/12/2026**

## Escopo
- Adicionar visão de diagnóstico de transferências, streaming mídia/áudio e notificações após `6cc1d86`. Exibir latência medida, taxa média em MB/s, perda de pacote/reconexões quando observáveis e erros recentes por subsistema, inclusive indisponibilidade de permissão de notificações.
- Estados sem amostra/sem permissão não podem parecer zero ou saudáveis. Diferenciar unidade/intervalo e permitir reset sem interromper transferência. Limitar escopo e retenção dos eventos; não salvar conteúdo, nomes de arquivos ou texto de notificações.
## Fora de escopo
- Sem reescrever transporte/códecs, elevar permissões, enviar telemetria externa ou alterar pareamento.
## Aceite
- Testes de taxa média, perda de pacote/reconexão, reset e dados ausentes; smoke de transferência e sequência de erros sintéticos em Android/Windows. Gerar APK e EXE superiores a v1.17.0 e às últimas versões publicadas, com changelog.

## Entrega
- Antes de editar, verificar o estado atual na branch principal e ler a orientação existente no repo. Mapear arquivos, evitar duplicar mudanças já presentes e executar testes, lint e build pertinentes.
- Documentar comandos, SHA, versões e PASS / FAIL / NOT RUN. Para mudança funcional com APK/EXE, manter identidade/assinatura existentes, incrementar a versão e documentar o changelog; não publicar binário sem as validações requeridas.

Esta PR contém somente a especificação. Implementação, testes, build e release: NOT RUN nesta etapa.

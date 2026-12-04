# Avaliação: SmartThings e Google Home sem expor o Windows

Entrega da spec [#9](https://github.com/playertwo1/Command/pull/9) (`docs/propostas/smartthings-google-home.md`).
Data: 2026-12-04. Natureza: **avaliação documental**. Nenhum código de produto, conta, token, aparelho ou porta foi tocado.

## Como ler
- **Fato (spec)**: afirmado na spec #9 ou nos links oficiais que ela cita; **não foi reverificado** nesta avaliação (sem acesso a conta de desenvolvedor).
- **Fato (repo)**: confirmado lendo o código do Command nesta data.
- **Hipótese**: precisa de spike antes de virar decisão.
- Nada aqui foi validado em conta real nem em aparelho físico: tudo que depende disso está em *Pendências do humano*.

## Ponto de partida no repositório (fato, repo)
- O Command já tem `HomeAssistantIntegration` (WebSocket + token de longa duração; lê estados, acompanha `state_changed`, chama serviços; só as entidades usadas em botões vão ao celular) e a integração Tuya com segredo no bridge.
- O contrato do projeto (`AGENTS.md`) proíbe ação arbitrária e exige IDs, parâmetros tipados e allowlist; segredo nunca vai ao deck, a exportação, ao Android nem a logs. Qualquer opção abaixo herda isso.
- Regra de arquitetura herdada da spec: **o Bridge Windows nunca é exposto à internet** (sem port-forward, sem túnel público, sem callback no PC do usuário).

## Opções

| # | Opção | Conta/nuvem exigida | Expõe o Windows? | Esforço | Risco |
|---|-------|--------------------|------------------|---------|-------|
| A | **Home Assistant como ponte** (já suportado) | Instância HA do próprio usuário, com SmartThings/Google configurados *por ele* | Não (cliente de saída para o HA) | Nenhum código novo; só doc/fixtures | Baixo |
| B | SmartThings direto (Service Integration + OAuth) | Conta de desenvolvedor SmartThings, app registrado, **callback HTTPS público** | Não, *se* o callback ficar num serviço separado e nunca no Bridge | Alto | Médio/Alto |
| C | SmartThings direto com PAT | Só token pessoal | Não | Baixo | **Inaceitável em produção** (spec: PAT só em spike, curta duração) |
| D | Google Home SDK Android (nativo) | Cadastro/aprovação no Google Home Developer; consentimento por aparelho no app | Não (origem é o celular) | Alto (ponte nativa no Flutter, hipótese) | Médio/Alto |
| E | Google cloud-to-cloud | Integração publicada pelo *fabricante* do aparelho | n/a | n/a | **Não serve**: não dá acesso genérico aos aparelhos que já aparecem no Google Home (spec) |
| F | Abrir porta/túnel no Windows para webhook | Nenhuma | **Sim** | Médio | **Rejeitada** pela spec e pelo `AGENTS.md` |

### A. Home Assistant como ponte
- Já existe; reaproveita o estado real que o HA devolve e o modelo de botões com entidades.
- O usuário mantém SmartThings/Google no HA com a integração oficial **dele**; o Command só guarda o token de longa duração do HA (já protegido no Bridge).
- Limite: cobertura depende do que o HA do usuário expõe; não dá para prometer por marca.

### B. SmartThings direto
- Spec: usar [Service Integration oficial](https://developer.smartthings.com/docs/service-integrations/control-devices) com OAuth, consentimento e acesso somente aos locais/aparelhos escolhidos; a [configuração](https://developer.smartthings.com/docs/service-integrations/app-setup) exige plano compatível e **callback HTTPS público**.
- O callback público é o conflito central: ele **não pode** ser o Bridge Windows. Exigiria um serviço hospedado (custo, operação, LGPD) que o projeto hoje não tem. Hipótese: um relay mínimo só para a troca de código OAuth, sem guardar tokens de usuário em claro; precisa de decisão de produto.
- Se for adiante: C# no Bridge guarda segredo, renova e revoga; o Flutter recebe só IDs opacos, estado e capacidades.
- Disponibilidade e custo no Brasil: **desconhecidos**, a checar (spec manda checar).

### D. Google Home nativo
- Spec: ler os [requisitos oficiais](https://developers.home.google.com/apis/android/get-started) (SDK Android, tipos suportados, consentimento por aparelho).
- Hipótese a validar em spike: o Flutter precisa de ponte nativa (platform channel); a distribuição pode exigir cadastro/aprovação.
- Origem Android separada de um eventual catálogo no Windows; **nenhuma sincronização de segredos** entre eles.

### E. Cloud-to-cloud
- Descartada como acesso genérico (spec). Só faria sentido se o Command virasse *fabricante* de dispositivos, o que está fora do escopo.

## Segurança (requisitos para qualquer opção escolhida)
1. Escopo mínimo: luz/tomada e status real; brilho só quando a capacidade confirmar. Sem JSON livre, câmera, fechadura ou "casa toda".
2. Segredos (token OAuth/refresh/PAT/token do HA) só no Bridge, em armazenamento protegido (`SecretFile`); nunca em log, exportação, deck ou Android.
3. Revogação pelo configurador, com apagamento local do token e instrução para revogar no provedor.
4. Isolamento entre PCs e contas: ID de aparelho namespaced por conta/instalação; um PC não enxerga o consentimento do outro.
5. Duplicidade por identidade (ID do provedor), nunca por nome.
6. Expiração de token e HTTP 429: renovar uma vez, backoff exponencial com jitter, estado "desatualizado" visível, sem polling agressivo.
7. Estado visual vem do retorno do provedor, não da suposição otimista (mesma regra do [#8](https://github.com/playertwo1/Command/pull/8)).
8. Nenhum terceiro ou aparelho é vinculado sem operação explícita do usuário.

## O que exige conta, nuvem ou hardware
| Item | Exige | Quem fornece |
|------|-------|--------------|
| Testar opção A | Instância HA do usuário já integrada ao SmartThings/Google | Rafael |
| Opção B | Conta de dev SmartThings, plano compatível, endpoint HTTPS público, custo no Brasil | Rafael (decisão + conta) |
| Opção D | Conta/cadastro Google Home Developer, aparelho Android, aparelhos compatíveis | Rafael |
| Aceite físico | Pelo menos uma luz/tomada real em cada provedor testado | Rafael |

## Recomendação
1. **Agora: opção A.** É a única rota sem nova nuvem, sem callback público e sem custo; já está no produto. Entregar apenas documentação de "como ligar SmartThings/Google ao HA e usar no Command" e fixtures de estado (indisponível, duplicado, 429, token expirado) contra o `HomeAssistantIntegration` existente.
2. **SmartThings direto (B): adiar** até haver decisão sobre um relay HTTPS hospedado fora do PC, custo e disponibilidade no Brasil. Se o fluxo não fechar sem novas exigências, o registro é "bloqueado; manter HA".
3. **Google Home SDK (D): spike curto e condicionado** a (i) confirmar que o Flutter precisa de ponte nativa, (ii) confirmar a exigência de cadastro/aprovação para distribuição. Sem isso, adiar.
4. **Cloud-to-cloud (E) e porta aberta (F): descartadas.**
5. Não prometer suporte pleno na primeira versão de nenhum caminho.

## Critérios de aceite da spec: situação
| Critério | Situação |
|----------|----------|
| Permissões mínimas documentadas | Documentado acima (escopo mínimo). Permissões exatas de OAuth/SDK: **NOT_RUN** (exige conta de dev) |
| Revogação | Requisito definido; implementação **NOT_RUN** |
| Token expirado, HTTP 429 | Requisito definido; fixtures só quando houver implementação |
| Aparelho duplicado/indisponível, dois PCs | Requisito definido; **NOT_RUN** |
| Feedback fiel | Regra definida (estado vem do retorno) |
| Hardware físico validado | **NOT_RUN**: nenhum aparelho foi usado |

## Pendências do humano
- Dizer se há uma instância Home Assistant com SmartThings/Google já configurados (habilita a opção A).
- Decidir se vale hospedar um relay HTTPS (opção B) e aprovar custo.
- Decidir se abre conta/cadastro Google Home Developer (opção D).
- Testar em aparelho real qualquer coisa que venha a ser implementada.

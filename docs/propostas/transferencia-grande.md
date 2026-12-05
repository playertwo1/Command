# Arquivos grandes sem teto fixo no fluxo retomável

**Ordem sugerida:** 3; depende de streaming Android/picker/Compartilhar homologado. Entrega documental.

- O [TransferService](https://github.com/playertwo1/Command/blob/c5ffdb8b5343c4aa47af4d48d620a08df6df0670/CommandPC/Services/TransferService.cs) aplica 100 MiB no fluxo simples e no retomável. Remover esse teto fixo do tamanho total apenas no novo fluxo retomável negociado; limites por requisição continuam, assim como modo legado. Usar tamanhos/offsets inteiros de 64 bits. Não prometer ilimitado: espaço livre, reserva, sistema de arquivos, cotas configuráveis e capacidade do aparelho continuam valendo. Verificar espaço antes e durante o envio e tratar concorrência.
- A sessão temporária pertence ao dispositivo, PC, arquivo e destino autorizados; retomar só com metadados e offset correspondentes. Arquivo final só aparece após hash/tamanho confirmados e publicação atômica; não inferir conclusão porque já existe um arquivo com o mesmo nome. Sem sobrescrita silenciosa. Cancelar ou expirar limpa somente o temporário associado à sessão. Revisar a limpeza atual de `.part` na pasta de destino e impedir qualquer exclusão de arquivo que o Command não consegue provar que criou.
- Interface informa “sem espaço”, “permissão expirada”, descontinuidade/retomada, progresso confirmado e a opção de tentar novamente. Cliente antigo continua interoperável dentro de seu limite.
- [Referência LocalSend](https://github.com/localsend/localsend) é inspiração de UX e fluxo de arquivos; nenhuma dependência, descoberta pública ou compatibilidade direta faz parte desta entrega.

## Aceite
Em fixtures de arquivos sem dados sensíveis: 100 MiB, acima de 100 MiB, 2 GiB e acima de 4 GiB onde o destino suportar. Testar retomada após cair Wi-Fi, reiniciar o Windows e trocar de PC, disco insuficiente, nomes iguais, cancelamento, sessão expirada e hash divergente. Confirmar consumo limitado de memória e arquivo final íntegro, sem temporários órfãos. Registrar matriz Android/Windows; não afirmar PASS sem executar.

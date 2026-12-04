# Transferência de arquivos por fluxo, com retomada

**Ordem sugerida:** 2; antecede a ampliação do tamanho total. Entrega documental; nesta fase preservar o teto atual.

- O [picker Android](https://github.com/playertwo1/Command/commit/47a089422) mantém cópia em disco antes de ler todos os bytes, e a [entrada por compartilhamento](https://github.com/playertwo1/Command/blob/c5ffdb8b5343c4aa47af4d48d620a08df6df0670/app/lib/src/transfers/share_receiver_sheet.dart) também usa bytes do arquivo inteiro. Unificar os dois fluxos em fonte reabrível, por arquivo ou URI do Android. Se a fonte não puder ser retomada com segurança ou não informar tamanho, copiar em fluxo para espaço privado contabilizado, ou explicar a limitação. Não duplicar arquivos em disco desnecessariamente.
- Manter o protocolo retomável do Command. Usar blocos limitados, progresso confirmado pelo Windows e SHA-256 incremental; não retirar o limite do corpo por requisição. Validar tamanho declarado, offset e identidade da sessão. Na retomada, arquivo alterado invalida a sessão. Cancelamento libera buffers e só remove temporários da própria sessão.
- Tomar do [protocolo do LocalSend](https://github.com/localsend/protocol#4-file-transfer-http-aka-upload-api) a ideia de preparar por metadados, então enviar o corpo em fluxo e confirmar integridade; a fase não promete interoperabilidade nem substitui o pareamento. O protocolo público do LocalSend não define retomada por offset nesse fluxo.
- Preservar pastas autorizadas, escolha do destino, confirmação quando aplicável, transporte privado/autenticado e comportamento de clientes antigos. Não exportar nomes de arquivos ou caminhos nas evidências.

Pontos de entrada: [`status_page.dart`](https://github.com/playertwo1/Command/blob/c5ffdb8b5343c4aa47af4d48d620a08df6df0670/app/lib/src/home/status_page.dart#L577-L610) e o atual [`uploadFileResumable`, que recebe `Uint8List`](https://github.com/playertwo1/Command/blob/main/app/lib/core/command_client/command_client.dart#L804-L865). O destino passa a ser confirmado pela sessão, não pelo número de bytes que o cliente tentou enviar.

## Aceite
Picker e Compartilhar usam a mesma jornada; teste sintético mede memória limitada por blocos quase independente do tamanho total, verifica SHA-256, quebra/reconexão, cancelamento e troca de alvo. Validar entre S25 e Windows após testes .NET/Flutter.

using System;
using System.IO;
using System.Linq;
using System.Net;
using System.Threading.Tasks;
using Command.Auth;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;

namespace Command.Controllers
{
    [ApiController]
    [Route("api/transfers")]
    [Route("api/v1/transfers")]
    public class TransfersController : ControllerBase
    {
        private readonly ITransferService _transferService;
        private readonly IDestinationFolderStore _destinations;
        private readonly ISharePushService? _sharePushService;

        /// <summary>
        /// Aviso na bandeja após envio em lote. Ligado pelo app de bandeja no Program.Main; nulo em headless e
        /// testes, para o controller não acionar o inicializador estático de Program (AppUpdater/Velopack).
        /// </summary>
        internal static Action<SharePushBatchResult>? BatchPushNotifier { get; set; }

        public TransfersController(
            ITransferService transferService,
            IDestinationFolderStore destinations,
            ISharePushService? sharePushService = null)
        {
            _transferService = transferService;
            _destinations = destinations;
            _sharePushService = sharePushService;
        }

        /// <summary>
        /// Envia um arquivo local do PC ou uma URL http/https para o celular pareado via SignalR.
        /// Restrito exclusivamente a chamadores autenticados via loopback (próprio PC).
        /// </summary>
        [HttpPost("push")]
        public async Task<IActionResult> CreateSharePush([FromBody] SharePushRequest? request)
        {
            if (!IsLoopbackCaller())
            {
                return StatusCode(StatusCodes.Status403Forbidden, new
                {
                    code = "LOOPBACK_REQUIRED",
                    message = "O envio PC-para-celular só pode ser iniciado localmente neste PC."
                });
            }

            if (_sharePushService is null)
            {
                return StatusCode(StatusCodes.Status503ServiceUnavailable, new
                {
                    code = "SHARE_PUSH_UNAVAILABLE",
                    message = "Serviço de envio para o celular indisponível."
                });
            }

            if (request is null)
            {
                return BadRequest(new { code = "INVALID_REQUEST", message = "Corpo da requisição ausente." });
            }

            string kind = (request.Kind ?? string.Empty).Trim().ToLowerInvariant();
            if (string.IsNullOrEmpty(kind))
            {
                if (!string.IsNullOrWhiteSpace(request.FilePath) ||
                    !string.IsNullOrWhiteSpace(request.RootId) ||
                    !string.IsNullOrWhiteSpace(request.RelativePath))
                {
                    kind = "file";
                }
                else if (!string.IsNullOrWhiteSpace(request.Url))
                {
                    kind = "url";
                }
            }

            SharePushCreateResult result = kind switch
            {
                "file" => await _sharePushService.PushFileAsync(
                    request.FilePath,
                    request.DeviceId,
                    HttpContext.RequestAborted,
                    request.RootId,
                    request.RelativePath),
                "url" => await _sharePushService.PushUrlAsync(
                    request.Url ?? string.Empty,
                    request.DeviceId,
                    HttpContext.RequestAborted),
                _ => new SharePushCreateResult
                {
                    Success = false,
                    ErrorCode = "INVALID_KIND",
                    ErrorMessage = "Informe kind 'file' (com filePath ou rootId/relativePath) ou 'url' (com url)."
                }
            };

            if (!result.Success)
            {
                return result.ErrorCode switch
                {
                    "FILE_NOT_FOUND" => NotFound(new { code = result.ErrorCode, message = result.ErrorMessage }),
                    "ACCESS_DENIED" => StatusCode(StatusCodes.Status403Forbidden, new { code = result.ErrorCode, message = result.ErrorMessage }),
                    "FILE_TOO_LARGE" => StatusCode(StatusCodes.Status413PayloadTooLarge, new { code = result.ErrorCode, message = result.ErrorMessage }),
                    _ => BadRequest(new { code = result.ErrorCode, message = result.ErrorMessage })
                };
            }

            return Ok(result.Payload);
        }

        /// <summary>
        /// Envia um lote de arquivos locais do PC para o celular pareado via SignalR.
        /// Emite payload padrão 'file' quando apenas 1 arquivo válido é enviado, ou 'file_batch' para múltiplos.
        /// Restrito exclusivamente a chamadores autenticados via loopback (próprio PC).
        /// </summary>
        [HttpPost("push/batch")]
        public async Task<IActionResult> CreateSharePushBatch([FromBody] SharePushBatchRequest? request)
        {
            if (!IsLoopbackCaller() || ActionPolicy.IsUsbBridgeRequest(HttpContext))
            {
                return StatusCode(StatusCodes.Status403Forbidden, new
                {
                    code = "LOOPBACK_REQUIRED",
                    message = "O envio PC-para-celular só pode ser iniciado localmente neste PC."
                });
            }

            if (_sharePushService is null)
            {
                return StatusCode(StatusCodes.Status503ServiceUnavailable, new
                {
                    code = "SHARE_PUSH_UNAVAILABLE",
                    message = "Serviço de envio para o celular indisponível."
                });
            }

            if (request is null)
            {
                return BadRequest(new { code = "INVALID_REQUEST", message = "Corpo da requisição ausente." });
            }

            var result = await _sharePushService.PushFilesAsync(
                request.FilePaths ?? Array.Empty<string>(),
                request.DeviceId,
                HttpContext.RequestAborted);

            if (!result.Success)
            {
                var errorBody = new
                {
                    code = result.ErrorCode,
                    message = result.ErrorMessage,
                    errors = result.Errors
                };

                return result.ErrorCode switch
                {
                    "FILE_NOT_FOUND" => NotFound(errorBody),
                    "ACCESS_DENIED" => StatusCode(StatusCodes.Status403Forbidden, errorBody),
                    "FILE_TOO_LARGE" => StatusCode(StatusCodes.Status413PayloadTooLarge, errorBody),
                    _ => BadRequest(errorBody)
                };
            }

            BatchPushNotifier?.Invoke(result);
            return Ok(result);
        }

        /// <summary>
        /// Baixa um arquivo enviado via share push usando token assinado de uso único e curta duração.
        /// </summary>
        [HttpGet("push/{token}")]
        public async Task<IActionResult> DownloadPushedFile([FromRoute] string token)
        {
            var deviceId = User?.FindFirst("device_id")?.Value ?? GetRequestingDeviceId();
            var result = await _transferService.ConsumePushedFileAsync(
                token,
                deviceId,
                HttpContext.RequestAborted);

            if (!result.Success)
            {
                return result.ErrorCode switch
                {
                    "TOKEN_NOT_FOUND" or "FILE_NOT_FOUND" => NotFound(new { code = result.ErrorCode, message = result.ErrorMessage }),
                    "TOKEN_EXPIRED" => StatusCode(StatusCodes.Status410Gone, new { code = result.ErrorCode, message = result.ErrorMessage }),
                    "ACCESS_DENIED" => StatusCode(StatusCodes.Status403Forbidden, new { code = result.ErrorCode, message = result.ErrorMessage }),
                    "FILE_TOO_LARGE" => StatusCode(StatusCodes.Status413PayloadTooLarge, new { code = result.ErrorCode, message = result.ErrorMessage }),
                    _ => BadRequest(new { code = result.ErrorCode, message = result.ErrorMessage })
                };
            }

            _sharePushService?.MarkTokenConsumed(token);

            Response.Headers.Append("X-File-Size", result.SizeBytes.ToString());
            if (!string.IsNullOrEmpty(result.Sha256))
            {
                Response.Headers.Append("X-Checksum-Sha256", result.Sha256);
            }

            return File(result.Stream!, result.ContentType, result.FileName);
        }

        /// <summary>
        /// Confirma recebimento de um push para evitar replay duplicado em reconexões.
        /// </summary>
        [HttpPost("push/{pushId}/ack")]
        public IActionResult AcknowledgeSharePush([FromRoute] string pushId)
        {
            if (_sharePushService is null)
            {
                return NotFound();
            }

            var deviceId = User?.FindFirst("device_id")?.Value ?? GetRequestingDeviceId();
            bool acked = _sharePushService.AcknowledgePush(pushId, deviceId);
            return acked ? NoContent() : NotFound();
        }

        private bool IsLoopbackCaller()
        {
            if (ActionPolicy.IsUsbBridgeRequest(HttpContext)) return false;
            if (User?.FindFirst("device_id") != null) return false;

            var ip = HttpContext?.Connection?.RemoteIpAddress;
            if (ip is null)
            {
                // In-memory TestServer has no TCP socket; allow only explicit localhost host.
                if (HttpContext?.Connection?.LocalIpAddress is not null) return false;
                var host = Request?.Host.Host;
                if (!string.Equals(host, "localhost", StringComparison.OrdinalIgnoreCase) &&
                    !string.Equals(host, "127.0.0.1", StringComparison.Ordinal) &&
                    !string.Equals(host, "::1", StringComparison.Ordinal))
                {
                    return false;
                }
            }
            else
            {
                var normalizedIp = ip.IsIPv4MappedToIPv6 ? ip.MapToIPv4() : ip;
                if (!IPAddress.IsLoopback(normalizedIp)) return false;
            }

            var secFetchSite = Request?.Headers["Sec-Fetch-Site"].ToString();
            if (!string.IsNullOrEmpty(secFetchSite) &&
                !string.Equals(secFetchSite, "same-origin", StringComparison.Ordinal) &&
                !string.Equals(secFetchSite, "none", StringComparison.Ordinal))
            {
                return false;
            }

            var origin = Request?.Headers["Origin"].ToString();
            if (!string.IsNullOrEmpty(origin))
            {
                if (!Uri.TryCreate(origin, UriKind.Absolute, out var originUri) || !originUri.IsLoopback)
                {
                    return false;
                }
            }

            return true;
        }

        [HttpPost("upload/session")]
        [Microsoft.AspNetCore.Authorization.Authorize]
        [RequestSizeLimit(8192)]
        public Task<IActionResult> PrepareStreamUpload([FromHeader(Name = "X-Upload-Session")] Guid id, [FromBody] TransferService.UploadMetadata metadata)
            => HandleStreamUpload(id, metadata);

        [HttpPut("upload/session")]
        [Microsoft.AspNetCore.Authorization.Authorize]
        [RequestSizeLimit(TransferService.StreamingBlockSize)]
        public Task<IActionResult> WriteStreamUpload([FromHeader(Name = "X-Upload-Session")] Guid id, [FromQuery] long offset)
            => HandleStreamUpload(id, offset: offset);

        /// <summary>Entrega o SHA-256 depois do último bloco; o PC confere o temporário e só então publica.</summary>
        [HttpPost("upload/session/finalize")]
        [Microsoft.AspNetCore.Authorization.Authorize]
        [RequestSizeLimit(1024)]
        public async Task<IActionResult> FinalizeStreamUpload([FromHeader(Name = "X-Upload-Session")] Guid id, [FromBody] FinalizeUploadRequest body)
        {
            var device = Request.Headers["X-Device-Id"].ToString();
            if (!Guid.TryParseExact(device, "D", out var deviceId) || id == Guid.Empty)
                return BadRequest(new { code = "INVALID_SESSION", message = "Identificação de sessão inválida." });
            return StreamResult(await _transferService.FinalizeStreamUploadAsync(
                id, deviceId.ToString("D"), body?.Sha256, HttpContext.RequestAborted));
        }

        public sealed record FinalizeUploadRequest(string? Sha256);

        [HttpDelete("upload/session")]
        [Microsoft.AspNetCore.Authorization.Authorize]
        public Task<IActionResult> CancelStreamUpload([FromHeader(Name = "X-Upload-Session")] Guid id)
            => HandleStreamUpload(id, cancel: true);

        private async Task<IActionResult> HandleStreamUpload(Guid id, TransferService.UploadMetadata? metadata = null,
            long? offset = null, bool cancel = false)
        {
            var device = Request.Headers["X-Device-Id"].ToString();
            if (!Guid.TryParseExact(device, "D", out var deviceId) || id == Guid.Empty)
                return BadRequest(new { code = "INVALID_SESSION", message = "Identificação de sessão inválida." });

            var result = await _transferService.StreamUploadAsync(id, deviceId.ToString("D"), metadata,
                offset, Request.ContentLength, offset.HasValue ? Request.Body : null, cancel, HttpContext.RequestAborted);
            return StreamResult(result);
        }

        private IActionResult StreamResult(Command.Models.ChunkUploadResult result)
        {
            if (result.Success) return Ok(result);

            int status = result.ErrorCode switch
            {
                "SESSION_EXPIRED" => StatusCodes.Status410Gone,
                "DESTINATION_EXPIRED" => StatusCodes.Status403Forbidden,
                "FILE_ALREADY_EXISTS" or "INVALID_CHUNK_OFFSET" or "SOURCE_CHANGED" or "PUBLISH_UNCERTAIN" => StatusCodes.Status409Conflict,
                "NO_SPACE" => StatusCodes.Status507InsufficientStorage,
                _ => StatusCodes.Status400BadRequest,
            };
            return StatusCode(status, new { code = result.ErrorCode, message = result.ErrorMessage });
        }
        /// <summary>Pastas de destino nomeadas para upload. Expõe só id, nome e ícone — nunca o caminho.</summary>
        [HttpGet("destinations")]
        public IActionResult ListDestinations() =>
            Ok(_destinations.List().Select(d => new { d.Id, d.Name, d.Icon }));

        private string GetRequestingDeviceId()
        {
            if (Request.Headers.TryGetValue("X-Device-Id", out var devId) && !string.IsNullOrWhiteSpace(devId))
            {
                return devId.ToString();
            }

            return "authorized_paired_device";
        }

        /// <summary>
        /// Lista os arquivos autorizados na raiz de saída ('outbound').
        /// </summary>
        [HttpGet("{rootId}")]
        public async Task<IActionResult> ListFiles([FromRoute] string rootId)
        {
            try
            {
                var files = await _transferService.ListFilesAsync(rootId, GetRequestingDeviceId(), HttpContext.RequestAborted);
                return Ok(files);
            }
            catch (InvalidOperationException ex)
            {
                return BadRequest(new { code = "INVALID_ROOT", message = ex.Message });
            }
        }

        /// <summary>
        /// Navega pelos subdiretórios e arquivos dentro das pastas autorizadas ('outbound', 'inbound' ou pastas de destino cadastradas).
        /// Protegido rigorosamente contra path traversal e symlinks.
        /// </summary>
        [HttpGet("{rootId}/browse")]
        public IActionResult BrowseDirectory([FromRoute] string rootId, [FromQuery] string? subPath)
        {
            var result = _transferService.BrowseDirectory(rootId, subPath, GetRequestingDeviceId());
            if (!result.Success)
            {
                return result.ErrorCode switch
                {
                    "DIRECTORY_NOT_FOUND" => NotFound(new { code = result.ErrorCode, message = result.ErrorMessage }),
                    "PATH_TRAVERSAL" or "INVALID_PATH_PATTERN" or "RESERVED_FILENAME" or "INVALID_ROOT"
                        => BadRequest(new { code = result.ErrorCode, message = result.ErrorMessage }),
                    "ACCESS_DENIED" => StatusCode(403, new { code = result.ErrorCode, message = result.ErrorMessage }),
                    _ => BadRequest(new { code = result.ErrorCode, message = result.ErrorMessage })
                };
            }

            return Ok(new
            {
                rootId = result.RootId,
                currentPath = result.CurrentPath,
                items = result.Items
            });
        }

        /// <summary>
        /// Baixa um arquivo localizado em qualquer subpasta autorizada ('outbound', 'inbound' ou pastas de destino cadastradas).
        /// </summary>
        [HttpGet("{rootId}/download")]
        public Task<IActionResult> DownloadFileByPath(
            [FromRoute] string rootId,
            [FromQuery] string path,
            [FromQuery] long? offset = null,
            [FromQuery] long? length = null)
        {
            if (string.IsNullOrWhiteSpace(path))
            {
                return Task.FromResult<IActionResult>(
                    BadRequest(new { code = "EMPTY_PATH", message = "O parâmetro path é obrigatório." }));
            }

            return DownloadFile(rootId, path, offset, length);
        }

        /// <summary>
        /// Baixa um arquivo de uma raiz autorizada com validação de caminho e hash SHA-256 no cabeçalho.
        /// Suporta fatiamento por bloco com offset e length.
        /// </summary>
        [HttpGet("{rootId}/{fileName}")]
        public async Task<IActionResult> DownloadFile(
            [FromRoute] string rootId,
            [FromRoute] string fileName,
            [FromQuery] long? offset = null,
            [FromQuery] long? length = null)
        {
            var result = await _transferService.GetFileForDownloadAsync(
                rootId,
                fileName,
                GetRequestingDeviceId(),
                offset,
                length,
                HttpContext.RequestAborted);
            if (!result.Success)
            {
                return result.ErrorCode switch
                {
                    "FILE_NOT_FOUND" => NotFound(new { code = result.ErrorCode, message = result.ErrorMessage }),
                    "INVALID_RANGE" => StatusCode(416, new { code = result.ErrorCode, message = result.ErrorMessage }),
                    "PATH_TRAVERSAL" or "INVALID_FILENAME" or "INVALID_FILENAME_PATTERN" or "INVALID_PATH_PATTERN" or "RESERVED_FILENAME" or "BLOCKED_EXTENSION" or "INVALID_ROOT"
                        => BadRequest(new { code = result.ErrorCode, message = result.ErrorMessage }),
                    "ACCESS_DENIED" => StatusCode(403, new { code = result.ErrorCode, message = result.ErrorMessage }),
                    _ => BadRequest(new { code = result.ErrorCode, message = result.ErrorMessage })
                };
            }

            Response.Headers.Append("Accept-Ranges", "bytes");
            Response.Headers.Append("X-File-Size", result.SizeBytes.ToString());

            if (!string.IsNullOrEmpty(result.Sha256))
            {
                Response.Headers.Append("X-Checksum-Sha256", result.Sha256);
            }

            if (result.IsChunked)
            {
                long end = result.Offset + result.ChunkLength - 1;
                Response.Headers.Append("Content-Range", $"bytes {result.Offset}-{end}/{result.SizeBytes}");
                Response.StatusCode = StatusCodes.Status206PartialContent;
                return File(result.Stream!, result.ContentType, result.FileName);
            }

            return File(result.Stream!, result.ContentType, result.FileName, enableRangeProcessing: true);
        }

        /// <summary>
        /// Cria uma subpasta dentro de uma raiz gravável ('inbound' ou pasta de destino).
        /// </summary>
        [HttpPost("{rootId}/mkdir")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public IActionResult CreateDirectory([FromRoute] string rootId, [FromBody] CreateDirectoryRequest? request)
        {
            if (request is null || string.IsNullOrWhiteSpace(request.Name))
            {
                return BadRequest(new { code = "INVALID_NAME", message = "O nome da pasta é obrigatório." });
            }

            var result = _transferService.CreateDirectory(rootId, request.SubPath, request.Name, GetRequestingDeviceId());
            if (!result.Success)
            {
                return MapFileManagementError(result);
            }

            return Ok(result.Item);
        }

        /// <summary>
        /// Renomeia um arquivo ou subpasta dentro de uma raiz gravável.
        /// </summary>
        [HttpPost("{rootId}/rename")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public IActionResult RenameItem([FromRoute] string rootId, [FromBody] RenameItemRequest? request)
        {
            if (request is null || string.IsNullOrWhiteSpace(request.RelativePath) || string.IsNullOrWhiteSpace(request.NewName))
            {
                return BadRequest(new { code = "INVALID_PARAMETERS", message = "relativePath e newName são obrigatórios." });
            }

            var result = _transferService.RenameItem(rootId, request.RelativePath, request.NewName, GetRequestingDeviceId());
            if (!result.Success)
            {
                return MapFileManagementError(result);
            }

            return Ok(result.Item);
        }

        /// <summary>
        /// Move um arquivo ou subpasta de uma raiz gravável para a Lixeira do Windows.
        /// </summary>
        [HttpPost("{rootId}/delete")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public IActionResult DeleteItem([FromRoute] string rootId, [FromBody] DeleteItemRequest? request)
        {
            if (request is null || string.IsNullOrWhiteSpace(request.RelativePath))
            {
                return BadRequest(new { code = "INVALID_PARAMETERS", message = "relativePath é obrigatório." });
            }

            var result = _transferService.DeleteItem(rootId, request.RelativePath, GetRequestingDeviceId());
            if (!result.Success)
            {
                return MapFileManagementError(result);
            }

            return Ok(new { deletedPath = result.DeletedPath });
        }

        public sealed class TransferPathsRequest
        {
            public System.Collections.Generic.List<string>? Paths { get; set; }
        }

        /// <summary>
        /// Compacta e transmite via streaming um arquivo ZIP com pastas e/ou arquivos selecionados.
        /// </summary>
        [HttpPost("{rootId}/download-archive")]
        public async Task<IActionResult> DownloadArchive(
            [FromRoute] string rootId,
            [FromBody] TransferPathsRequest? request)
        {
            if (request?.Paths == null || request.Paths.Count == 0)
            {
                return BadRequest(new { code = "EMPTY_SELECTION", message = "Informe ao menos um caminho para compactar." });
            }

            var plan = _transferService.PrepareArchiveDownload(rootId, request.Paths, GetRequestingDeviceId());
            if (!plan.Success)
            {
                return plan.ErrorCode switch
                {
                    "ITEM_NOT_FOUND" or "EMPTY_ARCHIVE" => NotFound(new { code = plan.ErrorCode, message = plan.ErrorMessage }),
                    "ARCHIVE_LIMIT_EXCEEDED" => StatusCode(StatusCodes.Status413PayloadTooLarge, new { code = plan.ErrorCode, message = plan.ErrorMessage }),
                    "ACCESS_DENIED" or "INVALID_ROOT" => StatusCode(StatusCodes.Status403Forbidden, new { code = plan.ErrorCode, message = plan.ErrorMessage }),
                    _ => BadRequest(new { code = plan.ErrorCode, message = plan.ErrorMessage })
                };
            }

            Response.ContentType = "application/zip";
            Response.Headers["Content-Disposition"] = $"attachment; filename=\"{plan.ArchiveFileName}\"";
            Response.Headers["X-Archive-File-Count"] = plan.Entries.Count.ToString(System.Globalization.CultureInfo.InvariantCulture);
            Response.Headers["X-Archive-Skipped-Symlinks"] = plan.SkippedSymlinks.ToString(System.Globalization.CultureInfo.InvariantCulture);
            Response.Headers["X-Archive-Skipped-Blocked"] = plan.SkippedBlocked.ToString(System.Globalization.CultureInfo.InvariantCulture);

            await _transferService.WriteArchiveAsync(plan, Response.Body, HttpContext.RequestAborted);
            return new EmptyResult();
        }

        /// <summary>
        /// Move múltiplos arquivos ou subpastas de uma raiz gravável para a Lixeira do Windows.
        /// </summary>
        [HttpPost("{rootId}/delete-batch")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public IActionResult DeleteBatch(
            [FromRoute] string rootId,
            [FromBody] TransferPathsRequest? request)
        {
            if (request?.Paths == null || request.Paths.Count == 0)
            {
                return BadRequest(new { code = "EMPTY_SELECTION", message = "Informe ao menos um caminho para excluir." });
            }

            var result = _transferService.DeleteBatch(rootId, request.Paths, GetRequestingDeviceId());
            return Ok(result);
        }

        /// <summary>
        /// Abre um arquivo seguro de uma raiz autorizada com o aplicativo padrão do PC.
        /// </summary>
        [HttpPost("{rootId}/open")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public IActionResult OpenFileOnPc(
            [FromRoute] string rootId,
            [FromBody] OpenFileRequest? request)
        {
            if (request is null || string.IsNullOrWhiteSpace(request.RelativePath))
            {
                return BadRequest(new { code = "INVALID_PARAMETERS", message = "relativePath é obrigatório." });
            }

            var result = _transferService.OpenFileOnPc(rootId, request.RelativePath, GetRequestingDeviceId());
            if (!result.Success)
            {
                return result.ErrorCode switch
                {
                    "FILE_NOT_FOUND" => NotFound(new { code = result.ErrorCode, message = result.ErrorMessage }),
                    "ACCESS_DENIED" => StatusCode(StatusCodes.Status403Forbidden, new { code = result.ErrorCode, message = result.ErrorMessage }),
                    "OPERATION_FAILED" or "OPEN_FAILED" => StatusCode(StatusCodes.Status500InternalServerError, new { code = result.ErrorCode, message = result.ErrorMessage }),
                    _ => BadRequest(new { code = result.ErrorCode, message = result.ErrorMessage }),
                };
            }

            return Ok(new { openedPath = result.OpenedPath, fileName = result.FileName });
        }

        /// <summary>
        /// Gera e devolve uma miniatura de imagem em cache para um arquivo autorizado.
        /// </summary>
        [HttpGet("{rootId}/thumbnail")]
        public async Task<IActionResult> GetFileThumbnail(
            [FromRoute] string rootId,
            [FromQuery] string path,
            [FromQuery] int maxDimension = 256)
        {
            if (string.IsNullOrWhiteSpace(path))
            {
                return BadRequest(new { code = "EMPTY_PATH", message = "O parâmetro path é obrigatório." });
            }

            var result = await _transferService.GetThumbnailAsync(
                rootId,
                path,
                maxDimension,
                HttpContext.RequestAborted);

            if (!result.Success)
            {
                return result.ErrorCode switch
                {
                    "FILE_NOT_FOUND" => NotFound(new { code = result.ErrorCode, message = result.ErrorMessage }),
                    "ACCESS_DENIED" => StatusCode(StatusCodes.Status403Forbidden, new { code = result.ErrorCode, message = result.ErrorMessage }),
                    "FILE_TOO_LARGE" => StatusCode(StatusCodes.Status413PayloadTooLarge, new { code = result.ErrorCode, message = result.ErrorMessage }),
                    "UNSUPPORTED_MEDIA_TYPE" or "UNSUPPORTED_IMAGE_FORMAT" => StatusCode(StatusCodes.Status415UnsupportedMediaType, new { code = result.ErrorCode, message = result.ErrorMessage }),
                    _ => BadRequest(new { code = result.ErrorCode, message = result.ErrorMessage }),
                };
            }

            Response.Headers["Cache-Control"] = "private, max-age=300";
            if (!string.IsNullOrEmpty(result.ETag))
            {
                Response.Headers["ETag"] = result.ETag;
                if (string.Equals(Request.Headers["If-None-Match"].ToString(), result.ETag, StringComparison.Ordinal))
                {
                    return StatusCode(StatusCodes.Status304NotModified);
                }
            }

            return File(result.Bytes!, result.ContentType);
        }

        /// <summary>
        /// Copia um lote de arquivos ou pastas para o diretório de destino autorizado.
        /// </summary>
        [HttpPost("{rootId}/copy")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public IActionResult CopyBatch(
            [FromRoute] string rootId,
            [FromBody] BatchCopyMoveRequest? request)
        {
            if (request?.Paths == null || request.Paths.Count == 0)
            {
                return BadRequest(new { code = "EMPTY_SELECTION", message = "Informe ao menos um caminho para copiar." });
            }

            var result = _transferService.CopyBatch(
                rootId,
                request.SourceRootId,
                request.Paths,
                request.DestinationSubPath,
                request.ConflictPolicy,
                GetRequestingDeviceId());

            return MapBatchTransferResult(result);
        }

        /// <summary>
        /// Move um lote de arquivos ou pastas para o diretório de destino autorizado.
        /// </summary>
        [HttpPost("{rootId}/move")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public IActionResult MoveBatch(
            [FromRoute] string rootId,
            [FromBody] BatchCopyMoveRequest? request)
        {
            if (request?.Paths == null || request.Paths.Count == 0)
            {
                return BadRequest(new { code = "EMPTY_SELECTION", message = "Informe ao menos um caminho para mover." });
            }

            var result = _transferService.MoveBatch(
                rootId,
                request.SourceRootId,
                request.Paths,
                request.DestinationSubPath,
                request.ConflictPolicy,
                GetRequestingDeviceId());

            return MapBatchTransferResult(result);
        }

        private IActionResult MapBatchTransferResult(BatchTransferResult result)
        {
            if (!string.IsNullOrEmpty(result.ErrorCode))
            {
                return result.ErrorCode switch
                {
                    "DIRECTORY_NOT_FOUND" => NotFound(new { code = result.ErrorCode, message = result.ErrorMessage }),
                    "ACCESS_DENIED" => StatusCode(StatusCodes.Status403Forbidden, new { code = result.ErrorCode, message = result.ErrorMessage }),
                    _ => BadRequest(new { code = result.ErrorCode, message = result.ErrorMessage }),
                };
            }

            return Ok(result);
        }

        private IActionResult MapFileManagementError(FileManagementResult result) =>
            result.ErrorCode switch
            {
                "ITEM_NOT_FOUND" or "DIRECTORY_NOT_FOUND" => NotFound(new { code = result.ErrorCode, message = result.ErrorMessage }),
                "ALREADY_EXISTS" or "ITEM_LOCKED" => Conflict(new { code = result.ErrorCode, message = result.ErrorMessage }),
                "ACCESS_DENIED" => StatusCode(StatusCodes.Status403Forbidden, new { code = result.ErrorCode, message = result.ErrorMessage }),
                _ => BadRequest(new { code = result.ErrorCode, message = result.ErrorMessage }),
            };

        /// <summary>
        /// Envia um bloco de arquivo para upload resumível na raiz 'inbound'.
        /// </summary>
        [HttpPost("upload/chunk")]
        [RequestSizeLimit(10 * 1024 * 1024)] // 10 MB limit per chunk (chunks are 4 MB)
        public async Task<IActionResult> UploadChunk(
            [FromForm] string uploadId,
            [FromForm] string fileName,
            [FromForm] long offset,
            [FromForm] long totalSize,
            [FromForm] bool isLastChunk,
            [FromForm] IFormFile? chunk,
            [FromForm] string? rootId,
            [FromForm] string? expectedSha256,
            [FromForm] string? requestId,
            [FromForm] string? conflictPolicy,
            [FromForm] string? subPath = null)
        {
            if (chunk == null || chunk.Length == 0)
            {
                return BadRequest(new { code = "EMPTY_CHUNK", message = "Nenhum dado recebido no bloco." });
            }

            string actualRoot = string.IsNullOrWhiteSpace(rootId) ? "inbound" : rootId;
            using var stream = chunk.OpenReadStream();

            var result = await _transferService.UploadChunkAsync(
                uploadId,
                actualRoot,
                fileName,
                offset,
                totalSize,
                isLastChunk,
                stream,
                expectedSha256,
                GetRequestingDeviceId(),
                requestId,
                conflictPolicy,
                subPath);

            if (!result.Success)
            {
                return result.ErrorCode switch
                {
                    "FILE_ALREADY_EXISTS" => Conflict(new { code = result.ErrorCode, message = result.ErrorMessage }),
                    "FILE_TOO_LARGE" => StatusCode(413, new { code = result.ErrorCode, message = result.ErrorMessage }),
                    "CHECKSUM_MISMATCH" => BadRequest(new { code = result.ErrorCode, message = result.ErrorMessage }),
                    "CHUNK_OFFSET_GAP" => Conflict(new { code = result.ErrorCode, message = result.ErrorMessage }),
                    "PART_NOT_FOUND" => NotFound(new { code = result.ErrorCode, message = result.ErrorMessage }),
                    _ => BadRequest(new { code = result.ErrorCode, message = result.ErrorMessage })
                };
            }

            return Ok(result);
        }

        /// <summary>
        /// Consulta o status e progresso de um upload resumível em andamento.
        /// </summary>
        [HttpGet("upload/status")]
        public IActionResult GetUploadStatus(
            [FromQuery] string uploadId,
            [FromQuery] string fileName,
            [FromQuery] string? rootId = null,
            [FromQuery] string? subPath = null)
        {
            if (string.IsNullOrWhiteSpace(uploadId) || string.IsNullOrWhiteSpace(fileName))
            {
                return BadRequest(new { code = "INVALID_PARAMETERS", message = "uploadId e fileName são obrigatórios." });
            }

            string actualRoot = string.IsNullOrWhiteSpace(rootId) ? "inbound" : rootId;
            var status = _transferService.GetUploadStatus(uploadId, actualRoot, fileName, subPath);
            return Ok(status);
        }

        /// <summary>
        /// Envia um arquivo com validação SHA-256 e gravação temporária atômica para a raiz 'inbound'.
        /// </summary>
        [HttpPost("upload")]
        [RequestSizeLimit(105 * 1024 * 1024)] // 105 MB request limit
        public async Task<IActionResult> UploadFile(
            [FromForm] IFormFile? file,
            [FromForm] string? rootId,
            [FromForm] string? expectedSha256,
            [FromForm] string? requestId,
            [FromForm] string? conflictPolicy,
            [FromForm] string? subPath = null)
        {
            if (file == null || file.Length == 0)
            {
                return BadRequest(new { code = "EMPTY_FILE", message = "Nenhum arquivo enviado no formulário." });
            }

            string actualRoot = string.IsNullOrWhiteSpace(rootId) ? "inbound" : rootId;
            string fileName = Path.GetFileName(file.FileName);

            using var stream = file.OpenReadStream();
            var result = await _transferService.UploadFileAsync(
                actualRoot,
                fileName,
                stream,
                expectedSha256,
                GetRequestingDeviceId(),
                requestId,
                conflictPolicy,
                subPath);

            if (!result.Success)
            {
                return result.ErrorCode switch
                {
                    "FILE_ALREADY_EXISTS" => Conflict(new { code = result.ErrorCode, message = result.ErrorMessage }),
                    "FILE_TOO_LARGE" => StatusCode(413, new { code = result.ErrorCode, message = result.ErrorMessage }),
                    "CHECKSUM_MISMATCH" => BadRequest(new { code = result.ErrorCode, message = result.ErrorMessage }),
                    "PATH_TRAVERSAL" or "BLOCKED_EXTENSION" or "INVALID_FILENAME" or "INVALID_FILENAME_PATTERN" or "RESERVED_FILENAME"
                        => BadRequest(new { code = result.ErrorCode, message = result.ErrorMessage }),
                    _ => StatusCode(500, new { code = result.ErrorCode, message = result.ErrorMessage })
                };
            }

            return Ok(result.Item);
        }
    }
}

using System;
using System.IO;
using Command.Models;
using Microsoft.Extensions.Logging;
using Microsoft.VisualBasic.FileIO;

namespace Command.Services.Transfers
{
    internal sealed class FileManagementHandler
    {
        private readonly Func<string, string?> _resolveUploadRoot;
        private readonly IJobHistoryService _jobHistoryService;
        private readonly ILogger _logger;
        private readonly Action<string, bool>? _deleteActionOverride;

        public FileManagementHandler(
            Func<string, string?> resolveUploadRoot,
            IJobHistoryService jobHistoryService,
            ILogger logger,
            Action<string, bool>? deleteActionOverride = null)
        {
            _resolveUploadRoot = resolveUploadRoot;
            _jobHistoryService = jobHistoryService;
            _logger = logger;
            _deleteActionOverride = deleteActionOverride;
        }

        public FileManagementResult CreateDirectory(
            string rootId,
            string? parentSubPath,
            string? folderName,
            string requestingDeviceId)
        {
            var root = _resolveUploadRoot(rootId);
            if (root == null)
            {
                return Fail("INVALID_ROOT", "Raiz de destino inválida ou somente leitura.");
            }

            var nameCheck = TransferPathPolicy.ValidateDirectoryName(folderName);
            if (!nameCheck.IsValid)
            {
                return Fail(nameCheck.ErrorCode, nameCheck.ErrorMessage);
            }

            if (!TransferPathPolicy.TryResolveSubDirectory(
                    root,
                    parentSubPath,
                    out var parentDir,
                    out var normalizedParent,
                    out var errCode,
                    out var errMsg))
            {
                return Fail(errCode, errMsg);
            }

            string targetPath = Path.GetFullPath(Path.Combine(parentDir, nameCheck.CleanName));
            if (!TransferPathPolicy.IsPathWithinDirectory(targetPath, root))
            {
                return Fail("PATH_TRAVERSAL", "Caminho fora dos limites autorizados da raiz.");
            }

            if (Directory.Exists(targetPath) || File.Exists(targetPath))
            {
                return Fail("ALREADY_EXISTS", $"Já existe um item chamado '{nameCheck.CleanName}'.");
            }

            try
            {
                var created = Directory.CreateDirectory(targetPath);
                string relPath = string.IsNullOrEmpty(normalizedParent)
                    ? nameCheck.CleanName
                    : $"{normalizedParent}/{nameCheck.CleanName}";

                RecordAudit("transfer.mkdir", $"{rootId}/{relPath}", requestingDeviceId);
                return new FileManagementResult
                {
                    Success = true,
                    Item = new DirectoryItemDto
                    {
                        Name = created.Name,
                        RelativePath = relPath,
                        SizeBytes = 0,
                        ModifiedAtUtc = created.LastWriteTimeUtc,
                        Extension = string.Empty,
                        IsDirectory = true,
                    },
                };
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                _logger.LogWarning(ex, "Falha ao criar pasta em {RootId}", rootId);
                return Fail("OPERATION_FAILED", $"Não foi possível criar a pasta: {ex.Message}");
            }
        }

        public FileManagementResult RenameItem(
            string rootId,
            string? relativePath,
            string? newName,
            string requestingDeviceId)
        {
            var root = _resolveUploadRoot(rootId);
            if (root == null)
            {
                return Fail("INVALID_ROOT", "Raiz de destino inválida ou somente leitura.");
            }

            if (string.IsNullOrWhiteSpace(relativePath))
            {
                return Fail("INVALID_PATH_PATTERN", "Não é permitido renomear a pasta raiz.");
            }

            var pathCheck = TransferPathPolicy.ValidateSubPath(relativePath);
            if (!pathCheck.IsValid || string.IsNullOrEmpty(pathCheck.NormalizedSubPath))
            {
                return Fail(
                    string.IsNullOrEmpty(pathCheck.ErrorCode) ? "INVALID_PATH_PATTERN" : pathCheck.ErrorCode,
                    string.IsNullOrEmpty(pathCheck.ErrorMessage) ? "Caminho inválido." : pathCheck.ErrorMessage);
            }

            string normalizedSource = pathCheck.NormalizedSubPath;
            string sourcePath = Path.GetFullPath(Path.Combine(root, normalizedSource.Replace('/', Path.DirectorySeparatorChar)));
            if (!TransferPathPolicy.IsPathWithinDirectory(sourcePath, root))
            {
                return Fail("PATH_TRAVERSAL", "Caminho fora dos limites autorizados da raiz.");
            }

            bool isDir = Directory.Exists(sourcePath);
            bool isFile = !isDir && File.Exists(sourcePath);
            if (!isDir && !isFile)
            {
                return Fail("ITEM_NOT_FOUND", "Item não encontrado.");
            }

            string sourceName = Path.GetFileName(sourcePath);
            if (TransferPathPolicy.IsProtectedUploadTempName(sourceName))
            {
                return Fail("ACCESS_DENIED", "Não é permitido renomear arquivos temporários de upload em andamento.");
            }

            string parentDir = Path.GetDirectoryName(sourcePath)!;
            if (TransferPathPolicy.HasReparsePointInPath(root, parentDir) || IsReparsePoint(sourcePath))
            {
                return Fail("ACCESS_DENIED", "Links simbólicos ou junctions não são permitidos.");
            }

            string cleanNewName;
            if (isDir)
            {
                var dirCheck = TransferPathPolicy.ValidateDirectoryName(newName);
                if (!dirCheck.IsValid)
                {
                    return Fail(dirCheck.ErrorCode, dirCheck.ErrorMessage);
                }
                cleanNewName = dirCheck.CleanName;
            }
            else
            {
                var fileCheck = TransferPathPolicy.ValidateFileName(newName);
                if (!fileCheck.IsValid)
                {
                    return Fail(fileCheck.ErrorCode, fileCheck.ErrorMessage);
                }
                cleanNewName = fileCheck.CleanFileName;
            }

            if (TransferPathPolicy.IsProtectedUploadTempName(cleanNewName))
            {
                return Fail("INVALID_FILENAME_PATTERN", "Nome reservado para arquivos temporários de upload.");
            }

            string destinationPath = Path.GetFullPath(Path.Combine(parentDir, cleanNewName));
            if (!TransferPathPolicy.IsPathWithinDirectory(destinationPath, root))
            {
                return Fail("PATH_TRAVERSAL", "Destino fora dos limites autorizados da raiz.");
            }

            bool samePath = string.Equals(sourcePath, destinationPath, StringComparison.OrdinalIgnoreCase);
            if (!samePath && (File.Exists(destinationPath) || Directory.Exists(destinationPath)))
            {
                return Fail("ALREADY_EXISTS", $"Já existe um item chamado '{cleanNewName}'.");
            }

            try
            {
                if (!samePath)
                {
                    if (isDir)
                    {
                        Directory.Move(sourcePath, destinationPath);
                    }
                    else
                    {
                        File.Move(sourcePath, destinationPath);
                    }
                }

                string parentRel = normalizedSource.Contains('/')
                    ? normalizedSource[..normalizedSource.LastIndexOf('/')]
                    : string.Empty;
                string newRel = string.IsNullOrEmpty(parentRel) ? cleanNewName : $"{parentRel}/{cleanNewName}";

                RecordAudit("transfer.rename", $"{rootId}/{normalizedSource} -> {newRel}", requestingDeviceId);

                DirectoryItemDto dto;
                if (isDir)
                {
                    var di = new DirectoryInfo(destinationPath);
                    dto = new DirectoryItemDto
                    {
                        Name = di.Name,
                        RelativePath = newRel,
                        SizeBytes = 0,
                        ModifiedAtUtc = di.LastWriteTimeUtc,
                        Extension = string.Empty,
                        IsDirectory = true,
                    };
                }
                else
                {
                    var fi = new FileInfo(destinationPath);
                    dto = new DirectoryItemDto
                    {
                        Name = fi.Name,
                        RelativePath = newRel,
                        SizeBytes = fi.Length,
                        ModifiedAtUtc = fi.LastWriteTimeUtc,
                        Extension = fi.Extension.ToLowerInvariant(),
                        IsDirectory = false,
                    };
                }

                return new FileManagementResult { Success = true, Item = dto };
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                _logger.LogWarning(ex, "Falha ao renomear item em {RootId}", rootId);
                return Fail("OPERATION_FAILED", $"Não foi possível renomear o item: {ex.Message}");
            }
        }

        public FileManagementResult DeleteItem(
            string rootId,
            string? relativePath,
            string requestingDeviceId)
        {
            var root = _resolveUploadRoot(rootId);
            if (root == null)
            {
                return Fail("INVALID_ROOT", "Raiz de destino inválida ou somente leitura.");
            }

            if (string.IsNullOrWhiteSpace(relativePath))
            {
                return Fail("INVALID_PATH_PATTERN", "Não é permitido excluir a pasta raiz.");
            }

            var pathCheck = TransferPathPolicy.ValidateSubPath(relativePath);
            if (!pathCheck.IsValid || string.IsNullOrEmpty(pathCheck.NormalizedSubPath))
            {
                return Fail(
                    string.IsNullOrEmpty(pathCheck.ErrorCode) ? "INVALID_PATH_PATTERN" : pathCheck.ErrorCode,
                    string.IsNullOrEmpty(pathCheck.ErrorMessage) ? "Caminho inválido." : pathCheck.ErrorMessage);
            }

            string normalizedTarget = pathCheck.NormalizedSubPath;
            string targetPath = Path.GetFullPath(Path.Combine(root, normalizedTarget.Replace('/', Path.DirectorySeparatorChar)));
            if (!TransferPathPolicy.IsPathWithinDirectory(targetPath, root))
            {
                return Fail("PATH_TRAVERSAL", "Caminho fora dos limites autorizados da raiz.");
            }

            bool isDir = Directory.Exists(targetPath);
            bool isFile = !isDir && File.Exists(targetPath);
            if (!isDir && !isFile)
            {
                return Fail("ITEM_NOT_FOUND", "Item não encontrado.");
            }

            string targetName = Path.GetFileName(targetPath);
            if (TransferPathPolicy.IsProtectedUploadTempName(targetName))
            {
                return Fail("ACCESS_DENIED", "Não é permitido excluir arquivos temporários de upload em andamento.");
            }

            string parentDir = Path.GetDirectoryName(targetPath)!;
            if (TransferPathPolicy.HasReparsePointInPath(root, parentDir) || IsReparsePoint(targetPath))
            {
                return Fail("ACCESS_DENIED", "Links simbólicos ou junctions não são permitidos.");
            }

            try
            {
                if (_deleteActionOverride != null)
                {
                    _deleteActionOverride(targetPath, isDir);
                }
                else
                {
                    MoveToRecycleBin(targetPath, isDir);
                }

                RecordAudit("transfer.delete", $"{rootId}/{normalizedTarget}", requestingDeviceId);
                return new FileManagementResult
                {
                    Success = true,
                    DeletedPath = normalizedTarget,
                };
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                _logger.LogWarning(ex, "Falha ao excluir item em {RootId}", rootId);
                return Fail("ITEM_LOCKED", $"Não foi possível excluir o item (pode estar em uso): {ex.Message}");
            }
        }

        private static void MoveToRecycleBin(string path, bool isDirectory)
        {
            if (OperatingSystem.IsWindows())
            {
                if (isDirectory)
                {
                    FileSystem.DeleteDirectory(
                        path,
                        UIOption.OnlyErrorDialogs,
                        RecycleOption.SendToRecycleBin,
                        UICancelOption.ThrowException);
                }
                else
                {
                    FileSystem.DeleteFile(
                        path,
                        UIOption.OnlyErrorDialogs,
                        RecycleOption.SendToRecycleBin,
                        UICancelOption.ThrowException);
                }
                return;
            }

            if (isDirectory)
            {
                Directory.Delete(path, recursive: true);
            }
            else
            {
                File.Delete(path);
            }
        }

        private static bool IsReparsePoint(string path)
        {
            try
            {
                return (File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0;
            }
            catch (IOException)
            {
                return true;
            }
            catch (UnauthorizedAccessException)
            {
                return true;
            }
        }

        private void RecordAudit(string action, string target, string deviceId)
        {
            var job = _jobHistoryService.GetOrCreateJob(Guid.NewGuid().ToString("N"), action, target, deviceId, out _);
            _jobHistoryService.UpdateJob(job.Id, "succeeded");
        }

        private static FileManagementResult Fail(string code, string message) =>
            new() { Success = false, ErrorCode = code, ErrorMessage = message };
    }
}

using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using Command.Models;
using Microsoft.Extensions.Logging;
using Microsoft.VisualBasic.FileIO;

namespace Command.Services.Transfers
{
    internal sealed class FileManagementHandler
    {
        private const int MaxBatchItems = 200;
        private const int MaxRecursiveDepth = 16;
        private const int MaxRecursiveFiles = 1000;

        private readonly Func<string, string?> _resolveUploadRoot;
        private readonly Func<string, string?> _resolveAuthorizedRoot;
        private readonly IJobHistoryService _jobHistoryService;
        private readonly ILogger _logger;
        private readonly Action<string, bool>? _deleteActionOverride;

        internal Action<string, string>? MoveDirectoryOverride { get; set; }

        public FileManagementHandler(
            Func<string, string?> resolveUploadRoot,
            IJobHistoryService jobHistoryService,
            ILogger logger,
            Action<string, bool>? deleteActionOverride = null,
            Func<string, string?>? resolveAuthorizedRoot = null)
        {
            _resolveUploadRoot = resolveUploadRoot;
            _resolveAuthorizedRoot = resolveAuthorizedRoot ?? resolveUploadRoot;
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

        public BatchTransferResult CopyBatch(
            string destinationRootId,
            string? sourceRootId,
            IReadOnlyList<string> relativePaths,
            string? destinationSubPath,
            string? conflictPolicy,
            string requestingDeviceId) =>
            TransferBatch(destinationRootId, sourceRootId, relativePaths, destinationSubPath, conflictPolicy, requestingDeviceId, isMove: false);

        public BatchTransferResult MoveBatch(
            string destinationRootId,
            string? sourceRootId,
            IReadOnlyList<string> relativePaths,
            string? destinationSubPath,
            string? conflictPolicy,
            string requestingDeviceId) =>
            TransferBatch(destinationRootId, sourceRootId, relativePaths, destinationSubPath, conflictPolicy, requestingDeviceId, isMove: true);

        private BatchTransferResult TransferBatch(
            string destinationRootId,
            string? sourceRootId,
            IReadOnlyList<string> relativePaths,
            string? destinationSubPath,
            string? conflictPolicy,
            string requestingDeviceId,
            bool isMove)
        {
            if (relativePaths == null || relativePaths.Count == 0)
            {
                return new BatchTransferResult(0, 0, 0, Array.Empty<BatchTransferItemResult>());
            }

            var destRoot = _resolveUploadRoot(destinationRootId);
            if (destRoot == null)
            {
                return new BatchTransferResult(
                    0, 0, 0, Array.Empty<BatchTransferItemResult>(),
                    "INVALID_ROOT", "Raiz de destino inválida ou somente leitura.");
            }

            string effectiveSourceRootId = string.IsNullOrWhiteSpace(sourceRootId)
                ? destinationRootId
                : sourceRootId.Trim();

            var sourceRoot = isMove
                ? _resolveUploadRoot(effectiveSourceRootId)
                : _resolveAuthorizedRoot(effectiveSourceRootId);
            if (sourceRoot == null)
            {
                return new BatchTransferResult(
                    0, 0, 0, Array.Empty<BatchTransferItemResult>(),
                    "INVALID_ROOT",
                    isMove
                        ? "Raiz de origem inválida ou somente leitura para movimentação."
                        : "Raiz de origem inválida ou não autorizada.");
            }

            string policy = string.IsNullOrWhiteSpace(conflictPolicy) ? "fail" : conflictPolicy.Trim();
            if (policy is not ("fail" or "keepBoth" or "replace"))
            {
                return new BatchTransferResult(
                    0, 0, 0, Array.Empty<BatchTransferItemResult>(),
                    "INVALID_CONFLICT_POLICY", "Política de conflito inválida. Use 'fail', 'keepBoth' ou 'replace'.");
            }

            if (!TransferPathPolicy.TryResolveSubDirectory(
                    destRoot,
                    destinationSubPath,
                    out var destDir,
                    out var normalizedDestSubPath,
                    out var destErrCode,
                    out var destErrMsg))
            {
                return new BatchTransferResult(
                    0, 0, 0, Array.Empty<BatchTransferItemResult>(),
                    destErrCode, destErrMsg);
            }

            var results = new List<BatchTransferItemResult>();
            var seen = new HashSet<string>(TransferPathPolicy.PathComparer);
            int succeeded = 0;
            int failed = 0;

            foreach (var rawPath in relativePaths)
            {
                if (results.Count >= MaxBatchItems)
                {
                    break;
                }

                if (string.IsNullOrWhiteSpace(rawPath))
                {
                    continue;
                }

                var trimmed = rawPath.Trim();
                if (!seen.Add(trimmed))
                {
                    continue;
                }

                var itemResult = TransferSingleItem(
                    effectiveSourceRootId,
                    sourceRoot,
                    destinationRootId,
                    destRoot,
                    destDir,
                    normalizedDestSubPath,
                    trimmed,
                    policy,
                    requestingDeviceId,
                    isMove);

                results.Add(itemResult);
                if (itemResult.Success)
                {
                    succeeded++;
                }
                else
                {
                    failed++;
                }
            }

            return new BatchTransferResult(results.Count, succeeded, failed, results);
        }

        private BatchTransferItemResult TransferSingleItem(
            string sourceRootId,
            string sourceRoot,
            string destinationRootId,
            string destRoot,
            string destDir,
            string normalizedDestSubPath,
            string rawSourcePath,
            string policy,
            string requestingDeviceId,
            bool isMove)
        {
            var pathCheck = TransferPathPolicy.ValidateSubPath(rawSourcePath);
            if (!pathCheck.IsValid || string.IsNullOrEmpty(pathCheck.NormalizedSubPath))
            {
                return new BatchTransferItemResult(
                    rawSourcePath,
                    null,
                    false,
                    string.IsNullOrEmpty(pathCheck.ErrorCode) ? "INVALID_PATH_PATTERN" : pathCheck.ErrorCode,
                    string.IsNullOrEmpty(pathCheck.ErrorMessage) ? "Caminho de origem inválido." : pathCheck.ErrorMessage);
            }

            string normalizedSource = pathCheck.NormalizedSubPath;
            string sourcePath = Path.GetFullPath(Path.Combine(sourceRoot, normalizedSource.Replace('/', Path.DirectorySeparatorChar)));
            if (!TransferPathPolicy.IsPathWithinDirectory(sourcePath, sourceRoot))
            {
                return new BatchTransferItemResult(rawSourcePath, null, false, "PATH_TRAVERSAL", "Caminho de origem fora dos limites autorizados.");
            }

            bool isDir = Directory.Exists(sourcePath);
            bool isFile = !isDir && File.Exists(sourcePath);
            if (!isDir && !isFile)
            {
                return new BatchTransferItemResult(rawSourcePath, null, false, "ITEM_NOT_FOUND", "Item de origem não encontrado.");
            }

            string sourceName = Path.GetFileName(sourcePath);
            if (TransferPathPolicy.IsProtectedUploadTempName(sourceName))
            {
                return new BatchTransferItemResult(rawSourcePath, null, false, "ACCESS_DENIED", "Arquivos temporários de upload não podem ser copiados ou movidos.");
            }

            string parentDir = Path.GetDirectoryName(sourcePath)!;
            if (TransferPathPolicy.HasReparsePointInPath(sourceRoot, parentDir) || IsReparsePoint(sourcePath))
            {
                return new BatchTransferItemResult(rawSourcePath, null, false, "ACCESS_DENIED", "Links simbólicos ou junctions não são permitidos.");
            }

            if (isFile)
            {
                string ext = Path.GetExtension(sourcePath);
                if (TransferPathPolicy.BlockedExtensions.Contains(ext))
                {
                    return new BatchTransferItemResult(rawSourcePath, null, false, "BLOCKED_EXTENSION", $"A extensão '{ext}' não é permitida.");
                }
            }

            if (isDir && IsSameOrSubPath(destDir, sourcePath))
            {
                return new BatchTransferItemResult(
                    rawSourcePath,
                    null,
                    false,
                    "INVALID_DESTINATION",
                    "Não é possível copiar ou mover uma pasta para dentro dela mesma.");
            }

            string initialTargetPath = Path.GetFullPath(Path.Combine(destDir, sourceName));
            if (!TransferPathPolicy.IsPathWithinDirectory(initialTargetPath, destRoot))
            {
                return new BatchTransferItemResult(rawSourcePath, null, false, "PATH_TRAVERSAL", "Destino fora dos limites autorizados da raiz.");
            }

            bool samePath = IsSamePath(sourcePath, initialTargetPath);
            if (samePath && isMove)
            {
                return new BatchTransferItemResult(
                    rawSourcePath,
                    null,
                    false,
                    "INVALID_DESTINATION",
                    "O destino é igual à origem.");
            }

            string finalTargetPath = initialTargetPath;
            bool targetExists = File.Exists(finalTargetPath) || Directory.Exists(finalTargetPath);
            if (targetExists)
            {
                if (policy == "fail")
                {
                    return new BatchTransferItemResult(
                        rawSourcePath,
                        null,
                        false,
                        "ALREADY_EXISTS",
                        $"Já existe um item chamado '{sourceName}' no destino.");
                }

                if (policy == "keepBoth")
                {
                    finalTargetPath = ResolveUniqueDestinationPath(initialTargetPath, isDir);
                }
                else if (policy == "replace")
                {
                    if (samePath)
                    {
                        return new BatchTransferItemResult(
                            rawSourcePath,
                            null,
                            false,
                            "INVALID_DESTINATION",
                            "Não é possível substituir um item por ele mesmo.");
                    }
                }
            }

            try
            {
                if (isFile)
                {
                    if (policy == "replace" && Directory.Exists(finalTargetPath))
                    {
                        Directory.Delete(finalTargetPath, recursive: true);
                    }

                    if (isMove)
                    {
                        MoveFileSafe(sourcePath, finalTargetPath, overwrite: policy == "replace");
                    }
                    else
                    {
                        File.Copy(sourcePath, finalTargetPath, overwrite: policy == "replace");
                    }
                }
                else
                {
                    if (isMove)
                    {
                        MoveDirectorySafe(sourcePath, finalTargetPath, replaceExisting: policy == "replace");
                    }
                    else
                    {
                        if (policy == "replace")
                        {
                            if (File.Exists(finalTargetPath))
                            {
                                File.Delete(finalTargetPath);
                            }
                            else if (Directory.Exists(finalTargetPath))
                            {
                                Directory.Delete(finalTargetPath, recursive: true);
                            }
                        }

                        int copiedCount = 0;
                        CopyDirectoryRecursive(sourcePath, finalTargetPath, depth: 0, ref copiedCount);
                    }
                }

                string finalName = Path.GetFileName(finalTargetPath);
                string destRel = string.IsNullOrEmpty(normalizedDestSubPath)
                    ? finalName
                    : $"{normalizedDestSubPath}/{finalName}";

                RecordAudit(
                    isMove ? "transfer.move" : "transfer.copy",
                    $"{sourceRootId}/{normalizedSource} -> {destinationRootId}/{destRel}",
                    requestingDeviceId);

                return new BatchTransferItemResult(rawSourcePath, destRel, true);
            }
            catch (TransferPolicyException ex)
            {
                return new BatchTransferItemResult(rawSourcePath, null, false, ex.ErrorCode, ex.Message);
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                _logger.LogWarning(ex, "Falha ao {Op} item {Path}", isMove ? "mover" : "copiar", rawSourcePath);
                return new BatchTransferItemResult(
                    rawSourcePath,
                    null,
                    false,
                    "OPERATION_FAILED",
                    $"Não foi possível {(isMove ? "mover" : "copiar")} o item: {ex.Message}");
            }
        }

        private static void MoveFileSafe(string sourcePath, string destinationPath, bool overwrite)
        {
            try
            {
                File.Move(sourcePath, destinationPath, overwrite);
            }
            catch (IOException)
            {
                File.Copy(sourcePath, destinationPath, overwrite);
                File.Delete(sourcePath);
            }
        }

        private void MoveDirectorySafe(string sourcePath, string destinationPath, bool replaceExisting)
        {
            string? backupPath = null;
            bool destinationWasFile = false;

            if (replaceExisting && (File.Exists(destinationPath) || Directory.Exists(destinationPath)))
            {
                destinationWasFile = File.Exists(destinationPath);
                backupPath = $"{destinationPath}.cmd-replace-{Guid.NewGuid():N}.bak";
                if (destinationWasFile)
                {
                    File.Move(destinationPath, backupPath);
                }
                else
                {
                    Directory.Move(destinationPath, backupPath);
                }
            }

            try
            {
                try
                {
                    (MoveDirectoryOverride ?? Directory.Move)(sourcePath, destinationPath);
                    DeleteReplaceBackup(backupPath, destinationWasFile);
                    return;
                }
                catch (IOException)
                {
                    // Fallback entre volumes: valida toda a árvore antes de copiar ou remover a origem,
                    // garantindo que nenhum arquivo bloqueado, link simbólico ou temporário seja perdido.
                }

                int validatedFiles = 0;
                ValidateDirectoryForCrossVolumeMove(sourcePath, depth: 0, ref validatedFiles);

                var copiedSourceFiles = new List<string>();
                var visitedSourceDirs = new List<string>();
                int copiedCount = 0;
                try
                {
                    CopyDirectoryRecursive(
                        sourcePath,
                        destinationPath,
                        depth: 0,
                        ref copiedCount,
                        rejectUnmovableEntries: true,
                        copiedSourceFiles: copiedSourceFiles,
                        visitedSourceDirs: visitedSourceDirs);
                }
                catch
                {
                    TryDeleteDirectory(destinationPath);
                    throw;
                }

                DeleteReplaceBackup(backupPath, destinationWasFile);
                backupPath = null;

                DeleteCopiedSourceEntries(copiedSourceFiles, visitedSourceDirs);
            }
            catch
            {
                RestoreReplaceBackup(backupPath, destinationPath, destinationWasFile);
                throw;
            }
        }

        private static void ValidateDirectoryForCrossVolumeMove(string sourceDir, int depth, ref int fileCount)
        {
            if (depth > MaxRecursiveDepth)
            {
                throw new TransferPolicyException(
                    "TRANSFER_LIMIT_EXCEEDED",
                    $"Profundidade máxima de pastas ({MaxRecursiveDepth}) excedida.");
            }

            if (IsReparsePoint(sourceDir))
            {
                throw new TransferPolicyException(
                    "ACCESS_DENIED",
                    "A pasta contém links simbólicos ou junctions e não pode ser movida entre volumes.");
            }

            foreach (var file in Directory.EnumerateFiles(sourceDir))
            {
                string fileName = Path.GetFileName(file);
                if (TransferPathPolicy.IsProtectedUploadTempName(fileName))
                {
                    throw new TransferPolicyException(
                        "ACCESS_DENIED",
                        "A pasta contém arquivos temporários de upload em andamento e não pode ser movida entre volumes.");
                }

                if (IsReparsePoint(file))
                {
                    throw new TransferPolicyException(
                        "ACCESS_DENIED",
                        "A pasta contém links simbólicos ou junctions e não pode ser movida entre volumes.");
                }

                string ext = Path.GetExtension(file);
                if (TransferPathPolicy.BlockedExtensions.Contains(ext))
                {
                    throw new TransferPolicyException(
                        "BLOCKED_EXTENSION",
                        $"A pasta contém arquivos com extensão bloqueada ('{ext}') e não pode ser movida entre volumes sem perda de dados.");
                }

                fileCount++;
                if (fileCount > MaxRecursiveFiles)
                {
                    throw new TransferPolicyException(
                        "TRANSFER_LIMIT_EXCEEDED",
                        $"Limite máximo de {MaxRecursiveFiles} arquivos por pasta excedido.");
                }
            }

            foreach (var subDir in Directory.EnumerateDirectories(sourceDir))
            {
                if (IsReparsePoint(subDir))
                {
                    throw new TransferPolicyException(
                        "ACCESS_DENIED",
                        "A pasta contém links simbólicos ou junctions e não pode ser movida entre volumes.");
                }

                ValidateDirectoryForCrossVolumeMove(subDir, depth + 1, ref fileCount);
            }
        }

        private static void CopyDirectoryRecursive(
            string sourceDir,
            string destDir,
            int depth,
            ref int copiedFiles,
            bool rejectUnmovableEntries = false,
            List<string>? copiedSourceFiles = null,
            List<string>? visitedSourceDirs = null)
        {
            if (depth > MaxRecursiveDepth)
            {
                throw new TransferPolicyException(
                    "TRANSFER_LIMIT_EXCEEDED",
                    $"Profundidade máxima de pastas ({MaxRecursiveDepth}) excedida.");
            }

            if (IsReparsePoint(sourceDir))
            {
                if (rejectUnmovableEntries)
                {
                    throw new TransferPolicyException(
                        "ACCESS_DENIED",
                        "A pasta contém links simbólicos ou junctions e não pode ser movida entre volumes.");
                }

                return;
            }

            Directory.CreateDirectory(destDir);
            visitedSourceDirs?.Add(sourceDir);

            foreach (var file in Directory.EnumerateFiles(sourceDir))
            {
                string fileName = Path.GetFileName(file);
                if (TransferPathPolicy.IsProtectedUploadTempName(fileName))
                {
                    if (rejectUnmovableEntries)
                    {
                        throw new TransferPolicyException(
                            "ACCESS_DENIED",
                            "A pasta contém arquivos temporários de upload em andamento e não pode ser movida entre volumes.");
                    }

                    continue;
                }

                if (IsReparsePoint(file))
                {
                    if (rejectUnmovableEntries)
                    {
                        throw new TransferPolicyException(
                            "ACCESS_DENIED",
                            "A pasta contém links simbólicos ou junctions e não pode ser movida entre volumes.");
                    }

                    continue;
                }

                string ext = Path.GetExtension(file);
                if (TransferPathPolicy.BlockedExtensions.Contains(ext))
                {
                    if (rejectUnmovableEntries)
                    {
                        throw new TransferPolicyException(
                            "BLOCKED_EXTENSION",
                            $"A pasta contém arquivos com extensão bloqueada ('{ext}') e não pode ser movida entre volumes sem perda de dados.");
                    }

                    continue;
                }

                copiedFiles++;
                if (copiedFiles > MaxRecursiveFiles)
                {
                    throw new TransferPolicyException(
                        "TRANSFER_LIMIT_EXCEEDED",
                        $"Limite máximo de {MaxRecursiveFiles} arquivos por pasta excedido.");
                }

                File.Copy(file, Path.Combine(destDir, fileName), overwrite: true);
                copiedSourceFiles?.Add(file);
            }

            foreach (var subDir in Directory.EnumerateDirectories(sourceDir))
            {
                if (IsReparsePoint(subDir))
                {
                    if (rejectUnmovableEntries)
                    {
                        throw new TransferPolicyException(
                            "ACCESS_DENIED",
                            "A pasta contém links simbólicos ou junctions e não pode ser movida entre volumes.");
                    }

                    continue;
                }

                string subName = Path.GetFileName(subDir);
                CopyDirectoryRecursive(
                    subDir,
                    Path.Combine(destDir, subName),
                    depth + 1,
                    ref copiedFiles,
                    rejectUnmovableEntries,
                    copiedSourceFiles,
                    visitedSourceDirs);
            }
        }

        private static void DeleteCopiedSourceEntries(
            List<string> copiedSourceFiles,
            List<string> visitedSourceDirs)
        {
            foreach (var file in copiedSourceFiles)
            {
                if (File.Exists(file))
                {
                    File.Delete(file);
                }
            }

            for (int i = visitedSourceDirs.Count - 1; i >= 0; i--)
            {
                string dir = visitedSourceDirs[i];
                if (Directory.Exists(dir) &&
                    !IsReparsePoint(dir) &&
                    !Directory.EnumerateFileSystemEntries(dir).Any())
                {
                    Directory.Delete(dir, recursive: false);
                }
            }
        }

        private static void TryDeleteDirectory(string path)
        {
            try
            {
                if (Directory.Exists(path))
                {
                    Directory.Delete(path, recursive: true);
                }
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }

        private static void DeleteReplaceBackup(string? backupPath, bool wasFile)
        {
            if (string.IsNullOrEmpty(backupPath))
            {
                return;
            }

            try
            {
                if (wasFile)
                {
                    if (File.Exists(backupPath))
                    {
                        File.Delete(backupPath);
                    }
                }
                else if (Directory.Exists(backupPath))
                {
                    Directory.Delete(backupPath, recursive: true);
                }
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }

        private static void RestoreReplaceBackup(string? backupPath, string destinationPath, bool wasFile)
        {
            if (string.IsNullOrEmpty(backupPath))
            {
                return;
            }

            try
            {
                if (File.Exists(destinationPath) || Directory.Exists(destinationPath))
                {
                    return;
                }

                if (wasFile)
                {
                    if (File.Exists(backupPath))
                    {
                        File.Move(backupPath, destinationPath);
                    }
                }
                else if (Directory.Exists(backupPath))
                {
                    Directory.Move(backupPath, destinationPath);
                }
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }

        private sealed class TransferPolicyException : Exception
        {
            public string ErrorCode { get; }

            public TransferPolicyException(string errorCode, string message)
                : base(message)
            {
                ErrorCode = errorCode;
            }
        }

        private static string ResolveUniqueDestinationPath(string targetPath, bool isDirectory)
        {
            string dir = Path.GetDirectoryName(targetPath)!;
            string name = isDirectory ? Path.GetFileName(targetPath) : Path.GetFileNameWithoutExtension(targetPath);
            string ext = isDirectory ? string.Empty : Path.GetExtension(targetPath);

            for (int i = 1; ; i++)
            {
                string candidate = Path.Combine(dir, $"{name} ({i}){ext}");
                if (!File.Exists(candidate) && !Directory.Exists(candidate))
                {
                    return candidate;
                }
            }
        }

        private static bool IsSamePath(string a, string b)
        {
            string normA = Path.GetFullPath(a).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
            string normB = Path.GetFullPath(b).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
            return TransferPathPolicy.PathComparer.Equals(normA, normB);
        }

        private static bool IsSameOrSubPath(string candidatePath, string ancestorPath)
        {
            if (IsSamePath(candidatePath, ancestorPath))
            {
                return true;
            }

            return TransferPathPolicy.IsPathWithinDirectory(candidatePath, ancestorPath);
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

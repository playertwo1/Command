using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using Command.Models;

namespace Command.Services.Transfers
{
    internal sealed class DirectoryBrowser
    {
        private readonly string _inboundRoot;
        private readonly string _outboundRoot;
        private readonly Func<string, string?>? _resolveCustomRoot;

        public DirectoryBrowser(
            string inboundRoot,
            string outboundRoot,
            Func<string, string?>? resolveCustomRoot = null)
        {
            _inboundRoot = inboundRoot;
            _outboundRoot = outboundRoot;
            _resolveCustomRoot = resolveCustomRoot;
        }

        public DirectoryBrowseResult Browse(string rootId, string? subPath)
        {
            string baseRoot;
            string normalizedRootId;
            if (string.Equals(rootId, "outbound", StringComparison.OrdinalIgnoreCase))
            {
                baseRoot = _outboundRoot;
                normalizedRootId = "outbound";
            }
            else if (string.Equals(rootId, "inbound", StringComparison.OrdinalIgnoreCase))
            {
                baseRoot = _inboundRoot;
                normalizedRootId = "inbound";
            }
            else if (_resolveCustomRoot?.Invoke(rootId) is { Length: > 0 } customRoot &&
                     Directory.Exists(customRoot))
            {
                baseRoot = Path.GetFullPath(customRoot);
                normalizedRootId = rootId;
            }
            else
            {
                return new DirectoryBrowseResult
                {
                    Success = false,
                    ErrorCode = "INVALID_ROOT",
                    ErrorMessage = "Apenas as raízes autorizadas ('outbound', 'inbound' ou pastas configuradas) podem ser navegadas."
                };
            }

            var pathValidation = TransferPathPolicy.ValidateSubPath(subPath);
            if (!pathValidation.IsValid)
            {
                return new DirectoryBrowseResult
                {
                    Success = false,
                    ErrorCode = pathValidation.ErrorCode,
                    ErrorMessage = pathValidation.ErrorMessage
                };
            }

            string relativeSubPath = pathValidation.NormalizedSubPath;
            string targetDir = string.IsNullOrEmpty(relativeSubPath)
                ? baseRoot
                : Path.GetFullPath(Path.Combine(baseRoot, relativeSubPath.Replace('/', Path.DirectorySeparatorChar)));

            if (!TransferPathPolicy.IsPathWithinDirectory(targetDir, baseRoot) &&
                !string.Equals(targetDir, baseRoot, StringComparison.OrdinalIgnoreCase))
            {
                return new DirectoryBrowseResult
                {
                    Success = false,
                    ErrorCode = "PATH_TRAVERSAL",
                    ErrorMessage = "Tentativa de navegação fora dos limites da raiz autorizada."
                };
            }

            var dirInfo = new DirectoryInfo(targetDir);
            if (!dirInfo.Exists)
            {
                return new DirectoryBrowseResult
                {
                    Success = false,
                    ErrorCode = "DIRECTORY_NOT_FOUND",
                    ErrorMessage = $"Diretório não encontrado: '{relativeSubPath}'."
                };
            }

            if ((dirInfo.Attributes & FileAttributes.ReparsePoint) != 0)
            {
                return new DirectoryBrowseResult
                {
                    Success = false,
                    ErrorCode = "ACCESS_DENIED",
                    ErrorMessage = "Navegação em links simbólicos ou junções não é autorizada."
                };
            }

            var items = new List<DirectoryItemDto>();

            // Pastas
            foreach (var di in dirInfo.EnumerateDirectories())
            {
                if ((di.Attributes & FileAttributes.ReparsePoint) != 0) continue;
                if (di.Name.StartsWith(".")) continue;

                string rel = string.IsNullOrEmpty(relativeSubPath) ? di.Name : $"{relativeSubPath}/{di.Name}";
                items.Add(new DirectoryItemDto
                {
                    Name = di.Name,
                    RelativePath = rel,
                    SizeBytes = 0,
                    ModifiedAtUtc = di.LastWriteTimeUtc,
                    Extension = string.Empty,
                    IsDirectory = true
                });
            }

            // Arquivos
            foreach (var fi in dirInfo.EnumerateFiles())
            {
                if ((fi.Attributes & FileAttributes.ReparsePoint) != 0) continue;
                if (fi.Name.EndsWith(".tmp", StringComparison.OrdinalIgnoreCase)) continue;

                string rel = string.IsNullOrEmpty(relativeSubPath) ? fi.Name : $"{relativeSubPath}/{fi.Name}";
                items.Add(new DirectoryItemDto
                {
                    Name = fi.Name,
                    RelativePath = rel,
                    SizeBytes = fi.Length,
                    ModifiedAtUtc = fi.LastWriteTimeUtc,
                    Extension = fi.Extension.ToLowerInvariant(),
                    IsDirectory = false
                });
            }

            return new DirectoryBrowseResult
            {
                Success = true,
                RootId = normalizedRootId,
                CurrentPath = relativeSubPath,
                Items = items.OrderByDescending(i => i.IsDirectory).ThenBy(i => i.Name).ToList()
            };
        }
    }
}

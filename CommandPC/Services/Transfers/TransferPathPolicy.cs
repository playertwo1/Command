using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;

namespace Command.Services.Transfers
{
    internal static class TransferPathPolicy
    {
        internal static readonly StringComparer PathComparer =
            OperatingSystem.IsWindows() ? StringComparer.OrdinalIgnoreCase : StringComparer.Ordinal;

        internal static readonly HashSet<string> BlockedExtensions = new(StringComparer.OrdinalIgnoreCase)
        {
            ".exe", ".bat", ".cmd", ".ps1", ".vbs", ".sh", ".msi", ".dll", ".com",
            ".scr", ".pif", ".reg", ".jar", ".appx", ".sys", ".drv", ".lnk", ".hta",
            ".docm", ".xlsm", ".pptm", ".js", ".jse", ".wsf", ".wsh"
        };

        internal static readonly HashSet<string> AllowedOpenExtensions = new(StringComparer.OrdinalIgnoreCase)
        {
            // Documentos seguros (sem macros/scripts)
            ".pdf", ".txt", ".md", ".csv", ".json", ".xml", ".rtf", ".log",
            ".doc", ".docx", ".xls", ".xlsx", ".ppt", ".pptx", ".odt", ".ods", ".odp",
            // Imagens
            ".png", ".jpg", ".jpeg", ".gif", ".webp", ".bmp", ".ico", ".tiff", ".tif",
            // Áudio
            ".mp3", ".wav", ".flac", ".ogg", ".m4a", ".aac", ".wma",
            // Vídeo
            ".mp4", ".mkv", ".avi", ".mov", ".webm", ".wmv", ".m4v"
        };

        internal static readonly HashSet<string> ThumbnailExtensions = new(StringComparer.OrdinalIgnoreCase)
        {
            ".png", ".jpg", ".jpeg", ".gif", ".webp"
        };

        internal static bool IsAllowedOpenExtension(string? ext) =>
            !string.IsNullOrWhiteSpace(ext) &&
            !BlockedExtensions.Contains(ext) &&
            AllowedOpenExtensions.Contains(ext);

        internal static bool IsThumbnailSupportedExtension(string? ext) =>
            !string.IsNullOrWhiteSpace(ext) &&
            !BlockedExtensions.Contains(ext) &&
            ThumbnailExtensions.Contains(ext);

        internal static readonly HashSet<string> ReservedWindowsNames = new(StringComparer.OrdinalIgnoreCase)
        {
            "CON", "PRN", "AUX", "NUL",
            "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9",
            "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9"
        };

        private static readonly HashSet<char> InvalidPathSegmentChars = new()
        {
            '<', '>', '"', '|', '?', '*', ':', '/', '\\'
        };

        internal static (bool IsValid, string CleanFileName, string ErrorCode, string ErrorMessage) ValidateFileName(string? rawName)
        {
            if (string.IsNullOrWhiteSpace(rawName))
            {
                return (false, string.Empty, "INVALID_FILENAME", "Nome de arquivo ausente ou vazio.");
            }

            string name = rawName.Trim();

            // Rejeita barras, traversal e dois-pontos (drive/ADS)
            if (name.Contains('/') || name.Contains('\\') || name.Contains("..") || name.Contains(':'))
            {
                return (false, string.Empty, "PATH_TRAVERSAL", "Nome de arquivo contém caracteres ou sequências de traversal proibidos.");
            }

            // Rejeita caracteres de controle, inválidos do Windows ou ponto/espaço finais
            if (name.Any(c => char.IsControl(c) || InvalidPathSegmentChars.Contains(c)) ||
                name.StartsWith('.') ||
                name.EndsWith('.'))
            {
                return (false, string.Empty, "INVALID_FILENAME_PATTERN", "Nome de arquivo contém caracteres inválidos.");
            }

            string ext = Path.GetExtension(name);
            string nameWithoutExt = Path.GetFileNameWithoutExtension(name).Trim();
            if (string.IsNullOrWhiteSpace(nameWithoutExt) ||
                string.IsNullOrWhiteSpace(ext) ||
                !Regex.IsMatch(ext, @"^\.[a-zA-Z0-9]+$"))
            {
                return (false, string.Empty, "INVALID_FILENAME_PATTERN", "Nome de arquivo deve conter nome válido e extensão.");
            }

            if (BlockedExtensions.Contains(ext))
            {
                return (false, string.Empty, "BLOCKED_EXTENSION", $"A extensão '{ext}' não é permitida por motivos de segurança.");
            }

            string firstSegment = name.Split('.')[0].Trim();
            if (ReservedWindowsNames.Contains(nameWithoutExt) || ReservedWindowsNames.Contains(firstSegment))
            {
                return (false, string.Empty, "RESERVED_FILENAME", $"O nome '{firstSegment}' é um dispositivo reservado do Windows.");
            }

            return (true, name, string.Empty, string.Empty);
        }

        internal static bool IsPathWithinDirectory(string candidatePath, string rootDirectory)
        {
            string fullCandidate = Path.GetFullPath(candidatePath);
            string fullRoot = Path.GetFullPath(rootDirectory);

            if (!fullRoot.EndsWith(Path.DirectorySeparatorChar))
            {
                fullRoot += Path.DirectorySeparatorChar;
            }

            return fullCandidate.StartsWith(fullRoot, StringComparison.OrdinalIgnoreCase);
        }

        internal static string GetMimeType(string fileName)
        {
            string ext = Path.GetExtension(fileName).ToLowerInvariant();
            return ext switch
            {
                ".txt" or ".log" => "text/plain",
                ".pdf" => "application/pdf",
                ".png" => "image/png",
                ".jpg" or ".jpeg" => "image/jpeg",
                ".gif" => "image/gif",
                ".webp" => "image/webp",
                ".zip" => "application/zip",
                ".json" => "application/json",
                ".csv" => "text/csv",
                ".md" => "text/markdown",
                ".mp3" => "audio/mpeg",
                ".wav" => "audio/wav",
                ".mp4" => "video/mp4",
                _ => "application/octet-stream"
            };
        }

        internal static (bool IsValid, string NormalizedSubPath, string ErrorCode, string ErrorMessage) ValidateSubPath(string? rawSubPath)
        {
            if (string.IsNullOrWhiteSpace(rawSubPath))
            {
                return (true, string.Empty, string.Empty, string.Empty);
            }

            if (rawSubPath.Any(char.IsControl))
            {
                return (false, string.Empty, "INVALID_PATH_PATTERN", "Subcaminho contém caracteres de controle proibidos.");
            }

            string clean = rawSubPath.Trim().Replace('\\', '/');

            // Rejeita traversal explícito e drives
            if (clean.Contains("..") || clean.Contains(':') || clean.StartsWith('/'))
            {
                return (false, string.Empty, "PATH_TRAVERSAL", "Subcaminho contém sequências ou formato de traversal proibidos.");
            }

            // Cada segmento deve ser seguro
            var segments = clean.Split('/', StringSplitOptions.RemoveEmptyEntries);
            foreach (var segment in segments)
            {
                if (string.IsNullOrWhiteSpace(segment) || segment == "." || segment == "..")
                {
                    return (false, string.Empty, "PATH_TRAVERSAL", "Segmento de caminho inválido.");
                }

                if (segment.Any(c => char.IsControl(c) || InvalidPathSegmentChars.Contains(c)) ||
                    segment.EndsWith('.') ||
                    segment.EndsWith(' '))
                {
                    return (false, string.Empty, "INVALID_PATH_PATTERN", $"O segmento '{segment}' contém caracteres proibidos.");
                }

                string segWithoutExt = Path.GetFileNameWithoutExtension(segment).Trim();
                string firstPart = segment.Split('.')[0].Trim();
                if (ReservedWindowsNames.Contains(segWithoutExt) ||
                    ReservedWindowsNames.Contains(firstPart) ||
                    ReservedWindowsNames.Contains(segment))
                {
                    return (false, string.Empty, "RESERVED_FILENAME", $"O segmento '{segment}' é um nome reservado do Windows.");
                }
            }

            string normalized = string.Join('/', segments);
            return (true, normalized, string.Empty, string.Empty);
        }

        internal static bool HasReparsePointInPath(string baseRoot, string targetDir)
        {
            string normalizedRoot = Path.GetFullPath(baseRoot)
                .TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
            var rootInfo = new DirectoryInfo(normalizedRoot);
            if (!rootInfo.Exists || (rootInfo.Attributes & FileAttributes.ReparsePoint) != 0)
            {
                return true;
            }

            string normalizedTarget = Path.GetFullPath(targetDir)
                .TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
            var current = new DirectoryInfo(normalizedTarget);
            while (current != null)
            {
                string currentPath = current.FullName.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
                if (string.Equals(currentPath, normalizedRoot, StringComparison.OrdinalIgnoreCase))
                {
                    break;
                }

                if (current.Exists && (current.Attributes & FileAttributes.ReparsePoint) != 0)
                {
                    return true;
                }

                current = current.Parent;
            }

            return false;
        }

        internal static bool IsConflictPolicy(string? policy) => policy is "replace" or "keepBoth";

        // keepBoth grava "nome (1).ext"; sem política o chamador já rejeitou a colisão antes.
        internal static string ResolveConflict(string targetPath, string? policy)
        {
            if (policy != "keepBoth" || !File.Exists(targetPath)) return targetPath;
            var dir = Path.GetDirectoryName(targetPath)!;
            var name = Path.GetFileNameWithoutExtension(targetPath);
            var ext = Path.GetExtension(targetPath);
            for (int i = 1; ; i++)
            {
                var candidate = Path.Combine(dir, $"{name} ({i}){ext}");
                if (!File.Exists(candidate)) return candidate;
            }
        }

        internal static void EnsureDirectoryExists(string dir)
        {
            if (!Directory.Exists(dir))
            {
                Directory.CreateDirectory(dir);
            }
        }

        internal static void TryDeleteFile(string path)
        {
            try
            {
                if (File.Exists(path)) File.Delete(path);
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }

        internal static (bool IsValid, string CleanName, string ErrorCode, string ErrorMessage) ValidateDirectoryName(string? rawName)
        {
            if (string.IsNullOrWhiteSpace(rawName))
            {
                return (false, string.Empty, "INVALID_NAME", "Nome de pasta ausente ou vazio.");
            }

            string name = rawName.Trim();
            if (name.Contains('/') || name.Contains('\\') || name.Contains("..") || name.Contains(':'))
            {
                return (false, string.Empty, "PATH_TRAVERSAL", "Nome de pasta contém caracteres ou sequências proibidos.");
            }

            if (name == "." ||
                name.Any(c => char.IsControl(c) || InvalidPathSegmentChars.Contains(c)) ||
                name.StartsWith('.') ||
                name.EndsWith('.'))
            {
                return (false, string.Empty, "INVALID_NAME", "Nome de pasta contém caracteres inválidos.");
            }

            string nameWithoutExt = Path.GetFileNameWithoutExtension(name).Trim();
            string firstSegment = name.Split('.')[0].Trim();
            if (ReservedWindowsNames.Contains(name) ||
                ReservedWindowsNames.Contains(nameWithoutExt) ||
                ReservedWindowsNames.Contains(firstSegment))
            {
                return (false, string.Empty, "RESERVED_FILENAME", $"O nome '{firstSegment}' é um dispositivo reservado do Windows.");
            }

            return (true, name, string.Empty, string.Empty);
        }

        internal static bool IsProtectedUploadTempName(string name)
        {
            if (string.IsNullOrWhiteSpace(name)) return false;
            return name.EndsWith(".tmp", StringComparison.OrdinalIgnoreCase) ||
                   name.EndsWith(".part", StringComparison.OrdinalIgnoreCase) ||
                   (name.StartsWith(".command-", StringComparison.OrdinalIgnoreCase) &&
                    name.EndsWith(".uploading", StringComparison.OrdinalIgnoreCase));
        }

        internal static bool TryResolveSubDirectory(
            string root,
            string? rawSubPath,
            out string targetDirectory,
            out string normalizedSubPath,
            out string errorCode,
            out string errorMessage)
        {
            targetDirectory = Path.GetFullPath(root);
            normalizedSubPath = string.Empty;
            errorCode = string.Empty;
            errorMessage = string.Empty;

            if (string.IsNullOrWhiteSpace(rawSubPath))
            {
                if (HasReparsePointInPath(root, targetDirectory))
                {
                    errorCode = "ACCESS_DENIED";
                    errorMessage = "Links simbólicos ou junctions não são permitidos.";
                    return false;
                }
                return true;
            }

            var subValidation = ValidateSubPath(rawSubPath);
            if (!subValidation.IsValid)
            {
                errorCode = subValidation.ErrorCode;
                errorMessage = subValidation.ErrorMessage;
                return false;
            }

            normalizedSubPath = subValidation.NormalizedSubPath;
            if (string.IsNullOrEmpty(normalizedSubPath))
            {
                return true;
            }

            string candidate = Path.GetFullPath(Path.Combine(root, normalizedSubPath.Replace('/', Path.DirectorySeparatorChar)));
            if (!IsPathWithinDirectory(candidate, root))
            {
                errorCode = "PATH_TRAVERSAL";
                errorMessage = "Caminho fora dos limites autorizados da raiz.";
                return false;
            }

            if (!Directory.Exists(candidate))
            {
                errorCode = "DIRECTORY_NOT_FOUND";
                errorMessage = "Subpasta de destino não encontrada.";
                return false;
            }

            if (HasReparsePointInPath(root, candidate))
            {
                errorCode = "ACCESS_DENIED";
                errorMessage = "Links simbólicos ou junctions não são permitidos.";
                return false;
            }

            targetDirectory = candidate;
            return true;
        }
    }
}

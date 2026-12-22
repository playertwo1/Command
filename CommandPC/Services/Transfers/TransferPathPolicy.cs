using System;
using System.Collections.Generic;
using System.IO;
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
            ".scr", ".pif", ".reg", ".jar", ".appx", ".sys", ".drv"
        };

        internal static readonly HashSet<string> ReservedWindowsNames = new(StringComparer.OrdinalIgnoreCase)
        {
            "CON", "PRN", "AUX", "NUL",
            "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9",
            "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9"
        };

        internal static (bool IsValid, string CleanFileName, string ErrorCode, string ErrorMessage) ValidateFileName(string? rawName)
        {
            if (string.IsNullOrWhiteSpace(rawName))
            {
                return (false, string.Empty, "INVALID_FILENAME", "Nome de arquivo ausente ou vazio.");
            }

            string name = rawName.Trim();

            // Rejeita caracteres de controle e barras
            if (name.Contains('/') || name.Contains('\\') || name.Contains("..") || name.Contains(':'))
            {
                return (false, string.Empty, "PATH_TRAVERSAL", "Nome de arquivo contém caracteres ou sequências de traversal proibidos.");
            }

            // Verifica padrão simples: letras, números, hífen, sublinhado, ponto e espaço
            if (!Regex.IsMatch(name, @"^[a-zA-Z0-9_\-\. ]+\.[a-zA-Z0-9]+$"))
            {
                return (false, string.Empty, "INVALID_FILENAME_PATTERN", "Nome de arquivo deve conter apenas caracteres alfanuméricos simples e extensão.");
            }

            string ext = Path.GetExtension(name);
            if (string.IsNullOrWhiteSpace(ext) || BlockedExtensions.Contains(ext))
            {
                return (false, string.Empty, "BLOCKED_EXTENSION", $"A extensão '{ext}' não é permitida por motivos de segurança.");
            }

            string nameWithoutExt = Path.GetFileNameWithoutExtension(name).Trim();
            if (ReservedWindowsNames.Contains(nameWithoutExt))
            {
                return (false, string.Empty, "RESERVED_FILENAME", $"O nome '{nameWithoutExt}' é um dispositivo reservado do Windows.");
            }

            return (true, name, string.Empty, string.Empty);
        }

        internal static bool IsPathWithinDirectory(string candidatePath, string rootDirectory)
        {
            string fullCandidate = Path.GetFullPath(candidatePath);
            string fullRoot = Path.GetFullPath(rootDirectory);

            if (!fullRoot.EndsWith(Path.DirectorySeparatorChar.ToString()))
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

            string clean = rawSubPath.Trim().Replace('\\', '/');

            // Rejeita traversal explícito e drives
            if (clean.Contains("..") || clean.Contains(':') || clean.StartsWith("/"))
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

                if (!Regex.IsMatch(segment, @"^[a-zA-Z0-9_\-\. ]+$"))
                {
                    return (false, string.Empty, "INVALID_PATH_PATTERN", $"O segmento '{segment}' contém caracteres proibidos.");
                }

                string segWithoutExt = Path.GetFileNameWithoutExtension(segment).Trim();
                if (ReservedWindowsNames.Contains(segWithoutExt) || ReservedWindowsNames.Contains(segment))
                {
                    return (false, string.Empty, "RESERVED_FILENAME", $"O segmento '{segment}' é um nome reservado do Windows.");
                }
            }

            string normalized = string.Join('/', segments);
            return (true, normalized, string.Empty, string.Empty);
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
    }
}

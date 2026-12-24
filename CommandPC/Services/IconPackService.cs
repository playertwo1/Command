using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text.Json;
using Command.Lib;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    /// <summary>
    /// Biblioteca gerenciada no host para pacotes de ícones `.streamDeckIconPack` e `.zip`.
    /// Indexa metadados e ícones em disco para busca unificada pelo app Flutter.
    /// </summary>
    public sealed class IconPackService
    {
        public const int MaxEntriesPerPack = 1000;
        public const int MaxSingleIconBytes = 512 * 1024;
        public const long MaxTotalPackBytes = 32L * 1024 * 1024;

        private static readonly HashSet<string> AllowedExtensions =
            new(StringComparer.OrdinalIgnoreCase) { ".png", ".svg", ".jpg", ".jpeg", ".webp", ".gif" };

        private static readonly JsonSerializerOptions JsonOptions = new()
        {
            WriteIndented = true,
            PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
            PropertyNameCaseInsensitive = true,
        };

        private readonly string _rootDir;
        private readonly ILogger<IconPackService>? _logger;
        private readonly object _lock = new();
        private readonly Dictionary<string, StoredIconPack> _packs = new(StringComparer.OrdinalIgnoreCase);

        public IconPackService(ILogger<IconPackService>? logger = null, string? rootDir = null)
        {
            _logger = logger;
            _rootDir = string.IsNullOrWhiteSpace(rootDir)
                ? Path.Combine(AppPaths.RoamingDir, "icon-packs")
                : rootDir;
            LoadAll();
        }

        public IReadOnlyList<IconPackSummary> ListPacks()
        {
            lock (_lock)
            {
                return _packs.Values
                    .OrderBy(p => p.Name, StringComparer.OrdinalIgnoreCase)
                    .Select(p => new IconPackSummary(p.Id, p.Name, p.Author, p.Icons.Count, p.ImportedAtUtc))
                    .ToList();
            }
        }

        public IReadOnlyList<IconPackIconEntry> SearchIcons(string? query = null, string? packId = null, int limit = 200)
        {
            var clampedLimit = Math.Clamp(limit, 1, 500);
            var q = (query ?? string.Empty).Trim();
            var tokens = q.Length == 0
                ? Array.Empty<string>()
                : q.Split(' ', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);

            lock (_lock)
            {
                IEnumerable<StoredIconPack> scope = _packs.Values;
                if (!string.IsNullOrWhiteSpace(packId))
                {
                    scope = _packs.TryGetValue(packId.Trim(), out var single)
                        ? new[] { single }
                        : Array.Empty<StoredIconPack>();
                }

                var results = new List<IconPackIconEntry>();
                foreach (var pack in scope.OrderBy(p => p.Name, StringComparer.OrdinalIgnoreCase))
                {
                    foreach (var icon in pack.Icons)
                    {
                        if (tokens.Length > 0 && !MatchesTokens(pack.Name, icon, tokens))
                            continue;

                        results.Add(new IconPackIconEntry(
                            pack.Id,
                            pack.Name,
                            icon.Id,
                            icon.Name,
                            icon.Tags,
                            icon.MimeType));
                        if (results.Count >= clampedLimit)
                            return results;
                    }
                }
                return results;
            }
        }

        public bool TryReadIconBase64(string packId, string iconId, out string base64, out string mimeType)
        {
            base64 = string.Empty;
            mimeType = "image/png";
            if (string.IsNullOrWhiteSpace(packId) || string.IsNullOrWhiteSpace(iconId))
                return false;

            string? filePath = null;
            lock (_lock)
            {
                if (!_packs.TryGetValue(packId.Trim(), out var pack))
                    return false;
                var icon = pack.Icons.FirstOrDefault(i => string.Equals(i.Id, iconId.Trim(), StringComparison.OrdinalIgnoreCase));
                if (icon is null) return false;
                mimeType = icon.MimeType;
                filePath = Path.Combine(_rootDir, pack.Id, icon.FileName);
            }

            if (string.IsNullOrEmpty(filePath) || !File.Exists(filePath))
                return false;

            var bytes = File.ReadAllBytes(filePath);
            if (bytes.Length == 0 || bytes.Length > MaxSingleIconBytes)
                return false;
            base64 = Convert.ToBase64String(bytes);
            return true;
        }

        public IconPackSummary ImportPack(Stream archiveStream, string? fallbackName = null)
        {
            ArgumentNullException.ThrowIfNull(archiveStream);

            using var archive = new ZipArchive(archiveStream, ZipArchiveMode.Read, leaveOpen: true);
            if (archive.Entries.Count == 0)
                throw new ArgumentException("Arquivo de pacote de ícones vazio.", nameof(archiveStream));
            if (archive.Entries.Count > MaxEntriesPerPack)
                throw new ArgumentException($"Pacote excede o limite de {MaxEntriesPerPack} entradas.", nameof(archiveStream));

            foreach (var entry in archive.Entries)
            {
                var normalized = entry.FullName.Replace('\\', '/');
                if (normalized.StartsWith('/') ||
                    (normalized.Length >= 2 && normalized[1] == ':') ||
                    Path.IsPathRooted(entry.FullName) ||
                    normalized.Split('/').Any(seg => seg == ".."))
                {
                    throw new ArgumentException($"Entrada de arquivo inválida (path traversal): {entry.FullName}", nameof(archiveStream));
                }
            }

            string packName = string.IsNullOrWhiteSpace(fallbackName)
                ? "Icon Pack"
                : Path.GetFileNameWithoutExtension(fallbackName.Trim());
            string author = string.Empty;
            var iconMetaByPath = new Dictionary<string, (string Name, List<string> Tags)>(StringComparer.OrdinalIgnoreCase);

            // Parse optional Stream Deck manifest.json & icons.json
            var manifestEntry = archive.Entries.FirstOrDefault(e =>
                string.Equals(Path.GetFileName(e.FullName), "manifest.json", StringComparison.OrdinalIgnoreCase));
            if (manifestEntry is not null && manifestEntry.Length <= 256 * 1024)
            {
                TryParseManifest(manifestEntry, ref packName, ref author);
            }

            var iconsJsonEntry = archive.Entries.FirstOrDefault(e =>
                string.Equals(Path.GetFileName(e.FullName), "icons.json", StringComparison.OrdinalIgnoreCase));
            if (iconsJsonEntry is not null && iconsJsonEntry.Length <= 2 * 1024 * 1024)
            {
                TryParseIconsJson(iconsJsonEntry, iconMetaByPath);
            }

            var packId = Guid.NewGuid().ToString("N")[..12];
            var packDir = Path.Combine(_rootDir, packId);
            Directory.CreateDirectory(packDir);

            long totalBytes = 0;
            var storedIcons = new List<StoredIcon>();
            int seq = 0;

            try
            {
                foreach (var entry in archive.Entries)
                {
                    if (string.IsNullOrEmpty(entry.Name)) continue;
                    var ext = Path.GetExtension(entry.Name);
                    if (!AllowedExtensions.Contains(ext)) continue;

                    if (entry.Length <= 0 || entry.Length > MaxSingleIconBytes)
                        continue;

                    using var es = entry.Open();
                    using var ms = new MemoryStream();
                    CopyBounded(es, ms, MaxSingleIconBytes);
                    var bytes = ms.ToArray();
                    if (bytes.Length == 0 || bytes.Length > MaxSingleIconBytes)
                        continue;

                    totalBytes += bytes.Length;
                    if (totalBytes > MaxTotalPackBytes)
                        throw new ArgumentException("Pacote excede o limite máximo de 32 MiB.");

                    seq++;
                    var iconId = $"ic_{seq:D4}";
                    var safeFileName = $"{iconId}{ext.ToLowerInvariant()}";
                    File.WriteAllBytes(Path.Combine(packDir, safeFileName), bytes);

                    var normalizedEntryPath = entry.FullName.Replace('\\', '/');
                    var stem = Path.GetFileNameWithoutExtension(entry.Name);
                    string displayName = stem;
                    var tags = new List<string>();
                    if (TryFindMeta(iconMetaByPath, normalizedEntryPath, entry.Name, out var meta))
                    {
                        if (!string.IsNullOrWhiteSpace(meta.Name)) displayName = meta.Name;
                        tags = meta.Tags;
                    }

                    storedIcons.Add(new StoredIcon(
                        iconId,
                        displayName,
                        safeFileName,
                        MimeForExtension(ext),
                        tags));
                }

                if (storedIcons.Count == 0)
                    throw new ArgumentException("Nenhum ícone válido (PNG/SVG/JPG/WEBP/GIF) encontrado no pacote.");

                var stored = new StoredIconPack(
                    packId,
                    string.IsNullOrWhiteSpace(packName) ? "Icon Pack" : packName.Trim(),
                    author.Trim(),
                    DateTimeOffset.UtcNow,
                    storedIcons);

                File.WriteAllText(Path.Combine(packDir, "pack.json"), JsonSerializer.Serialize(stored, JsonOptions));

                lock (_lock)
                {
                    _packs[packId] = stored;
                }

                return new IconPackSummary(stored.Id, stored.Name, stored.Author, stored.Icons.Count, stored.ImportedAtUtc);
            }
            catch
            {
                try { if (Directory.Exists(packDir)) Directory.Delete(packDir, recursive: true); }
#pragma warning disable CA1031 // Best-effort cleanup of partial import
                catch (Exception) { }
#pragma warning restore CA1031
                throw;
            }
        }

        public bool DeletePack(string packId)
        {
            if (string.IsNullOrWhiteSpace(packId)) return false;
            var key = packId.Trim();
            lock (_lock)
            {
                if (!_packs.Remove(key)) return false;
            }

            var packDir = Path.Combine(_rootDir, key);
            try { if (Directory.Exists(packDir)) Directory.Delete(packDir, recursive: true); }
#pragma warning disable CA1031 // Best-effort directory cleanup
            catch (Exception ex) { _logger?.LogWarning(ex, "IconPackService: falha ao remover {Dir}", packDir); }
#pragma warning restore CA1031
            return true;
        }

        private static bool MatchesTokens(string packName, StoredIcon icon, string[] tokens)
        {
            foreach (var token in tokens)
            {
                var hit = icon.Name.Contains(token, StringComparison.OrdinalIgnoreCase) ||
                          packName.Contains(token, StringComparison.OrdinalIgnoreCase) ||
                          icon.Tags.Any(t => t.Contains(token, StringComparison.OrdinalIgnoreCase));
                if (!hit) return false;
            }
            return true;
        }

        private static void CopyBounded(Stream src, Stream dst, int maxBytes)
        {
            var buffer = new byte[8192];
            int remaining = maxBytes + 1;
            while (remaining > 0)
            {
                var read = src.Read(buffer, 0, Math.Min(buffer.Length, remaining));
                if (read <= 0) break;
                dst.Write(buffer, 0, read);
                remaining -= read;
            }
        }

        private static void TryParseManifest(ZipArchiveEntry entry, ref string packName, ref string author)
        {
            try
            {
                using var doc = JsonDocument.Parse(entry.Open());
                if (doc.RootElement.TryGetProperty("Name", out var n) && n.ValueKind == JsonValueKind.String && !string.IsNullOrWhiteSpace(n.GetString()))
                    packName = n.GetString()!;
                if (doc.RootElement.TryGetProperty("Author", out var a) && a.ValueKind == JsonValueKind.String)
                    author = a.GetString() ?? string.Empty;
            }
#pragma warning disable CA1031 // Ignore malformed optional manifest.json
            catch (Exception) { }
#pragma warning restore CA1031
        }

        private static void TryParseIconsJson(ZipArchiveEntry entry, Dictionary<string, (string Name, List<string> Tags)> map)
        {
            try
            {
                using var doc = JsonDocument.Parse(entry.Open());
                if (doc.RootElement.ValueKind != JsonValueKind.Array) return;
                foreach (var el in doc.RootElement.EnumerateArray())
                {
                    if (el.ValueKind != JsonValueKind.Object) continue;
                    var path = el.TryGetProperty("path", out var p) && p.ValueKind == JsonValueKind.String ? p.GetString() : null;
                    if (string.IsNullOrWhiteSpace(path)) continue;
                    var name = el.TryGetProperty("name", out var n) && n.ValueKind == JsonValueKind.String ? (n.GetString() ?? string.Empty) : string.Empty;
                    var tags = new List<string>();
                    if (el.TryGetProperty("tags", out var t) && t.ValueKind == JsonValueKind.Array)
                    {
                        foreach (var tag in t.EnumerateArray())
                        {
                            if (tag.ValueKind == JsonValueKind.String && !string.IsNullOrWhiteSpace(tag.GetString()))
                                tags.Add(tag.GetString()!.Trim());
                        }
                    }
                    map[path.Replace('\\', '/')] = (name, tags);
                }
            }
#pragma warning disable CA1031 // Ignore malformed optional icons.json
            catch (Exception) { }
#pragma warning restore CA1031
        }

        private static bool TryFindMeta(
            Dictionary<string, (string Name, List<string> Tags)> map,
            string fullPath,
            string fileName,
            out (string Name, List<string> Tags) meta)
        {
            if (map.TryGetValue(fullPath, out meta)) return true;
            if (map.TryGetValue(fileName, out meta)) return true;
            foreach (var (key, val) in map)
            {
                if (fullPath.EndsWith("/" + key, StringComparison.OrdinalIgnoreCase) ||
                    fullPath.EndsWith(key, StringComparison.OrdinalIgnoreCase))
                {
                    meta = val;
                    return true;
                }
            }
            meta = default;
            return false;
        }

        private static string MimeForExtension(string ext) => ext.ToLowerInvariant() switch
        {
            ".svg" => "image/svg+xml",
            ".jpg" or ".jpeg" => "image/jpeg",
            ".webp" => "image/webp",
            ".gif" => "image/gif",
            _ => "image/png",
        };

        private void LoadAll()
        {
            try
            {
                if (!Directory.Exists(_rootDir)) return;
                foreach (var dir in Directory.GetDirectories(_rootDir))
                {
                    var metaPath = Path.Combine(dir, "pack.json");
                    if (!File.Exists(metaPath)) continue;
                    try
                    {
                        var pack = JsonSerializer.Deserialize<StoredIconPack>(File.ReadAllText(metaPath), JsonOptions);
                        if (pack is not null && !string.IsNullOrWhiteSpace(pack.Id))
                        {
                            _packs[pack.Id] = pack;
                        }
                    }
#pragma warning disable CA1031 // Skip corrupt icon pack metadata
                    catch (Exception ex)
                    {
                        _logger?.LogWarning(ex, "IconPackService: pacote corrompido em {Dir}", dir);
                    }
#pragma warning restore CA1031
                }
            }
#pragma warning disable CA1031 // Startup best-effort load
            catch (Exception ex)
            {
                _logger?.LogWarning(ex, "IconPackService: falha ao listar {Root}", _rootDir);
            }
#pragma warning restore CA1031
        }

        private sealed record StoredIconPack(
            string Id,
            string Name,
            string Author,
            DateTimeOffset ImportedAtUtc,
            List<StoredIcon> Icons);

        private sealed record StoredIcon(
            string Id,
            string Name,
            string FileName,
            string MimeType,
            List<string> Tags);
    }

    public sealed record IconPackSummary(
        string Id,
        string Name,
        string Author,
        int IconCount,
        DateTimeOffset ImportedAtUtc);

    public sealed record IconPackIconEntry(
        string PackId,
        string PackName,
        string IconId,
        string Name,
        IReadOnlyList<string> Tags,
        string MimeType);
}

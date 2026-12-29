using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using Command.Lib;
using Command.Models;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    /// <summary>
    /// Gerencia pacotes de ícones persistidos no host (Elgato .streamDeckIconPack, ZIPs genéricos
    /// de imagens e pacote pessoal reutilizável), com limites rígidos contra zip bombs, path traversal
    /// e SVGs inseguros.
    /// </summary>
    public sealed class IconPackService
    {
        public const string PersonalPackId = "personal";
        public const string PersonalPackDefaultName = "Meus ícones";

        public const int MaxArchiveBytes = 25 * 1024 * 1024;           // 25 MiB
        public const int MaxTotalUncompressedBytes = 40 * 1024 * 1024; // 40 MiB
        public const int MaxEntryCount = 500;
        public const int MaxIconsPerPack = 400;
        public const int MaxMetadataJsonBytes = 2 * 1024 * 1024;       // 2 MiB
        public const int MaxRasterIconBytes = 256 * 1024;              // 256 KiB
        public const int MaxSvgOrGifIconBytes = 512 * 1024;            // 512 KiB

        private static readonly HashSet<string> AllowedExtensions = new(StringComparer.OrdinalIgnoreCase)
        {
            ".png", ".jpg", ".jpeg", ".gif", ".webp", ".svg"
        };

        private static readonly Regex UnsafeSvgScriptTag = new(
            @"<\s*(script|foreignObject)\b",
            RegexOptions.IgnoreCase | RegexOptions.CultureInvariant | RegexOptions.Compiled);

        private static readonly Regex UnsafeSvgEventHandler = new(
            @"\bon[a-z]+\s*=",
            RegexOptions.IgnoreCase | RegexOptions.CultureInvariant | RegexOptions.Compiled);

        private static readonly Regex UnsafeSvgUriScheme = new(
            @"\b(javascript|vbscript)\s*:|data\s*:\s*text/html",
            RegexOptions.IgnoreCase | RegexOptions.CultureInvariant | RegexOptions.Compiled);

        private static readonly Regex UnsafeSvgExternalRef = new(
            @"(\b(?:xlink:)?href\s*=\s*[""']\s*(?:https?:|//|file:|ftp:)|\burl\s*\(\s*[""']?\s*(?:https?:|//|file:|ftp:)|@import\b)",
            RegexOptions.IgnoreCase | RegexOptions.CultureInvariant | RegexOptions.Compiled);

        private static readonly Regex UnsafeSvgEntityOrExternalDtd = new(
            @"<!\s*ENTITY\b|<!\s*DOCTYPE\b[^>]*(?:SYSTEM|PUBLIC)",
            RegexOptions.IgnoreCase | RegexOptions.CultureInvariant | RegexOptions.Compiled);

        private readonly ILogger<IconPackService> _logger;
        private readonly string _packsRoot;
        private readonly object _lock = new();
        private readonly Dictionary<string, IconPackManifest> _packs = new(StringComparer.OrdinalIgnoreCase);
        private readonly Dictionary<string, Dictionary<string, IconPackEntry>> _iconIndexes = new(StringComparer.OrdinalIgnoreCase);
        private readonly JsonSerializerOptions _jsonOptions = new()
        {
            WriteIndented = true,
            PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
            PropertyNameCaseInsensitive = true,
        };

        public IconPackService(ILogger<IconPackService> logger) : this(logger, AppPaths.RoamingDir) { }

        internal IconPackService(ILogger<IconPackService> logger, string baseDir)
        {
            _logger = logger;
            _packsRoot = Path.Combine(baseDir, "IconPacks");
            Directory.CreateDirectory(_packsRoot);
            LoadAllFromDisk();
        }

        public static bool IsValidId(string? id)
        {
            if (string.IsNullOrWhiteSpace(id) || id.Length > 128) return false;
            foreach (var c in id)
            {
                if (!(char.IsAsciiLetterOrDigit(c) || c == '-' || c == '_')) return false;
            }
            return true;
        }

        public IReadOnlyList<IconPackSummaryDto> ListPacks()
        {
            lock (_lock)
            {
                return _packs.Values
                    .OrderByDescending(p => string.Equals(p.Id, PersonalPackId, StringComparison.OrdinalIgnoreCase))
                    .ThenBy(p => p.Name, StringComparer.OrdinalIgnoreCase)
                    .Select(ToSummary)
                    .ToList();
            }
        }

        public IconPackDetailDto? GetPack(string packId)
        {
            if (!IsValidId(packId)) return null;
            lock (_lock)
            {
                return _packs.TryGetValue(packId, out var manifest) ? ToDetail(manifest) : null;
            }
        }

        public IconPackSearchResponse SearchIcons(string? query, string? packId = null)
        {
            var normalizedQuery = NormalizeSearchText(query ?? string.Empty);
            var tokens = normalizedQuery.Split(' ', StringSplitOptions.RemoveEmptyEntries);

            if (!string.IsNullOrWhiteSpace(packId) && !IsValidId(packId))
            {
                return new IconPackSearchResponse
                {
                    Query = query ?? string.Empty,
                    PackId = packId,
                    Total = 0,
                    Items = new List<IconPackIconDto>(),
                };
            }

            lock (_lock)
            {
                IEnumerable<IconPackManifest> scope = _packs.Values;
                if (!string.IsNullOrWhiteSpace(packId))
                {
                    scope = _packs.TryGetValue(packId, out var single)
                        ? new[] { single }
                        : Array.Empty<IconPackManifest>();
                }
                else
                {
                    scope = scope
                        .OrderByDescending(p => string.Equals(p.Id, PersonalPackId, StringComparison.OrdinalIgnoreCase))
                        .ThenBy(p => p.Name, StringComparer.OrdinalIgnoreCase);
                }

                var matches = new List<IconPackIconDto>();
                foreach (var pack in scope)
                {
                    var normalizedPackName = NormalizeSearchText(pack.Name);
                    foreach (var icon in pack.Icons)
                    {
                        if (tokens.Length == 0 || MatchesAllTokens(icon, normalizedPackName, tokens))
                        {
                            matches.Add(ToIconDto(pack, icon));
                        }
                    }
                }

                return new IconPackSearchResponse
                {
                    Query = query ?? string.Empty,
                    PackId = string.IsNullOrWhiteSpace(packId) ? null : packId,
                    Total = matches.Count,
                    Items = matches,
                };
            }
        }

        public bool TryReadIconAsset(string packId, string iconId, out byte[] bytes, out string contentType)
        {
            bytes = Array.Empty<byte>();
            contentType = "application/octet-stream";
            if (!TryResolveIconAsset(packId, iconId, out var resolvedPath, out contentType)) return false;

            if (!File.Exists(resolvedPath)) return false;
            try
            {
                bytes = File.ReadAllBytes(resolvedPath);
                return bytes.Length > 0;
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                _logger.LogWarning(ex, "Erro ao ler ícone {PackId}/{IconId}", packId, iconId);
                return false;
            }
        }

        public async Task<(byte[] Bytes, string ContentType)?> ReadIconAssetAsync(
            string packId,
            string iconId,
            CancellationToken ct = default)
        {
            if (!TryResolveIconAsset(packId, iconId, out var resolvedPath, out var contentType))
            {
                return null;
            }

            if (!File.Exists(resolvedPath)) return null;
            try
            {
                var bytes = await File.ReadAllBytesAsync(resolvedPath, ct).ConfigureAwait(false);
                return bytes.Length > 0 ? (bytes, contentType) : null;
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                _logger.LogWarning(ex, "Erro ao ler ícone {PackId}/{IconId}", packId, iconId);
                return null;
            }
        }

        private bool TryResolveIconAsset(string packId, string iconId, out string resolvedPath, out string contentType)
        {
            resolvedPath = string.Empty;
            contentType = "application/octet-stream";
            if (!IsValidId(packId) || !IsValidId(iconId)) return false;

            lock (_lock)
            {
                if (!_packs.TryGetValue(packId, out var pack)) return false;
                if (!_iconIndexes.TryGetValue(pack.Id, out var index) ||
                    !index.TryGetValue(iconId, out var entry))
                {
                    return false;
                }

                var path = SafeAssetPath(pack.Id, entry.FileName);
                if (path == null) return false;
                resolvedPath = path;
                contentType = entry.ContentType;
                return true;
            }
        }

        private static Dictionary<string, IconPackEntry> BuildIconIndex(IconPackManifest manifest)
        {
            var index = new Dictionary<string, IconPackEntry>(manifest.Icons.Count, StringComparer.OrdinalIgnoreCase);
            foreach (var icon in manifest.Icons)
            {
                if (!string.IsNullOrEmpty(icon.Id))
                {
                    index[icon.Id] = icon;
                }
            }
            return index;
        }

        /// <summary>
        /// Alias compatível para importação de pacotes ZIP/.streamDeckIconPack.
        /// </summary>
        public IconPackDetailDto ImportPack(Stream archiveStream, string? originalFileName = null, string? packNameOverride = null) =>
            ImportZipArchive(archiveStream, originalFileName, packNameOverride);

        /// <summary>
        /// Importa um arquivo .streamDeckIconPack ou ZIP genérico de imagens, validando
        /// caminhos, limites de descompressão, magic bytes e segurança de SVG.
        /// </summary>
        public IconPackDetailDto ImportZipArchive(Stream archiveStream, string? originalFileName = null, string? packNameOverride = null)
        {
            if (archiveStream == null) throw new InvalidDataException("Arquivo vazio.");

            using var archiveBuffer = new MemoryStream();
            CopyBounded(archiveStream, archiveBuffer, MaxArchiveBytes, "O pacote excede o limite de 25 MB.");
            if (archiveBuffer.Length == 0)
                throw new InvalidDataException("Arquivo vazio.");

            archiveBuffer.Position = 0;
            ZipArchive zip;
            try
            {
                zip = new ZipArchive(archiveBuffer, ZipArchiveMode.Read, leaveOpen: false);
            }
            catch (InvalidDataException)
            {
                throw new InvalidDataException("Arquivo ZIP inválido ou corrompido.");
            }

            using (zip)
            {
                if (zip.Entries.Count == 0)
                    throw new InvalidDataException("O arquivo ZIP está vazio.");
                if (zip.Entries.Count > MaxEntryCount)
                    throw new InvalidDataException("O pacote contém entradas demais.");

                var safeEntries = new Dictionary<string, ZipArchiveEntry>(StringComparer.OrdinalIgnoreCase);
                foreach (var entry in zip.Entries)
                {
                    var normalized = ElgatoProfileImporter.NormalizeEntryPath(entry.FullName);
                    if (normalized == null)
                        throw new InvalidDataException("O pacote contém caminhos inválidos.");
                    if (entry.FullName.EndsWith('/') || entry.FullName.EndsWith('\\'))
                        continue;
                    if (IsIgnoredMetadataEntry(normalized))
                        continue;
                    safeEntries[normalized] = entry;
                }

                long totalUncompressed = 0;

                // Detect Elgato .sdIconPack manifest.json & icons.json (root or inside *.sdIconPack/)
                var manifestPair = safeEntries
                    .Where(kv => kv.Key.Equals("manifest.json", StringComparison.OrdinalIgnoreCase) ||
                                 kv.Key.EndsWith("/manifest.json", StringComparison.OrdinalIgnoreCase))
                    .OrderBy(kv => kv.Key.Length)
                    .FirstOrDefault();

                var rootPrefix = string.Empty;
                string? elgatoName = null;
                string? elgatoAuthor = null;
                string? elgatoVersion = null;
                string? elgatoDescription = null;
                var isElgato = false;

                if (!string.IsNullOrEmpty(manifestPair.Key))
                {
                    var slashIdx = manifestPair.Key.LastIndexOf('/');
                    rootPrefix = slashIdx >= 0 ? manifestPair.Key[..(slashIdx + 1)] : string.Empty;
                    var manifestBytes = ReadEntryBounded(manifestPair.Value, MaxMetadataJsonBytes, ref totalUncompressed);
                    try
                    {
                        using var doc = JsonDocument.Parse(manifestBytes);
                        if (doc.RootElement.ValueKind == JsonValueKind.Object)
                        {
                            elgatoName = GetJsonString(doc.RootElement, "Name");
                            elgatoAuthor = GetJsonString(doc.RootElement, "Author");
                            elgatoVersion = GetJsonString(doc.RootElement, "Version");
                            elgatoDescription = GetJsonString(doc.RootElement, "Description");
                            isElgato = !string.IsNullOrWhiteSpace(elgatoName) ||
                                       rootPrefix.Contains(".sdIconPack/", StringComparison.OrdinalIgnoreCase);
                        }
                    }
                    catch (JsonException)
                    {
                        throw new InvalidDataException("manifest.json do pacote está inválido.");
                    }
                }

                var iconMetadataMap = new Dictionary<string, (string? Name, List<string> Tags)>(StringComparer.OrdinalIgnoreCase);
                var iconsJsonPath = rootPrefix + "icons.json";
                if (safeEntries.TryGetValue(iconsJsonPath, out var iconsJsonEntry) ||
                    safeEntries.TryGetValue("icons.json", out iconsJsonEntry))
                {
                    isElgato = true;
                    var iconsJsonBytes = ReadEntryBounded(iconsJsonEntry, MaxMetadataJsonBytes, ref totalUncompressed);
                    ParseElgatoIconsJson(iconsJsonBytes, rootPrefix, iconMetadataMap);
                }

                var pendingIcons = new List<(IconPackEntry Entry, byte[] Bytes)>();
                var usedIconIds = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

                foreach (var (normalizedPath, entry) in safeEntries.OrderBy(kv => kv.Key, StringComparer.OrdinalIgnoreCase))
                {
                    var ext = Path.GetExtension(normalizedPath);
                    if (!AllowedExtensions.Contains(ext))
                        continue;

                    if (pendingIcons.Count >= MaxIconsPerPack)
                        throw new InvalidDataException("O pacote excede o limite de ícones permitidos.");

                    var isSvgOrGif = ext.Equals(".svg", StringComparison.OrdinalIgnoreCase) ||
                                     ext.Equals(".gif", StringComparison.OrdinalIgnoreCase);
                    var perIconCap = isSvgOrGif ? MaxSvgOrGifIconBytes : MaxRasterIconBytes;
                    var iconBytes = ReadEntryBounded(entry, perIconCap, ref totalUncompressed);
                    if (iconBytes.Length == 0)
                        continue;

                    var contentType = ValidateAndClassifyImage(iconBytes, ext);

                    var relativePath = !string.IsNullOrEmpty(rootPrefix) &&
                                       normalizedPath.StartsWith(rootPrefix, StringComparison.OrdinalIgnoreCase)
                        ? normalizedPath[rootPrefix.Length..]
                        : normalizedPath;

                    iconMetadataMap.TryGetValue(normalizedPath, out var meta);
                    if (meta.Name == null && meta.Tags == null)
                        iconMetadataMap.TryGetValue(relativePath, out meta);
                    if (meta.Name == null && meta.Tags == null && relativePath.StartsWith("icons/", StringComparison.OrdinalIgnoreCase))
                        iconMetadataMap.TryGetValue(relativePath["icons/".Length..], out meta);

                    var fileNameWithoutExt = Path.GetFileNameWithoutExtension(relativePath);
                    var displayName = !string.IsNullOrWhiteSpace(meta.Name)
                        ? meta.Name!.Trim()
                        : HumanizeName(fileNameWithoutExt);

                    var tags = new List<string>();
                    if (meta.Tags != null)
                    {
                        foreach (var t in meta.Tags)
                        {
                            if (!string.IsNullOrWhiteSpace(t))
                                tags.Add(t.Trim());
                        }
                    }

                    // Include parent folder names as searchable tags when present
                    var dirSegments = relativePath.Split('/');
                    for (var i = 0; i < dirSegments.Length - 1; i++)
                    {
                        var seg = dirSegments[i];
                        if (!string.IsNullOrWhiteSpace(seg) &&
                            !seg.Equals("icons", StringComparison.OrdinalIgnoreCase) &&
                            !seg.EndsWith(".sdIconPack", StringComparison.OrdinalIgnoreCase) &&
                            !tags.Contains(seg, StringComparer.OrdinalIgnoreCase))
                        {
                            tags.Add(seg);
                        }
                    }

                    var iconId = MakeUniqueSlug(fileNameWithoutExt, usedIconIds);
                    var storedFileName = $"{iconId}{ext.ToLowerInvariant()}";

                    pendingIcons.Add((new IconPackEntry
                    {
                        Id = iconId,
                        Name = displayName,
                        FileName = storedFileName,
                        ContentType = contentType,
                        Tags = tags,
                        SizeBytes = iconBytes.Length,
                    }, iconBytes));
                }

                if (pendingIcons.Count == 0)
                    throw new InvalidDataException("Nenhum ícone válido encontrado no arquivo.");

                var resolvedName = !string.IsNullOrWhiteSpace(packNameOverride)
                    ? packNameOverride.Trim()
                    : !string.IsNullOrWhiteSpace(elgatoName)
                        ? elgatoName.Trim()
                        : DerivePackNameFromFile(originalFileName);

                var packId = GenerateUniquePackId(resolvedName);
                var manifest = new IconPackManifest
                {
                    Id = packId,
                    Name = resolvedName,
                    Author = elgatoAuthor,
                    Version = elgatoVersion,
                    Description = elgatoDescription,
                    SourceFormat = isElgato ? "elgato" : "zip",
                    ImportedAtUtc = DateTime.UtcNow,
                    Icons = pendingIcons.Select(p => p.Entry).ToList(),
                };

                PersistNewPack(manifest, pendingIcons);
                return ToDetail(manifest);
            }
        }

        /// <summary>
        /// Salva uma imagem avulsa no pacote pessoal reutilizável ("personal").
        /// </summary>
        public IconPackIconDto AddPersonalIcon(
            Stream imageStream,
            string? originalFileName,
            string? displayName = null,
            IEnumerable<string>? tags = null)
        {
            if (imageStream == null) throw new InvalidDataException("Imagem vazia.");

            var ext = Path.GetExtension(originalFileName ?? string.Empty);
            using var buffer = new MemoryStream();
            CopyBounded(imageStream, buffer, MaxSvgOrGifIconBytes, "A imagem excede o limite de 512 KiB.");
            var bytes = buffer.ToArray();
            if (bytes.Length == 0)
                throw new InvalidDataException("Imagem vazia.");

            var (resolvedExt, contentType) = ValidateAndClassifyStandaloneImage(bytes, ext);
            var isSvgOrGif = resolvedExt is ".svg" or ".gif";
            if (!isSvgOrGif && bytes.Length > MaxRasterIconBytes)
                throw new InvalidDataException("Imagens PNG, JPG ou WebP devem ter no máximo 256 KiB.");

            var baseName = Path.GetFileNameWithoutExtension(originalFileName ?? "icon");
            var finalName = !string.IsNullOrWhiteSpace(displayName)
                ? displayName.Trim()
                : HumanizeName(baseName);

            var cleanTags = (tags ?? Array.Empty<string>())
                .Where(t => !string.IsNullOrWhiteSpace(t))
                .Select(t => t.Trim())
                .Distinct(StringComparer.OrdinalIgnoreCase)
                .ToList();

            lock (_lock)
            {
                if (!_packs.TryGetValue(PersonalPackId, out var personal))
                {
                    personal = new IconPackManifest
                    {
                        Id = PersonalPackId,
                        Name = PersonalPackDefaultName,
                        SourceFormat = "personal",
                        ImportedAtUtc = DateTime.UtcNow,
                        Icons = new List<IconPackEntry>(),
                    };
                }

                if (personal.Icons.Count >= MaxIconsPerPack)
                    throw new InvalidDataException("O pacote pessoal atingiu o limite máximo de ícones.");

                var usedIds = new HashSet<string>(personal.Icons.Select(i => i.Id), StringComparer.OrdinalIgnoreCase);
                var iconId = MakeUniqueSlug(baseName, usedIds);
                var storedFileName = $"{iconId}{resolvedExt}";

                var packDir = GetPackDirectory(PersonalPackId);
                Directory.CreateDirectory(packDir);
                var assetPath = SafeAssetPath(PersonalPackId, storedFileName)
                    ?? throw new InvalidDataException("Nome de arquivo inválido.");

                File.WriteAllBytes(assetPath, bytes);

                var entry = new IconPackEntry
                {
                    Id = iconId,
                    Name = finalName,
                    FileName = storedFileName,
                    ContentType = contentType,
                    Tags = cleanTags,
                    SizeBytes = bytes.Length,
                };
                personal.Icons.Add(entry);
                SaveManifestAtomic(personal);
                _packs[PersonalPackId] = personal;
                if (!_iconIndexes.TryGetValue(PersonalPackId, out var personalIndex))
                {
                    personalIndex = BuildIconIndex(personal);
                    _iconIndexes[PersonalPackId] = personalIndex;
                }
                else
                {
                    personalIndex[entry.Id] = entry;
                }
                return ToIconDto(personal, entry);
            }
        }

        public bool DeletePack(string packId)
        {
            if (!IsValidId(packId)) return false;

            lock (_lock)
            {
                if (!_packs.Remove(packId)) return false;
                _iconIndexes.Remove(packId);
                var packDir = GetPackDirectory(packId);
                if (Directory.Exists(packDir))
                {
                    try
                    {
                        Directory.Delete(packDir, recursive: true);
                    }
                    catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
                    {
                        _logger.LogWarning(ex, "Erro ao remover diretório do pacote {PackId}", packId);
                    }
                }
                return true;
            }
        }

        public bool DeleteIcon(string packId, string iconId)
        {
            if (!IsValidId(packId) || !IsValidId(iconId)) return false;

            lock (_lock)
            {
                if (!_packs.TryGetValue(packId, out var pack)) return false;
                var idx = pack.Icons.FindIndex(i => string.Equals(i.Id, iconId, StringComparison.OrdinalIgnoreCase));
                if (idx < 0) return false;

                var entry = pack.Icons[idx];
                pack.Icons.RemoveAt(idx);
                if (_iconIndexes.TryGetValue(pack.Id, out var packIndex))
                {
                    packIndex.Remove(entry.Id);
                }
                var assetPath = SafeAssetPath(packId, entry.FileName);
                if (assetPath != null && File.Exists(assetPath))
                {
                    try { File.Delete(assetPath); }
                    catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
                    {
                        _logger.LogWarning(ex, "Erro ao remover arquivo do ícone {PackId}/{IconId}", packId, iconId);
                    }
                }

                SaveManifestAtomic(pack);
                return true;
            }
        }

        /// <summary>
        /// Valida conteúdo SVG para bloquear scripts, handlers inline, foreignObject e referências externas.
        /// </summary>
        public static bool IsSafeSvg(ReadOnlySpan<byte> bytes)
        {
            if (bytes.IsEmpty || bytes.Length > MaxSvgOrGifIconBytes) return false;
            string text;
            try
            {
                text = Encoding.UTF8.GetString(bytes);
            }
            catch (DecoderFallbackException)
            {
                return false;
            }

            if (!text.Contains("<svg", StringComparison.OrdinalIgnoreCase))
                return false;
            if (UnsafeSvgScriptTag.IsMatch(text))
                return false;
            if (UnsafeSvgEventHandler.IsMatch(text))
                return false;
            if (UnsafeSvgUriScheme.IsMatch(text))
                return false;
            if (UnsafeSvgExternalRef.IsMatch(text))
                return false;
            if (UnsafeSvgEntityOrExternalDtd.IsMatch(text))
                return false;

            return true;
        }

        private static string ValidateAndClassifyImage(byte[] bytes, string ext)
        {
            var lower = ext.ToLowerInvariant();
            if (lower == ".svg")
            {
                if (!IsSafeSvg(bytes))
                    throw new InvalidDataException("Arquivo SVG contém conteúdo não permitido (scripts ou referências externas).");
                return "image/svg+xml";
            }

            if (lower == ".png" && IsPng(bytes)) return "image/png";
            if ((lower is ".jpg" or ".jpeg") && IsJpeg(bytes)) return "image/jpeg";
            if (lower == ".gif" && IsGif(bytes)) return "image/gif";
            if (lower == ".webp" && IsWebp(bytes)) return "image/webp";

            throw new InvalidDataException($"Formato de imagem inválido ou corrompido ({ext}).");
        }

        private static (string Extension, string ContentType) ValidateAndClassifyStandaloneImage(byte[] bytes, string? ext)
        {
            if (IsPng(bytes)) return (".png", "image/png");
            if (IsJpeg(bytes)) return (".jpg", "image/jpeg");
            if (IsGif(bytes)) return (".gif", "image/gif");
            if (IsWebp(bytes)) return (".webp", "image/webp");

            var looksSvg = string.Equals(ext, ".svg", StringComparison.OrdinalIgnoreCase) || LooksLikeSvgText(bytes);
            if (looksSvg)
            {
                if (!IsSafeSvg(bytes))
                    throw new InvalidDataException("Arquivo SVG contém conteúdo não permitido (scripts ou referências externas).");
                return (".svg", "image/svg+xml");
            }

            throw new InvalidDataException("Formato de imagem não suportado. Use PNG, JPG, GIF, WebP ou SVG.");
        }

        private static bool LooksLikeSvgText(byte[] bytes)
        {
            var sampleLen = Math.Min(bytes.Length, 512);
            var prefix = Encoding.UTF8.GetString(bytes, 0, sampleLen);
            return prefix.Contains("<svg", StringComparison.OrdinalIgnoreCase);
        }

        private static bool IsPng(byte[] b) =>
            b.Length >= 8 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47 &&
            b[4] == 0x0D && b[5] == 0x0A && b[6] == 0x1A && b[7] == 0x0A;

        private static bool IsJpeg(byte[] b) =>
            b.Length >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF;

        private static bool IsGif(byte[] b) =>
            b.Length >= 6 && b[0] == (byte)'G' && b[1] == (byte)'I' && b[2] == (byte)'F' && b[3] == (byte)'8' &&
            (b[4] == (byte)'7' || b[4] == (byte)'9') && b[5] == (byte)'a';

        private static bool IsWebp(byte[] b) =>
            b.Length >= 12 && b[0] == (byte)'R' && b[1] == (byte)'I' && b[2] == (byte)'F' && b[3] == (byte)'F' &&
            b[8] == (byte)'W' && b[9] == (byte)'E' && b[10] == (byte)'B' && b[11] == (byte)'P';

        private static void ParseElgatoIconsJson(
            byte[] bytes,
            string rootPrefix,
            Dictionary<string, (string? Name, List<string> Tags)> map)
        {
            try
            {
                using var doc = JsonDocument.Parse(bytes);
                if (doc.RootElement.ValueKind != JsonValueKind.Array) return;

                foreach (var item in doc.RootElement.EnumerateArray())
                {
                    if (item.ValueKind != JsonValueKind.Object) continue;
                    var rawPath = GetJsonString(item, "path");
                    var normalized = ElgatoProfileImporter.NormalizeEntryPath(rawPath);
                    if (string.IsNullOrWhiteSpace(normalized)) continue;

                    var name = GetJsonString(item, "name");
                    var tags = new List<string>();
                    if (item.TryGetProperty("tags", out var tagsEl) && tagsEl.ValueKind == JsonValueKind.Array)
                    {
                        foreach (var t in tagsEl.EnumerateArray())
                        {
                            if (t.ValueKind == JsonValueKind.String)
                            {
                                var val = t.GetString();
                                if (!string.IsNullOrWhiteSpace(val)) tags.Add(val.Trim());
                            }
                        }
                    }

                    map[normalized] = (name, tags);
                    if (!string.IsNullOrEmpty(rootPrefix))
                        map[rootPrefix + normalized] = (name, tags);
                    if (!normalized.StartsWith("icons/", StringComparison.OrdinalIgnoreCase))
                    {
                        map["icons/" + normalized] = (name, tags);
                        if (!string.IsNullOrEmpty(rootPrefix))
                            map[rootPrefix + "icons/" + normalized] = (name, tags);
                    }
                }
            }
            catch (JsonException)
            {
                throw new InvalidDataException("icons.json do pacote está inválido.");
            }
        }

        private static byte[] ReadEntryBounded(ZipArchiveEntry entry, int maxEntryBytes, ref long totalUncompressed)
        {
            if (entry.Length > maxEntryBytes)
                throw new InvalidDataException("Um ícone do pacote excede o limite de tamanho permitido.");
            if (totalUncompressed + Math.Max(0, entry.Length) > MaxTotalUncompressedBytes)
                throw new InvalidDataException("O tamanho descompactado do pacote excede o limite permitido.");

            using var stream = entry.Open();
            using var ms = new MemoryStream();
            var buffer = new byte[8192];
            var entryTotal = 0;
            int read;
            while ((read = stream.Read(buffer, 0, buffer.Length)) > 0)
            {
                entryTotal += read;
                totalUncompressed += read;
                if (entryTotal > maxEntryBytes)
                    throw new InvalidDataException("Um ícone do pacote excede o limite de tamanho permitido.");
                if (totalUncompressed > MaxTotalUncompressedBytes)
                    throw new InvalidDataException("O tamanho descompactado do pacote excede o limite permitido.");
                ms.Write(buffer, 0, read);
            }
            return ms.ToArray();
        }

        private static void CopyBounded(Stream source, MemoryStream dest, int maxBytes, string errorMessage)
        {
            var buffer = new byte[8192];
            var total = 0;
            int read;
            while ((read = source.Read(buffer, 0, buffer.Length)) > 0)
            {
                total += read;
                if (total > maxBytes)
                    throw new InvalidDataException(errorMessage);
                dest.Write(buffer, 0, read);
            }
        }

        private static bool IsIgnoredMetadataEntry(string normalizedPath)
        {
            if (normalizedPath.StartsWith("__MACOSX/", StringComparison.OrdinalIgnoreCase))
                return true;
            var fileName = Path.GetFileName(normalizedPath);
            return fileName.Equals(".DS_Store", StringComparison.OrdinalIgnoreCase) ||
                   fileName.Equals("Thumbs.db", StringComparison.OrdinalIgnoreCase) ||
                   fileName.StartsWith("._", StringComparison.Ordinal);
        }

        private static string DerivePackNameFromFile(string? fileName)
        {
            if (string.IsNullOrWhiteSpace(fileName)) return "Pacote de ícones";
            var name = Path.GetFileName(fileName);
            foreach (var suffix in new[] { ".streamDeckIconPack", ".sdIconPack", ".zip" })
            {
                if (name.EndsWith(suffix, StringComparison.OrdinalIgnoreCase))
                {
                    name = name[..^suffix.Length];
                    break;
                }
            }
            var humanized = HumanizeName(name);
            return string.IsNullOrWhiteSpace(humanized) ? "Pacote de ícones" : humanized;
        }

        private static string HumanizeName(string raw)
        {
            if (string.IsNullOrWhiteSpace(raw)) return "Icon";
            var cleaned = raw.Replace('_', ' ').Replace('-', ' ').Trim();
            while (cleaned.Contains("  ", StringComparison.Ordinal))
                cleaned = cleaned.Replace("  ", " ", StringComparison.Ordinal);
            return string.IsNullOrWhiteSpace(cleaned) ? "Icon" : cleaned;
        }

        private static string MakeUniqueSlug(string raw, HashSet<string> used)
        {
            var sb = new StringBuilder();
            foreach (var c in raw.ToLowerInvariant())
            {
                if (char.IsAsciiLetterOrDigit(c)) sb.Append(c);
                else if (c is ' ' or '-' or '_' or '.') sb.Append('_');
            }
            var slug = sb.ToString().Trim('_');
            if (string.IsNullOrEmpty(slug)) slug = "icon";
            if (slug.Length > 64) slug = slug[..64];

            var candidate = slug;
            var suffix = 2;
            while (!used.Add(candidate))
            {
                candidate = $"{slug}_{suffix}";
                suffix++;
            }
            return candidate;
        }

        private string GenerateUniquePackId(string name)
        {
            lock (_lock)
            {
                var used = new HashSet<string>(_packs.Keys, StringComparer.OrdinalIgnoreCase)
                {
                    PersonalPackId
                };
                return MakeUniqueSlug(name, used);
            }
        }

        private void PersistNewPack(IconPackManifest manifest, List<(IconPackEntry Entry, byte[] Bytes)> icons)
        {
            var packDir = GetPackDirectory(manifest.Id);
            Directory.CreateDirectory(packDir);
            try
            {
                foreach (var (entry, bytes) in icons)
                {
                    var path = SafeAssetPath(manifest.Id, entry.FileName)
                        ?? throw new InvalidDataException("Caminho de ícone inválido.");
                    File.WriteAllBytes(path, bytes);
                }

                lock (_lock)
                {
                    SaveManifestAtomic(manifest);
                    _packs[manifest.Id] = manifest;
                    _iconIndexes[manifest.Id] = BuildIconIndex(manifest);
                }
            }
            catch
            {
                if (Directory.Exists(packDir))
                {
                    try { Directory.Delete(packDir, recursive: true); }
                    catch (IOException) { }
                    catch (UnauthorizedAccessException) { }
                }
                throw;
            }
        }

        private void SaveManifestAtomic(IconPackManifest manifest)
        {
            var packDir = GetPackDirectory(manifest.Id);
            Directory.CreateDirectory(packDir);
            var target = Path.Combine(packDir, "pack.json");
            var temp = target + ".tmp";
            using (var stream = new FileStream(temp, FileMode.Create, FileAccess.Write, FileShare.None))
            {
                JsonSerializer.Serialize(stream, manifest, _jsonOptions);
                stream.Flush(flushToDisk: true);
            }
            File.Move(temp, target, overwrite: true);
        }

        private void LoadAllFromDisk()
        {
            if (!Directory.Exists(_packsRoot)) return;
            lock (_lock)
            {
                foreach (var dir in Directory.GetDirectories(_packsRoot))
                {
                    var manifestPath = Path.Combine(dir, "pack.json");
                    if (!File.Exists(manifestPath)) continue;
                    try
                    {
                        var manifest = JsonSerializer.Deserialize<IconPackManifest>(
                            File.ReadAllText(manifestPath), _jsonOptions);
                        if (manifest != null && IsValidId(manifest.Id))
                        {
                            manifest.Icons ??= new List<IconPackEntry>();
                            _packs[manifest.Id] = manifest;
                            _iconIndexes[manifest.Id] = BuildIconIndex(manifest);
                        }
                    }
                    catch (Exception ex) when (ex is IOException or JsonException or UnauthorizedAccessException)
                    {
                        _logger.LogWarning(ex, "Erro ao carregar pacote de ícones em {Path}", manifestPath);
                    }
                }
            }
        }

        private string GetPackDirectory(string packId) => Path.Combine(_packsRoot, packId);

        private string? SafeAssetPath(string packId, string fileName)
        {
            if (!IsValidId(packId) || string.IsNullOrWhiteSpace(fileName)) return null;
            if (fileName.Contains('/') || fileName.Contains('\\') || fileName.Contains("..", StringComparison.Ordinal))
                return null;
            var packDir = Path.GetFullPath(GetPackDirectory(packId));
            var full = Path.GetFullPath(Path.Combine(packDir, fileName));
            var prefix = packDir.EndsWith(Path.DirectorySeparatorChar)
                ? packDir
                : packDir + Path.DirectorySeparatorChar;
            return full.StartsWith(prefix, StringComparison.OrdinalIgnoreCase) ? full : null;
        }

        private static bool MatchesAllTokens(IconPackEntry icon, string normalizedPackName, string[] tokens)
        {
            var haystack = new StringBuilder();
            haystack.Append(NormalizeSearchText(icon.Name)).Append(' ');
            haystack.Append(NormalizeSearchText(icon.Id.Replace('_', ' '))).Append(' ');
            haystack.Append(normalizedPackName).Append(' ');
            if (icon.Tags != null)
            {
                foreach (var tag in icon.Tags)
                {
                    haystack.Append(NormalizeSearchText(tag)).Append(' ');
                }
            }
            var combined = haystack.ToString();
            foreach (var token in tokens)
            {
                if (!combined.Contains(token, StringComparison.Ordinal))
                    return false;
            }
            return true;
        }

        private static string NormalizeSearchText(string input)
        {
            if (string.IsNullOrWhiteSpace(input)) return string.Empty;
            var formD = input.Trim().ToLowerInvariant().Normalize(NormalizationForm.FormD);
            var sb = new StringBuilder(formD.Length);
            foreach (var c in formD)
            {
                if (CharUnicodeInfo.GetUnicodeCategory(c) != UnicodeCategory.NonSpacingMark)
                    sb.Append(c);
            }
            return sb.ToString().Normalize(NormalizationForm.FormC);
        }

        private static string? GetJsonString(JsonElement obj, string name)
        {
            if (obj.ValueKind != JsonValueKind.Object) return null;
            foreach (var prop in obj.EnumerateObject())
            {
                if (string.Equals(prop.Name, name, StringComparison.OrdinalIgnoreCase) &&
                    prop.Value.ValueKind == JsonValueKind.String)
                {
                    return prop.Value.GetString();
                }
            }
            return null;
        }

        private static IconPackSummaryDto ToSummary(IconPackManifest manifest) => new()
        {
            Id = manifest.Id,
            Name = manifest.Name,
            Author = manifest.Author,
            Version = manifest.Version,
            Description = manifest.Description,
            SourceFormat = manifest.SourceFormat,
            ImportedAtUtc = manifest.ImportedAtUtc,
            IconCount = manifest.Icons.Count,
            IsPersonal = string.Equals(manifest.Id, PersonalPackId, StringComparison.OrdinalIgnoreCase),
        };

        private static IconPackDetailDto ToDetail(IconPackManifest manifest) => new()
        {
            Id = manifest.Id,
            Name = manifest.Name,
            Author = manifest.Author,
            Version = manifest.Version,
            Description = manifest.Description,
            SourceFormat = manifest.SourceFormat,
            ImportedAtUtc = manifest.ImportedAtUtc,
            IconCount = manifest.Icons.Count,
            IsPersonal = string.Equals(manifest.Id, PersonalPackId, StringComparison.OrdinalIgnoreCase),
            Icons = manifest.Icons.Select(i => ToIconDto(manifest, i)).ToList(),
        };

        private static IconPackIconDto ToIconDto(IconPackManifest pack, IconPackEntry icon) => new()
        {
            PackId = pack.Id,
            PackName = pack.Name,
            IconId = icon.Id,
            Name = icon.Name,
            ContentType = icon.ContentType,
            Tags = new List<string>(icon.Tags),
            SizeBytes = icon.SizeBytes,
            AssetUrl = $"/api/icon-packs/{pack.Id}/icons/{icon.Id}",
        };
    }
}

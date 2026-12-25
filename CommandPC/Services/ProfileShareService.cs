using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using Command.Lib;
using Command.Models;

namespace Command.Services
{
    public sealed record ProfileShareEncodeResult(
        string Code,
        string Name,
        int ButtonCount,
        bool StrippedSecrets);

    public sealed record ProfileSharePreviewResult(
        DeckProfile Profile,
        string Name,
        int ButtonCount,
        int Rows,
        int Columns,
        IReadOnlyList<string> ActionTypes,
        bool ContainsPrivilegedActions);

    /// <summary>
    /// Codifica e decodifica perfis individuais do Stream Deck em códigos compactos
    /// (Deflate + Base64Url com prefixo "CMD1:") removendo segredos e imagens pesadas
    /// para compartilhamento rápido por QR code ou área de transferência.
    /// </summary>
    public sealed class ProfileShareService
    {
        public const string Prefix = "CMD1:";
        public const int MaxEncodedLength = 65536;
        public const int MaxDecompressedBytes = 524288;

        private static readonly HashSet<string> SecretParamKeywords = new(StringComparer.OrdinalIgnoreCase)
        {
            "token", "secret", "password", "apikey", "api_key", "authorization", "auth", "webhook", "headers", "cookie", "bearer",
        };

        private static readonly JsonSerializerOptions CompactJsonOptions = new()
        {
            PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
            PropertyNameCaseInsensitive = true,
            DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
            WriteIndented = false,
        };

        public ProfileShareEncodeResult Encode(DeckProfile profile)
        {
            if (profile == null) throw new ArgumentNullException(nameof(profile));

            var sanitized = SanitizeForSharing(profile, out var strippedSecrets);
            var jsonBytes = JsonSerializer.SerializeToUtf8Bytes(sanitized, CompactJsonOptions);

            byte[] compressed;
            using (var ms = new MemoryStream())
            {
                using (var deflate = new DeflateStream(ms, CompressionLevel.Optimal, leaveOpen: true))
                {
                    deflate.Write(jsonBytes, 0, jsonBytes.Length);
                }
                compressed = ms.ToArray();
            }

            var base64Url = Convert.ToBase64String(compressed)
                .TrimEnd('=')
                .Replace('+', '-')
                .Replace('/', '_');

            return new ProfileShareEncodeResult(
                Code: Prefix + base64Url,
                Name: sanitized.Name,
                ButtonCount: sanitized.Buttons?.Count ?? 0,
                StrippedSecrets: strippedSecrets);
        }

        public ProfileSharePreviewResult DecodeAndPreview(string? rawCode)
        {
            if (string.IsNullOrWhiteSpace(rawCode))
                throw new ArgumentException(L.T("Cole ou escaneie um código de compartilhamento para continuar."));

            var trimmed = rawCode.Trim();
            if (trimmed.Length > MaxEncodedLength)
                throw new ArgumentException(L.T("Este código de compartilhamento é grande demais para ser importado."));

            if (!trimmed.StartsWith(Prefix, StringComparison.Ordinal))
                throw new ArgumentException(L.T("Este código de compartilhamento não é válido. Peça a quem enviou para copiá-lo novamente."));

            var payload = trimmed[Prefix.Length..];
            var base64 = payload.Replace('-', '+').Replace('_', '/');
            switch (base64.Length % 4)
            {
                case 2: base64 += "=="; break;
                case 3: base64 += "="; break;
                case 1: throw new ArgumentException(L.T("Este código de compartilhamento está incompleto ou inválido. Peça a quem enviou para copiá-lo novamente."));
            }

            byte[] compressed;
            try
            {
                compressed = Convert.FromBase64String(base64);
            }
            catch (FormatException ex)
            {
                throw new ArgumentException(L.T("Este código de compartilhamento está incompleto ou inválido. Peça a quem enviou para copiá-lo novamente."), ex);
            }

            byte[] decompressed;
            try
            {
                using var input = new MemoryStream(compressed);
                using var deflate = new DeflateStream(input, CompressionMode.Decompress);
                using var output = new MemoryStream();
                var buffer = new byte[4096];
                int total = 0;
                int read;
                while ((read = deflate.Read(buffer, 0, buffer.Length)) > 0)
                {
                    total += read;
                    if (total > MaxDecompressedBytes)
                        throw new ArgumentException(L.T("Este perfil compartilhado é grande demais para ser importado."));
                    output.Write(buffer, 0, read);
                }
                decompressed = output.ToArray();
            }
            catch (InvalidDataException ex)
            {
                throw new ArgumentException(L.T("Este código de compartilhamento está incompleto ou inválido. Peça a quem enviou para copiá-lo novamente."), ex);
            }

            DeckProfile? profile;
            try
            {
                profile = JsonSerializer.Deserialize<DeckProfile>(decompressed, CompactJsonOptions);
            }
            catch (JsonException ex)
            {
                throw new ArgumentException(L.T("Este código de compartilhamento está incompleto ou inválido. Peça a quem enviou para copiá-lo novamente."), ex);
            }

            if (profile == null)
                throw new ArgumentException(L.T("Este código de compartilhamento não contém um perfil válido."));

            profile.Buttons ??= new List<DeckButton>();
            profile.Rows = Math.Clamp(profile.Rows <= 0 ? 3 : profile.Rows, 1, 20);
            profile.Columns = Math.Clamp(profile.Columns <= 0 ? 4 : profile.Columns, 1, 20);

            var actionTypes = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            bool hasPrivileged = false;
            foreach (var btn in profile.Buttons)
            {
                if (ActionPolicy.IsPrivilegedInfo(btn))
                    hasPrivileged = true;
                foreach (var slot in DeckButton.ActionSlots)
                {
                    var act = btn.ActionFor(slot);
                    if (act == null || string.IsNullOrWhiteSpace(act.Type)) continue;
                    actionTypes.Add(act.Type);
                    if (ActionPolicy.IsPrivileged(act))
                        hasPrivileged = true;
                }
            }

            return new ProfileSharePreviewResult(
                Profile: profile,
                Name: string.IsNullOrWhiteSpace(profile.Name) ? "Shared Profile" : profile.Name.Trim(),
                ButtonCount: profile.Buttons.Count,
                Rows: profile.Rows,
                Columns: profile.Columns,
                ActionTypes: actionTypes.OrderBy(t => t, StringComparer.OrdinalIgnoreCase).ToList(),
                ContainsPrivilegedActions: hasPrivileged);
        }

        private static DeckProfile SanitizeForSharing(DeckProfile source, out bool strippedSecrets)
        {
            var clone = JsonSerializer.Deserialize<DeckProfile>(
                JsonSerializer.SerializeToUtf8Bytes(source, CompactJsonOptions), CompactJsonOptions)!;

            clone.Id = string.Empty;
            clone.Revision = null;
            clone.IsDefault = false;
            clone.BackgroundImageBase64 = null;

            bool stripped = false;
            clone.Buttons ??= new List<DeckButton>();
            foreach (var btn in clone.Buttons)
            {
                btn.Id = string.Empty;
                // Evita estourar o tamanho do QR code com bitmaps inline grandes.
                if (btn.IconBase64?.Length > 4096) btn.IconBase64 = null;
                if (btn.ActiveIconBase64?.Length > 4096) btn.ActiveIconBase64 = null;

                foreach (var slot in DeckButton.ActionSlots)
                {
                    var act = btn.ActionFor(slot);
                    if (act?.Parameters == null) continue;
                    var keysToRemove = new List<string>();
                    foreach (var key in act.Parameters.Keys)
                    {
                        if (IsSecretKey(key))
                        {
                            keysToRemove.Add(key);
                        }
                    }
                    foreach (var k in keysToRemove)
                    {
                        act.Parameters.Remove(k);
                        stripped = true;
                    }
                }
            }

            strippedSecrets = stripped;
            return clone;
        }

        private static bool IsSecretKey(string key)
        {
            if (string.IsNullOrWhiteSpace(key)) return false;
            foreach (var kw in SecretParamKeywords)
            {
                if (key.Contains(kw, StringComparison.OrdinalIgnoreCase))
                    return true;
            }
            return false;
        }
    }
}

using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text.Json;
using Command.Models;

namespace Command.Services
{
    /// <summary>
    /// Backup dos perfis num arquivo .command: um zip com manifest.json e um JSON por
    /// perfil (os icones personalizados vao junto, em base64, dentro dos botoes).
    ///
    /// Importar e restaurar: um perfil com o mesmo id substitui o atual, os demais sao
    /// adicionados. Os ids sao mantidos para os botoes "abrir perfil" continuarem apontando
    /// para as pastas certas.
    /// </summary>
    public class BackupService
    {
        public const int FormatVersion = 1;
        public const long MaxSize = 50 * 1024 * 1024;

        private static readonly JsonSerializerOptions Json = new()
        {
            PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
            PropertyNameCaseInsensitive = true,
            WriteIndented = true,
        };

        private readonly StreamDeckConfigService _config;
        private readonly StagedRestoreCoordinator? _stagedRestore;

        public BackupService(StreamDeckConfigService config, StagedRestoreCoordinator? stagedRestore = null)
        {
            _config = config;
            _stagedRestore = stagedRestore;
        }

        public byte[] Export()
        {
            var profiles = _config.GetProfilesSnapshot();
            using var ms = new MemoryStream();
            using (var zip = new ZipArchive(ms, ZipArchiveMode.Create, leaveOpen: true))
            {
                Write(zip, "manifest.json", new Manifest
                {
                    Format = FormatVersion,
                    App = "Command",
                    Version = typeof(BackupService).Assembly.GetName().Version?.ToString(3),
                    ExportedAt = DateTime.UtcNow,
                    Profiles = profiles.Count,
                });
                foreach (var p in profiles)
                    Write(zip, $"profiles/{p.Id}.json", p);
            }
            return ms.ToArray();
        }

        /// <summary>Le os perfis de um backup. Lanca InvalidDataException se o arquivo nao for um.</summary>
        public static List<DeckProfile> Read(Stream stream) => ReadWithReport(stream).Profiles;

        /// <summary>
        /// Le os perfis de um backup (.command, .droiddeck), perfil Elgato (.streamDeckProfile),
        /// Macro Deck (.zip) ou Bitfocus Companion (.companionconfig em JSON ou gzip),
        /// devolvendo um relatorio estruturado com contagem de botoes convertidos e acoes ignoradas.
        /// </summary>
        public static BackupReadResult ReadWithReport(Stream stream)
        {
            ArgumentNullException.ThrowIfNull(stream);

            // Buffer into a bounded MemoryStream so we can safely inspect magic bytes on any stream.
            using var buffered = new MemoryStream();
            var copyBuf = new byte[16 * 1024];
            long totalRead = 0;
            int n;
            while ((n = stream.Read(copyBuf, 0, copyBuf.Length)) > 0)
            {
                totalRead += n;
                if (totalRead > MaxSize)
                    throw new InvalidDataException("O arquivo excede o limite máximo de 50 MB.");
                buffered.Write(copyBuf, 0, n);
            }

            var rawBytes = buffered.ToArray();
            if (rawBytes.Length < 2)
                throw new InvalidDataException("O arquivo não é um backup válido do Command.");

            // Gzip magic bytes (0x1F 0x8B): Bitfocus Companion gzip-compressed export.
            if (rawBytes[0] == 0x1F && rawBytes[1] == 0x8B)
            {
                buffered.Position = 0;
                byte[] decompressed;
                try
                {
                    decompressed = CompanionProfileImporter.DecompressGzipBounded(buffered, MaxSize);
                }
                catch (InvalidDataException)
                {
                    throw;
                }
                catch (IOException ex)
                {
                    throw new InvalidDataException("Arquivo Companion gzip corrompido.", ex);
                }

                return CompanionProfileImporter.ReadJson(decompressed);
            }

            // Plain JSON object ('{'): Bitfocus Companion JSON export.
            if (CompanionProfileImporter.LooksLikeJsonObject(rawBytes))
                return CompanionProfileImporter.ReadJson(rawBytes);

            // Companion v4+ YAML export: fail fast with a clear, actionable message.
            if (CompanionProfileImporter.LooksLikeYaml(rawBytes))
                throw new InvalidDataException("Exportação Companion em YAML não é suportada; exporte no formato JSON (.companionconfig).");

            // ZIP magic bytes ('PK' = 0x50 0x4B): .command, .droiddeck, .streamDeckProfile, Macro Deck .zip
            if (rawBytes[0] != 0x50 || rawBytes[1] != 0x4B)
                throw new InvalidDataException("O arquivo não é um backup válido do Command.");

            buffered.Position = 0;
            ZipArchive zip;
            try
            {
                zip = new ZipArchive(buffered, ZipArchiveMode.Read);
            }
            catch (InvalidDataException)
            {
                throw new InvalidDataException("O arquivo não é um backup válido do Command.");
            }

            try
            {
                using var _ = zip;
                foreach (var entry in zip.Entries)
                {
                    if (ElgatoProfileImporter.NormalizeEntryPath(entry.FullName) == null)
                        throw new InvalidDataException("Arquivo de backup contém caminhos inválidos.");
                }

                var manifestEntry = zip.GetEntry("manifest.json");
                if (manifestEntry == null)
                {
                    if (ElgatoProfileImporter.IsElgatoArchive(zip))
                        return ElgatoProfileImporter.Read(zip);
                    if (MacroDeckProfileImporter.IsMacroDeckArchive(zip))
                        return MacroDeckProfileImporter.Read(zip);
                    throw new InvalidDataException("Não é um backup do Command (falta o manifest.json).");
                }

                Manifest? manifest;
                using (var s = manifestEntry.Open())
                    manifest = JsonSerializer.Deserialize<Manifest>(s, Json);

                if (manifest == null || (manifest.App != "Command" && manifest.App != "DroidDeck"))
                {
                    if (ElgatoProfileImporter.IsElgatoArchive(zip))
                        return ElgatoProfileImporter.Read(zip);
                    if (MacroDeckProfileImporter.IsMacroDeckArchive(zip))
                        return MacroDeckProfileImporter.Read(zip);
                    throw new InvalidDataException("Não é um backup do Command.");
                }
                if (manifest.Format > FormatVersion)
                    throw new InvalidDataException("Backup de uma versão mais nova do Command. Atualize o Command no PC.");

                var result = new BackupReadResult
                {
                    Format = string.Equals(manifest.App, "DroidDeck", StringComparison.OrdinalIgnoreCase)
                        ? "droiddeck"
                        : "command",
                };
                foreach (var entry in zip.Entries.Where(e => e.FullName.StartsWith("profiles/", StringComparison.Ordinal) && e.FullName.EndsWith(".json", StringComparison.Ordinal)))
                {
                    using var s = entry.Open();
                    var profile = JsonSerializer.Deserialize<DeckProfile>(s, Json);
                    if (profile != null && StreamDeckConfigService.IsValidProfileId(profile.Id))
                    {
                        result.Profiles.Add(profile);
                        result.ConvertedButtons += profile.Buttons?.Count ?? 0;
                    }
                }
                return result;
            }
            catch (InvalidDataException)
            {
                throw;
            }
            catch (Exception ex) when (ex is JsonException or IOException)
            {
                throw new InvalidDataException("Arquivo de backup corrompido.", ex);
            }
        }

        /// <summary>
        /// Inspeciona os perfis importados contra a ActionPolicy para requisicoes remotas.
        /// Devolve quantos botoes tem violacao privilegiada, quantos sao seguros e os rotulos bloqueados.
        /// </summary>
        public static (int PrivilegedCount, int SafeButtonCount, List<string> PrivilegedLabels) InspectRemoteViolations(
            IEnumerable<DeckProfile> profiles,
            Func<string, DeckProfile?> getSaved)
        {
            var privilegedCount = 0;
            var safeCount = 0;
            var labels = new List<string>();

            foreach (var profile in profiles)
            {
                var saved = getSaved(profile.Id);
                foreach (var button in profile.AllButtons())
                {
                    if (HasRemoteViolation(button, saved))
                    {
                        privilegedCount++;
                        labels.Add(string.IsNullOrWhiteSpace(button.Label) ? (button.Action?.Type ?? "Botão") : button.Label!);
                    }
                    else
                    {
                        safeCount++;
                    }
                }
            }

            return (privilegedCount, safeCount, labels);
        }

        /// <summary>
        /// Remove acoes ou botoes privilegiados para permitir importacao segura a partir de um
        /// cliente remoto sem nunca contornar a ActionPolicy.
        /// </summary>
        public static int StripPrivilegedForRemote(
            List<DeckProfile> profiles,
            Func<string, DeckProfile?> getSaved,
            List<SkippedImportItem>? skippedOut = null)
        {
            var strippedCount = 0;

            foreach (var profile in profiles)
            {
                var saved = getSaved(profile.Id);
                profile.EnsurePagesNormalized();
                foreach (var page in profile.Pages!)
                {
                    var keptButtons = new List<DeckButton>();

                    foreach (var button in page.Buttons ?? new List<DeckButton>())
                    {
                        var before = saved?.AllButtons().FirstOrDefault(b => b.Id == button.Id);

                        if (ActionPolicy.IsPrivilegedInfo(button) &&
                            (before == null || !SameDynamicInfo(before, button)))
                        {
                            strippedCount++;
                            skippedOut?.Add(new SkippedImportItem
                            {
                                ProfileName = profile.Name,
                                ButtonLabel = button.Label ?? "",
                                ActionType = button.DynamicType ?? "info",
                                Reason = "privileged_remote_stripped",
                            });
                            continue;
                        }

                        var hadPrimary = button.Action != null;
                        var strippedPrimary = false;
                        var strippedAnySlot = false;

                        if (IsSlotRemoteViolation(button.Action, before?.Action))
                        {
                            strippedPrimary = true;
                            strippedAnySlot = true;
                            RecordStripped(skippedOut, profile.Name, button.Label, button.Action?.Type);
                            button.Action = null;
                        }
                        if (IsSlotRemoteViolation(button.LongPressAction, before?.LongPressAction))
                        {
                            strippedAnySlot = true;
                            RecordStripped(skippedOut, profile.Name, button.Label, button.LongPressAction?.Type);
                            button.LongPressAction = null;
                        }
                        if (IsSlotRemoteViolation(button.DoubleTapAction, before?.DoubleTapAction))
                        {
                            strippedAnySlot = true;
                            RecordStripped(skippedOut, profile.Name, button.Label, button.DoubleTapAction?.Type);
                            button.DoubleTapAction = null;
                        }
                        if (IsSlotRemoteViolation(button.ActiveAction, before?.ActiveAction))
                        {
                            strippedAnySlot = true;
                            RecordStripped(skippedOut, profile.Name, button.Label, button.ActiveAction?.Type);
                            button.ActiveAction = null;
                        }

                        if (strippedAnySlot) strippedCount++;

                        var hasRemainingBehavior = button.Action != null ||
                            button.LongPressAction != null ||
                            button.DoubleTapAction != null ||
                            button.ActiveAction != null ||
                            !string.IsNullOrEmpty(button.DynamicType);

                        if (hadPrimary && strippedPrimary && !hasRemainingBehavior)
                            continue;

                        keptButtons.Add(button);
                    }

                    page.Buttons = keptButtons;
                }

                profile.Buttons = profile.Pages[0].Buttons;
            }

            return strippedCount;
        }

        private static bool HasRemoteViolation(DeckButton button, DeckProfile? saved)
        {
            var before = saved?.AllButtons().FirstOrDefault(b => b.Id == button.Id);
            foreach (var slot in DeckButton.ActionSlots)
            {
                if (IsSlotRemoteViolation(button.ActionFor(slot), before?.ActionFor(slot)))
                    return true;
            }
            return ActionPolicy.IsPrivilegedInfo(button) && (before == null || !SameDynamicInfo(before, button));
        }

        private static bool IsSlotRemoteViolation(DeckAction? incoming, DeckAction? saved) =>
            ActionPolicy.IsPrivileged(incoming) && (saved == null || !ActionPolicy.SameAction(saved, incoming));

        private static bool SameDynamicInfo(DeckButton a, DeckButton b) =>
            string.Equals(a.DynamicType, b.DynamicType, StringComparison.OrdinalIgnoreCase) &&
            ActionPolicy.SameAction(
                new DeckAction { Parameters = a.DynamicParameters ?? new() },
                new DeckAction { Parameters = b.DynamicParameters ?? new() });

        private static void RecordStripped(List<SkippedImportItem>? skippedOut, string profileName, string? label, string? actionType)
        {
            skippedOut?.Add(new SkippedImportItem
            {
                ProfileName = profileName,
                ButtonLabel = label ?? "",
                ActionType = actionType ?? "privileged",
                Reason = "privileged_remote_stripped",
            });
        }

        public BackupRestorePreviewDto PreviewImport(
            BackupReadResult parsed,
            bool isLocalRequest)
        {
            if (_stagedRestore != null)
            {
                return _stagedRestore.BuildPreview(
                    parsed.Profiles,
                    incomingRoutines: null,
                    incomingPermissions: null,
                    isLocalRequest: isLocalRequest,
                    format: parsed.Format,
                    convertedButtons: parsed.ConvertedButtons);
            }

            var added = new List<string>();
            var replaced = new List<string>();
            foreach (var profile in parsed.Profiles)
            {
                var label = string.IsNullOrWhiteSpace(profile.Name) ? profile.Id : profile.Name;
                if (_config.TryGetProfile(profile.Id, out _)) replaced.Add(label);
                else added.Add(label);
            }

            int privilegedCount = 0;
            int safeButtonCount = 0;
            List<string>? privilegedButtons = null;
            bool canStripPrivileged = false;
            if (!isLocalRequest && parsed.Profiles.Count > 0)
            {
                var (priv, safe, labels) = InspectRemoteViolations(
                    parsed.Profiles,
                    id => _config.TryGetProfile(id, out var existing) ? existing : null);
                privilegedCount = priv;
                safeButtonCount = safe;
                if (priv > 0)
                {
                    canStripPrivileged = true;
                    privilegedButtons = labels.Take(20).ToList();
                }
            }

            return new BackupRestorePreviewDto(
                Success: true,
                ProfilesAdded: added.Count,
                ProfilesReplaced: replaced.Count,
                AddedProfileNames: added,
                ReplacedProfileNames: replaced,
                Format: parsed.Format,
                ConvertedButtons: parsed.ConvertedButtons,
                CanStripPrivileged: canStripPrivileged,
                PrivilegedCount: privilegedCount,
                SafeButtonCount: safeButtonCount,
                PrivilegedButtons: privilegedButtons);
        }

        public StagedRestoreResult ImportWithResult(
            IEnumerable<DeckProfile> profiles,
            bool isLocalRequest = true,
            bool stripPrivileged = false)
        {
            if (_stagedRestore != null)
            {
                return _stagedRestore.ApplyRestore(
                    profiles,
                    incomingRoutines: null,
                    incomingPermissions: null,
                    isLocalRequest: isLocalRequest,
                    stripPrivileged: stripPrivileged,
                    createSafetySnapshot: true,
                    safetyNote: "Pre-import safety snapshot");
            }

            var count = 0;
            foreach (var p in profiles)
            {
                _config.SaveProfile(p);
                count++;
            }
            return new StagedRestoreResult(
                Success: true,
                RestoredProfilesCount: count,
                RestoredRoutinesCount: 0,
                RestoredPermissionsCount: 0);
        }

        public int Import(IEnumerable<DeckProfile> profiles)
        {
            var result = ImportWithResult(profiles, isLocalRequest: true, stripPrivileged: false);
            if (!result.Success)
            {
                throw new InvalidOperationException(result.ErrorMessage ?? "Backup import failed and was rolled back.");
            }
            return result.RestoredProfilesCount;
        }

        private static void Write(ZipArchive zip, string name, object value)
        {
            var entry = zip.CreateEntry(name, CompressionLevel.Optimal);
            using var s = entry.Open();
            JsonSerializer.Serialize(s, value, Json);
        }

        public class Manifest
        {
            public int Format { get; set; }
            public string? App { get; set; }
            public string? Version { get; set; }
            public DateTime ExportedAt { get; set; }
            public int Profiles { get; set; }
        }
    }

    public sealed class BackupReadResult
    {
        public string Format { get; set; } = "command";
        public List<DeckProfile> Profiles { get; set; } = new();
        public int ConvertedButtons { get; set; }
        public List<SkippedImportItem> SkippedActions { get; set; } = new();
    }

    public sealed class SkippedImportItem
    {
        public string ProfileName { get; set; } = "";
        public string ButtonLabel { get; set; } = "";
        public string ActionType { get; set; } = "";
        public string Reason { get; set; } = "";
    }
}

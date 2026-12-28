using Command.Lib;
using System;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Command.Models;
using Microsoft.Extensions.Logging;

namespace Command.Services
{
    public class StreamDeckConfigService
    {
        private readonly ILogger<StreamDeckConfigService> _logger;
        private readonly string _profilesDirectory;
        private readonly string _layoutPath;
        private readonly string _snapshotPath;
        private readonly object _lock = new object();
        private List<DeckProfile> _cache = new List<DeckProfile>();
        private volatile ProfileSnapshot _snapshot = ProfileSnapshot.Empty;
        private DeviceLayout _layout = new DeviceLayout();

        private readonly JsonSerializerOptions _jsonOptions;

        public StreamDeckConfigService(ILogger<StreamDeckConfigService> logger) : this(logger, AppPaths.RoamingDir) { }

        internal StreamDeckConfigService(ILogger<StreamDeckConfigService> logger, string baseDir)
        {
            _logger = logger;
            _jsonOptions = new JsonSerializerOptions
            {
                WriteIndented = true,
                PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
                PropertyNameCaseInsensitive = true
            };

            _profilesDirectory = Path.Combine(baseDir, "Profiles");
            _layoutPath = Path.Combine(baseDir, "layout.json");
            _snapshotPath = Path.Combine(baseDir, "deck-profiles.json");

            EnsureDirectoryExists();
            LoadProfiles();
            LoadLayout();
        }

        // ---- Grade física do deck (definida pelo celular, usada pelo configurador) ----
        public DeviceLayout GetLayout()
        {
            lock (_lock)
            {
                return new DeviceLayout { Rows = _layout.Rows, Columns = _layout.Columns };
            }
        }

        public void SaveLayout(DeviceLayout layout)
        {
            lock (_lock)
            {
                _layout = new DeviceLayout
                {
                    Rows = System.Math.Clamp(layout.Rows, 1, 20),
                    Columns = System.Math.Clamp(layout.Columns, 1, 20)
                };
                try { File.WriteAllText(_layoutPath, JsonSerializer.Serialize(_layout, _jsonOptions)); }
#pragma warning disable CA1031 // Persistencia de layout e best-effort com log de erro
                catch (Exception ex) { _logger.LogError(ex, "Error saving layout"); }
#pragma warning restore CA1031
            }
        }

        private void LoadLayout()
        {
            lock (_lock)
            {
                try
                {
                    if (File.Exists(_layoutPath))
                        _layout = JsonSerializer.Deserialize<DeviceLayout>(File.ReadAllText(_layoutPath), _jsonOptions)
                                  ?? new DeviceLayout();
                }
#pragma warning disable CA1031 // Leitura de layout usa defaults em caso de arquivo corrompido ou erro de IO
                catch (Exception ex) { _logger.LogError(ex, "Error loading layout"); }
#pragma warning restore CA1031
            }
        }

        private void EnsureDirectoryExists()
        {
            if (!Directory.Exists(_profilesDirectory))
            {
                Directory.CreateDirectory(_profilesDirectory);
            }
        }

        public IReadOnlyList<DeckProfile> GetProfilesSnapshot() => GetCurrentSnapshot().Profiles;

        public bool TryGetProfile(string id, [NotNullWhen(true)] out DeckProfile? profile)
        {
            if (string.IsNullOrEmpty(id))
            {
                profile = null;
                return false;
            }
            return GetCurrentSnapshot().ProfilesById.TryGetValue(id, out profile);
        }

        public bool TryGetButton(string profileId, string buttonId, [NotNullWhen(true)] out DeckButton? button)
        {
            if (string.IsNullOrEmpty(profileId) || string.IsNullOrEmpty(buttonId))
            {
                button = null;
                return false;
            }
            return GetCurrentSnapshot().ButtonsByKey.TryGetValue((profileId, buttonId), out button);
        }

        public List<DeckProfile> GetProfiles()
        {
            var profiles = GetCurrentSnapshot().Profiles;
            var cloned = JsonSerializer.Deserialize<List<DeckProfile>>(
                JsonSerializer.SerializeToUtf8Bytes(profiles, _jsonOptions), _jsonOptions)!;
            foreach (var profile in cloned)
            {
                profile?.EnsurePagesNormalized();
            }
            return cloned;
        }

        public DeckProfile? GetProfile(string id)
        {
            return TryGetProfile(id, out var profile) ? Clone(profile) : null;
        }

        private ProfileSnapshot GetCurrentSnapshot()
        {
            var snapshot = _snapshot;
            var cache = Volatile.Read(ref _cache);
            if (ReferenceEquals(snapshot.Source, cache) && snapshot.Profiles.Count > 0)
                return snapshot;

            lock (_lock)
            {
                if (_cache.Count == 0)
                {
                    var defaultProfile = new DeckProfile { Name = "Default", IsDefault = true };
                    SaveProfile(defaultProfile);
                    return _snapshot;
                }
                if (!ReferenceEquals(_snapshot.Source, _cache))
                    PublishSnapshot(_cache);
                return _snapshot;
            }
        }

        private void PublishSnapshot(List<DeckProfile> next)
        {
            var nextSnapshot = ProfileSnapshot.Build(next);
            Volatile.Write(ref _cache, next);
            _snapshot = nextSnapshot;
        }

        // SEGURANÇA: o Id vem do corpo JSON do cliente e é usado para compor um caminho de
        // arquivo. Sem validação, "..\\..\\..\\algo" permitiria escrever/apagar fora da pasta
        // de perfis (path traversal). Ids legítimos são GUID (backend) ou timestamp numérico
        // (app) — ambos casam com este charset. Rejeita separadores, "." e vazio.
        public static bool IsValidProfileId(string? id)
        {
            if (string.IsNullOrEmpty(id) || id.Length > 128) return false;
            foreach (var c in id)
            {
                if (!(char.IsAsciiLetterOrDigit(c) || c == '-' || c == '_')) return false;
            }
            return true;
        }

        public void SaveProfile(DeckProfile profile) => SaveProfileCore(profile, enforceRevision: false, remote: false);

        internal DeckProfile SaveEditedProfile(DeckProfile profile, bool remote,
            Func<DeckAction, bool>? allowedRemote = null) =>
            SaveProfileCore(profile, enforceRevision: true, remote, allowedRemote);

        private DeckProfile SaveProfileCore(DeckProfile profile, bool enforceRevision, bool remote,
            Func<DeckAction, bool>? allowedRemote = null)
        {
            if (!IsValidProfileId(profile.Id))
                throw new DeckEditException(400, "Perfil inválido.");
            lock (_lock)
            {
                var index = _cache.FindIndex(p => p.Id == profile.Id);
                var saved = index < 0 ? null : _cache[index];
                if (enforceRevision && saved?.Revision != profile.Revision)
                    throw StaleRevision();
                if (remote && ActionPolicy.FindRemoteViolation(profile, saved, allowedRemote) != null)
                    throw PrivilegedButton();

                var updated = Clone(profile);
                updated.EnsurePagesNormalized();
                updated.Revision = NewRevision();
                var next = new List<DeckProfile>(_cache);
                if (index < 0) next.Add(updated);
                else next[index] = updated;
                Commit(next);
                return Clone(updated);
            }
        }

        public void DeleteProfile(string id)
        {
            if (!IsValidProfileId(id))
                throw new DeckEditException(400, "Perfil inválido.");
            lock (_lock)
            {
                Commit(_cache.Where(p => p.Id != id).ToList());
            }
        }

        public DeckProfile DuplicateProfile(string id)
        {
            if (!IsValidProfileId(id))
                throw new DeckEditException(400, "Perfil inválido.");

            lock (_lock)
            {
                var source = _cache.Find(p => p.Id == id);
                if (source == null)
                    throw new DeckEditException(404, "Perfil não encontrado.");

                var copy = Clone(source);
                copy.Id = Guid.NewGuid().ToString();
                copy.IsDefault = false;
                copy.Name = $"{source.Name} ({L.Ui("cópia")})";
                copy.Revision = NewRevision();
                copy.EnsurePagesNormalized();
                foreach (var page in copy.Pages!)
                {
                    foreach (var btn in page.Buttons)
                    {
                        btn.Id = Guid.NewGuid().ToString();
                    }
                }
                copy.Buttons = copy.Pages[0].Buttons;

                var next = new List<DeckProfile>(_cache) { copy };
                Commit(next);
                return Clone(copy);
            }
        }

        public DeckProfile ImportSharedProfile(DeckProfile imported, bool remote)
        {
            if (imported == null)
                throw new DeckEditException(400, "Perfil inválido.");

            if (remote && ActionPolicy.FindRemoteViolation(imported, saved: null) != null)
                throw PrivilegedButton();

            lock (_lock)
            {
                var copy = Clone(imported);
                copy.Id = Guid.NewGuid().ToString();
                copy.IsDefault = false;
                copy.Name = string.IsNullOrWhiteSpace(copy.Name) ? "Imported Profile" : copy.Name.Trim();
                copy.Revision = NewRevision();
                copy.EnsurePagesNormalized();
                foreach (var page in copy.Pages!)
                {
                    foreach (var btn in page.Buttons)
                    {
                        btn.Id = Guid.NewGuid().ToString();
                    }
                }
                copy.Buttons = copy.Pages[0].Buttons;

                var next = new List<DeckProfile>(_cache) { copy };
                Commit(next);
                return Clone(copy);
            }
        }

        public List<DeckProfile> ReorderProfiles(IReadOnlyList<string> profileIds)
        {
            if (profileIds == null)
                throw new DeckEditException(400, "Lista de perfis inválida.");

            lock (_lock)
            {
                var seen = new HashSet<string>(StringComparer.Ordinal);
                foreach (var id in profileIds)
                {
                    if (!IsValidProfileId(id) || !seen.Add(id))
                        throw new DeckEditException(400, "Lista de perfis inválida ou com IDs duplicados.");
                }

                var byId = _cache.ToDictionary(p => p.Id, StringComparer.Ordinal);
                if (profileIds.Count != byId.Count || profileIds.Any(id => !byId.ContainsKey(id)))
                    throw new DeckEditException(400, "A lista de perfis não corresponde aos perfis salvos.");

                var next = profileIds.Select(id => Clone(byId[id])).ToList();
                Commit(next);
                return Clone(_cache);
            }
        }

        internal void TransferButton(DeckTransfer request, bool remote,
            Func<DeckAction, bool>? allowedRemote = null)
        {
            lock (_lock)
            {
                var source = _cache.Find(p => p.Id == request.SourceProfileId);
                var target = _cache.Find(p => p.Id == request.TargetProfileId);
                if (source == null || target == null)
                    throw new DeckEditException(404, "O perfil ou botão foi removido. Reabra a edição.");

                DeckPage? FindSourcePage(DeckProfile p)
                {
                    if (p.Pages == null || p.Pages.Count == 0) return null;
                    if (!string.IsNullOrWhiteSpace(request.SourcePageId))
                        return p.Pages.Find(pg => pg.Id == request.SourcePageId);
                    return p.Pages.Find(pg => pg.Buttons.Exists(b => b.Id == request.ButtonId));
                }

                DeckPage? FindTargetPage(DeckProfile p)
                {
                    if (p.Pages == null || p.Pages.Count == 0) return null;
                    if (!string.IsNullOrWhiteSpace(request.TargetPageId))
                        return p.Pages.Find(pg => pg.Id == request.TargetPageId);
                    return p.Pages[0];
                }

                var sourcePage = FindSourcePage(source);
                var targetPage = FindTargetPage(target);
                var button = sourcePage?.Buttons.Find(b => b.Id == request.ButtonId);
                if (sourcePage == null || targetPage == null || button == null)
                    throw new DeckEditException(404, "O perfil ou botão foi removido. Reabra a edição.");
                if (source.Revision != request.SourceRevision || target.Revision != request.TargetRevision)
                    throw StaleRevision();
                if (request.Operation is not ("move" or "duplicate"))
                    throw new DeckEditException(400, "Operação inválida.");

                var duplicate = request.Operation == "duplicate";
                var sameProfileAndPage = ReferenceEquals(source, target) && string.Equals(sourcePage.Id, targetPage.Id, StringComparison.Ordinal);
                var actions = DeckButton.ActionSlots.Select(button.ActionFor).OfType<DeckAction>().ToArray();
                if (remote && (ActionPolicy.IsPrivilegedInfo(button) ||
                    actions.Any(a => ActionPolicy.IsPrivileged(a) && allowedRemote?.Invoke(a) != true)))
                    throw PrivilegedButton();

                foreach (var action in actions)
                {
                    if (action.Type.Equals("open_profile", StringComparison.OrdinalIgnoreCase) &&
                        (!action.Parameters.TryGetValue("profileId", out var folder) ||
                         folder == target.Id || !_cache.Any(p => p.Id == folder)))
                        throw new DeckEditException(409, "A pasta de destino do botão foi removida ou apontaria para o próprio perfil.");
                }
                if (!duplicate && !ReferenceEquals(source, target) && target.AllButtons().Any(b => b.Id == button.Id))
                    throw new DeckEditException(409, "O perfil de destino já tem um botão com esse ID.");

                var rows = target.UseCustomGrid ? Math.Clamp(target.Rows, 2, 6) : _layout.Rows;
                var columns = target.UseCustomGrid ? Math.Clamp(target.Columns, 2, 8) : _layout.Columns;
                if (request.Row < 0 || request.Column < 0 || request.Row > rows - button.RowSpan ||
                    request.Column > columns - button.ColumnSpan)
                    throw new DeckEditException(409, "O botão não cabe nessa posição.");
                if (targetPage.Buttons.Any(b =>
                    (duplicate || !sameProfileAndPage || b.Id != button.Id) &&
                    b.Row < request.Row + button.RowSpan && (long)b.Row + b.RowSpan > request.Row &&
                    b.Column < request.Column + button.ColumnSpan && (long)b.Column + b.ColumnSpan > request.Column))
                    throw new DeckEditException(409, "A área de destino está ocupada.");

                var next = Clone(_cache);
                var sourceEdit = next.Find(p => p.Id == source.Id)!;
                var targetEdit = next.Find(p => p.Id == target.Id)!;
                sourceEdit.EnsurePagesNormalized();
                targetEdit.EnsurePagesNormalized();
                var sourcePageEdit = sourceEdit.Pages!.Find(pg => pg.Id == sourcePage.Id)!;
                var targetPageEdit = targetEdit.Pages!.Find(pg => pg.Id == targetPage.Id)!;
                var buttonIndex = sourcePageEdit.Buttons.FindIndex(b => b.Id == button.Id);
                var edited = Clone(button);
                edited.Row = request.Row;
                edited.Column = request.Column;
                if (duplicate) edited.Id = Guid.NewGuid().ToString();
                if (!duplicate && sameProfileAndPage)
                    sourcePageEdit.Buttons[buttonIndex] = edited;
                else
                {
                    if (!duplicate) sourcePageEdit.Buttons.RemoveAt(buttonIndex);
                    targetPageEdit.Buttons.Add(edited);
                }
                sourceEdit.Buttons = sourceEdit.Pages![0].Buttons;
                targetEdit.Buttons = targetEdit.Pages![0].Buttons;
                if (!duplicate) sourceEdit.Revision = NewRevision();
                targetEdit.Revision = NewRevision();
                Commit(next);
            }
        }

        private static string NewRevision() => Guid.NewGuid().ToString("N");
        private static DeckEditException StaleRevision() =>
            new(409, "O Deck mudou em outra edição. Reveja os perfis e tente novamente.");
        private static DeckEditException PrivilegedButton() =>
            new(403, "Use o configurador do PC para editar este botão privilegiado.");

        private T Clone<T>(T value)
        {
            var cloned = JsonSerializer.Deserialize<T>(JsonSerializer.SerializeToUtf8Bytes(value, _jsonOptions), _jsonOptions)!;
            if (cloned is DeckProfile single)
            {
                single.EnsurePagesNormalized();
            }
            else if (cloned is List<DeckProfile> list)
            {
                foreach (var item in list)
                {
                    item?.EnsurePagesNormalized();
                }
            }
            return cloned;
        }

        // Um único arquivo é a unidade de commit. Uma escrita interrompida deixa o
        // snapshot anterior intacto, inclusive quando o movimento altera dois perfis.
        private void Commit(List<DeckProfile> next)
        {
            try
            {
                var temporary = _snapshotPath + ".tmp";
                using (var stream = new FileStream(temporary, FileMode.Create, FileAccess.Write, FileShare.None))
                {
                    JsonSerializer.Serialize(stream, next, _jsonOptions);
                    stream.Flush(flushToDisk: true);
                }
                File.Move(temporary, _snapshotPath, overwrite: true);
                PublishSnapshot(next);
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                _logger.LogError(ex, "Error committing deck profiles");
                throw new DeckEditException(500, "Não foi possível salvar os perfis no PC.");
            }
        }

        private void LoadProfiles()
        {
            if (File.Exists(_snapshotPath))
            {
                _cache = JsonSerializer.Deserialize<List<DeckProfile>>(File.ReadAllText(_snapshotPath), _jsonOptions)
                    ?? throw new InvalidDataException("Invalid deck profile snapshot.");
            }
            else
            {
                // Migração na primeira escrita. Os arquivos antigos continuam legíveis.
                foreach (var file in Directory.GetFiles(_profilesDirectory, "*.json"))
                {
                    try
                    {
                        var profile = JsonSerializer.Deserialize<DeckProfile>(File.ReadAllText(file), _jsonOptions);
                        if (profile != null) _cache.Add(profile);
                    }
                    catch (Exception ex) when (ex is IOException or JsonException or UnauthorizedAccessException)
                    {
                        _logger.LogError(ex, "Error loading profile file {File}", file);
                    }
                }
            }
            // Revisões emitidas por este processo não se confundem com backups ou outro PC.
            foreach (var profile in _cache)
            {
                profile.EnsurePagesNormalized();
                profile.Revision = NewRevision();
            }
            PublishSnapshot(_cache);
        }

        private sealed class ProfileSnapshot
        {
            public static readonly ProfileSnapshot Empty = new(
                null,
                Array.Empty<DeckProfile>(),
                new Dictionary<string, DeckProfile>(StringComparer.Ordinal),
                new Dictionary<(string ProfileId, string ButtonId), DeckButton>());

            public List<DeckProfile>? Source { get; }
            public IReadOnlyList<DeckProfile> Profiles { get; }
            public Dictionary<string, DeckProfile> ProfilesById { get; }
            public Dictionary<(string ProfileId, string ButtonId), DeckButton> ButtonsByKey { get; }

            private ProfileSnapshot(
                List<DeckProfile>? source,
                IReadOnlyList<DeckProfile> profiles,
                Dictionary<string, DeckProfile> profilesById,
                Dictionary<(string ProfileId, string ButtonId), DeckButton> buttonsByKey)
            {
                Source = source;
                Profiles = profiles;
                ProfilesById = profilesById;
                ButtonsByKey = buttonsByKey;
            }

            public static ProfileSnapshot Build(List<DeckProfile> source)
            {
                var profiles = Array.AsReadOnly(source.ToArray());
                var profilesById = new Dictionary<string, DeckProfile>(source.Count, StringComparer.Ordinal);
                var buttonCount = 0;
                foreach (var profile in source)
                {
                    if (profile != null) buttonCount += profile.AllButtons().Count();
                }
                var buttonsByKey = new Dictionary<(string ProfileId, string ButtonId), DeckButton>(buttonCount);

                foreach (var profile in source)
                {
                    if (profile == null || string.IsNullOrEmpty(profile.Id)) continue;
                    profilesById.TryAdd(profile.Id, profile);
                    foreach (var button in profile.AllButtons())
                    {
                        if (button == null || string.IsNullOrEmpty(button.Id)) continue;
                        buttonsByKey.TryAdd((profile.Id, button.Id), button);
                    }
                }

                return new ProfileSnapshot(source, profiles, profilesById, buttonsByKey);
            }
        }
    }

    internal sealed class DeckEditException(int status, string message) : Exception(message)
    {
        public int Status { get; } = status;
    }
}

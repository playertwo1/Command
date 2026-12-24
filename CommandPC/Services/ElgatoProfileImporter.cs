using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text;
using System.Text.Json;
using Command.Models;

namespace Command.Services
{
    /// <summary>
    /// Converte arquivos .streamDeckProfile (ZIP da Elgato) em perfis do Command,
    /// preservando grade, rótulos, pastas, ícones personalizados e ações suportadas.
    /// </summary>
    public static class ElgatoProfileImporter
    {
        private const int MaxIconBytes = 2 * 1024 * 1024;
        private const int MaxManifestBytes = 8 * 1024 * 1024;

        /// <summary>Detecta se o ZIP tem estrutura de perfil Elgato (.sdProfile).</summary>
        public static bool IsElgatoArchive(ZipArchive zip)
        {
            foreach (var entry in zip.Entries)
            {
                var normalized = NormalizeEntryPath(entry.FullName);
                if (normalized == null) continue;
                if (normalized.EndsWith(".sdProfile/manifest.json", StringComparison.OrdinalIgnoreCase) ||
                    normalized.Contains(".sdProfile/", StringComparison.OrdinalIgnoreCase))
                {
                    return true;
                }
            }
            return false;
        }

        /// <summary>
        /// Valida o caminho de uma entrada de ZIP contra path traversal (.., caminhos absolutos, drive letters).
        /// Retorna o caminho normalizado com '/' ou null se for inseguro.
        /// </summary>
        public static string? NormalizeEntryPath(string? fullName)
        {
            if (string.IsNullOrWhiteSpace(fullName)) return null;
            var path = fullName.Replace('\\', '/');
            if (path.StartsWith('/') || path.Contains(':')) return null;

            var segments = path.Split('/', StringSplitOptions.RemoveEmptyEntries);
            foreach (var seg in segments)
            {
                if (seg == ".." || seg == ".") return null;
            }
            return string.Join('/', segments);
        }

        public static BackupReadResult Read(ZipArchive zip)
        {
            var safeEntries = new Dictionary<string, ZipArchiveEntry>(StringComparer.OrdinalIgnoreCase);
            foreach (var entry in zip.Entries)
            {
                var normalized = NormalizeEntryPath(entry.FullName);
                if (normalized == null)
                    throw new InvalidDataException("Arquivo de perfil contém caminhos inválidos.");
                if (!entry.FullName.EndsWith('/') && !entry.FullName.EndsWith('\\'))
                    safeEntries[normalized] = entry;
            }

            var rootManifests = safeEntries
                .Where(kv => kv.Key.EndsWith(".sdProfile/manifest.json", StringComparison.OrdinalIgnoreCase))
                .OrderBy(kv => kv.Key.Length)
                .ToList();

            if (rootManifests.Count == 0)
                throw new InvalidDataException("Não é um perfil válido da Elgato (falta o manifest.json).");

            var result = new BackupReadResult { Format = "elgato" };

            foreach (var (manifestPath, manifestEntry) in rootManifests)
            {
                var rootPrefix = manifestPath[..^"manifest.json".Length]; // ends with ".sdProfile/"
                JsonDocument? rootDoc;
                try
                {
                    rootDoc = ReadJson(manifestEntry);
                }
#pragma warning disable CA1031 // Skip malformed root manifest while recording skipped item
                catch (Exception ex)
                {
                    Lib.Log.Debug(ex, "Elgato: manifest raiz malformado em {Prefix}", rootPrefix);
                    result.SkippedActions.Add(new SkippedImportItem
                    {
                        ProfileName = rootPrefix.TrimEnd('/'),
                        ButtonLabel = "",
                        ActionType = "manifest",
                        Reason = "malformed_manifest",
                    });
                    continue;
                }
#pragma warning restore CA1031

                if (rootDoc == null) continue;
                using (rootDoc)
                {
                    ImportSdProfile(rootDoc.RootElement, rootPrefix, safeEntries, result);
                }
            }

            return result;
        }

        private static void ImportSdProfile(
            JsonElement root,
            string rootPrefix,
            Dictionary<string, ZipArchiveEntry> entries,
            BackupReadResult result)
        {
            var profileName = GetString(root, "Name");
            if (string.IsNullOrWhiteSpace(profileName))
                profileName = "Perfil Elgato";

            // Mapa de pageUuid (ou sub-perfil) -> ID do DeckProfile gerado no Command.
            var pageIdMap = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            var orderedPageUuids = new List<string>();

            if (root.TryGetProperty("Pages", out var pagesObj) && pagesObj.ValueKind == JsonValueKind.Object)
            {
                var defaultPage = GetString(pagesObj, "Default") ?? GetString(pagesObj, "Current");
                if (!string.IsNullOrWhiteSpace(defaultPage))
                    orderedPageUuids.Add(defaultPage);

                if (pagesObj.TryGetProperty("Pages", out var pagesArr) && pagesArr.ValueKind == JsonValueKind.Array)
                {
                    foreach (var p in pagesArr.EnumerateArray())
                    {
                        var uuid = p.ValueKind == JsonValueKind.String ? p.GetString() : null;
                        if (!string.IsNullOrWhiteSpace(uuid) &&
                            !orderedPageUuids.Contains(uuid, StringComparer.OrdinalIgnoreCase))
                        {
                            orderedPageUuids.Add(uuid);
                        }
                    }
                }
            }

            // Descobre também quaisquer subpastas em Profiles/<uuid>/manifest.json (ex.: pastas filhas).
            var profilesSubPrefix = rootPrefix + "Profiles/";
            foreach (var key in entries.Keys)
            {
                if (!key.StartsWith(profilesSubPrefix, StringComparison.OrdinalIgnoreCase)) continue;
                if (!key.EndsWith("/manifest.json", StringComparison.OrdinalIgnoreCase)) continue;
                var rest = key[profilesSubPrefix.Length..^"/manifest.json".Length];
                if (!string.IsNullOrWhiteSpace(rest) && !rest.Contains('/') &&
                    !orderedPageUuids.Contains(rest, StringComparer.OrdinalIgnoreCase))
                {
                    orderedPageUuids.Add(rest);
                }
            }

            if (orderedPageUuids.Count == 0)
            {
                // Formato v1: Actions diretamente no manifest.json raiz.
                var v1Profile = new DeckProfile
                {
                    Id = Guid.NewGuid().ToString(),
                    Name = profileName,
                };
                if (TryGetActionsObject(root, out var v1Actions))
                {
                    ParseActionsIntoProfile(v1Actions, v1Profile, rootPrefix, pageIdMap, entries, result);
                }
                result.Profiles.Add(v1Profile);
                return;
            }

            foreach (var pageUuid in orderedPageUuids)
            {
                pageIdMap[pageUuid] = Guid.NewGuid().ToString();
            }

            for (var i = 0; i < orderedPageUuids.Count; i++)
            {
                var pageUuid = orderedPageUuids[i];
                var pageDir = $"{profilesSubPrefix}{pageUuid}/";
                var pageManifestPath = pageDir + "manifest.json";
                if (!entries.TryGetValue(pageManifestPath, out var pageEntry))
                    continue;

                JsonDocument? pageDoc;
                try
                {
                    pageDoc = ReadJson(pageEntry);
                }
#pragma warning disable CA1031 // Skip malformed page manifest while recording skipped item
                catch (Exception ex)
                {
                    Lib.Log.Debug(ex, "Elgato: manifest de pagina malformado ({ProfileName}/{PageUuid})", profileName, pageUuid);
                    result.SkippedActions.Add(new SkippedImportItem
                    {
                        ProfileName = profileName,
                        ButtonLabel = pageUuid,
                        ActionType = "page_manifest",
                        Reason = "malformed_manifest",
                    });
                    continue;
                }
#pragma warning restore CA1031

                if (pageDoc == null) continue;
                using (pageDoc)
                {
                    var pageName = i == 0
                        ? profileName
                        : $"{profileName} ({i + 1})";

                    var deckProfile = new DeckProfile
                    {
                        Id = pageIdMap[pageUuid],
                        Name = pageName,
                    };

                    if (TryGetActionsObject(pageDoc.RootElement, out var actionsObj))
                    {
                        ParseActionsIntoProfile(actionsObj, deckProfile, pageDir, pageIdMap, entries, result, rootPrefix);
                    }

                    result.Profiles.Add(deckProfile);
                }
            }
        }

        private static bool TryGetActionsObject(JsonElement container, out JsonElement actionsObj)
        {
            if (container.TryGetProperty("Controllers", out var controllers) && controllers.ValueKind == JsonValueKind.Array)
            {
                JsonElement? fallback = null;
                foreach (var ctrl in controllers.EnumerateArray())
                {
                    if (ctrl.ValueKind != JsonValueKind.Object) continue;
                    if (!ctrl.TryGetProperty("Actions", out var acts) || acts.ValueKind != JsonValueKind.Object) continue;
                    var type = GetString(ctrl, "Type");
                    if (string.Equals(type, "Keypad", StringComparison.OrdinalIgnoreCase))
                    {
                        actionsObj = acts;
                        return true;
                    }
                    fallback ??= acts;
                }
                if (fallback.HasValue)
                {
                    actionsObj = fallback.Value;
                    return true;
                }
            }

            if (container.TryGetProperty("Actions", out var direct) && direct.ValueKind == JsonValueKind.Object)
            {
                actionsObj = direct;
                return true;
            }

            actionsObj = default;
            return false;
        }

        private static void ParseActionsIntoProfile(
            JsonElement actionsObj,
            DeckProfile profile,
            string pageDir,
            Dictionary<string, string> pageIdMap,
            Dictionary<string, ZipArchiveEntry> entries,
            BackupReadResult result,
            string? rootPrefix = null)
        {
            var maxRow = 2;
            var maxCol = 4;

            foreach (var prop in actionsObj.EnumerateObject())
            {
                if (!TryParseCoordinates(prop.Name, out var col, out var row))
                    continue;
                if (prop.Value.ValueKind != JsonValueKind.Object)
                    continue;

                var item = prop.Value;
                var uuid = GetString(item, "UUID") ?? GetString(item, "ActionID") ?? "";
                var stateInfo = ExtractStateInfo(item);
                var label = !string.IsNullOrWhiteSpace(stateInfo.Title)
                    ? stateInfo.Title
                    : (GetString(item, "Name") ?? "");

                var converted = ConvertAction(item, uuid, profile.Name, label, pageIdMap, result);
                if (converted == null)
                {
                    result.SkippedActions.Add(new SkippedImportItem
                    {
                        ProfileName = profile.Name,
                        ButtonLabel = label,
                        ActionType = string.IsNullOrWhiteSpace(uuid) ? "unknown" : uuid,
                        Reason = "unsupported_elgato_action",
                    });
                    continue;
                }

                // Se for pasta (openchild), atualiza o nome do perfil filho para o rótulo do botão.
                if (converted.Type == "open_profile" &&
                    converted.Parameters.TryGetValue("profileId", out var childId) &&
                    !string.IsNullOrWhiteSpace(label))
                {
                    var existingChild = result.Profiles.FirstOrDefault(p => p.Id == childId);
                    if (existingChild != null) existingChild.Name = label;
                }

                var iconBase64 = LoadIconBase64(stateInfo.ImagePath, pageDir, rootPrefix, entries);

                var button = new DeckButton
                {
                    Id = Guid.NewGuid().ToString(),
                    Row = row,
                    Column = col,
                    Label = label,
                    HideLabel = stateInfo.HideLabel,
                    IconBase64 = iconBase64,
                    IconName = iconBase64 == null ? DefaultIconForAction(converted) : null,
                    Action = converted,
                };

                profile.Buttons.Add(button);
                result.ConvertedButtons++;
                if (row > maxRow) maxRow = row;
                if (col > maxCol) maxCol = col;
            }

            profile.Rows = Math.Clamp(maxRow + 1, 2, 6);
            profile.Columns = Math.Clamp(maxCol + 1, 2, 8);
        }

        private static DeckAction? ConvertAction(
            JsonElement item,
            string uuid,
            string profileName,
            string buttonLabel,
            Dictionary<string, string> pageIdMap,
            BackupReadResult result)
        {
            var settings = item.TryGetProperty("Settings", out var s) && s.ValueKind == JsonValueKind.Object
                ? s
                : default;

            switch (uuid.ToLowerInvariant())
            {
                case "com.elgato.streamdeck.system.multimedia":
                    return ConvertMultimedia(settings);

                case "com.elgato.streamdeck.system.website":
                    {
                        var url = GetString(settings, "path")?.Trim();
                        if (string.IsNullOrWhiteSpace(url)) return null;
                        return new DeckAction
                        {
                            Type = "launch_app",
                            Parameters = new Dictionary<string, string> { ["path"] = url },
                        };
                    }

                case "com.elgato.streamdeck.system.open":
                    {
                        var path = GetString(settings, "path")?.Trim().Trim('"');
                        if (string.IsNullOrWhiteSpace(path)) return null;
                        return new DeckAction
                        {
                            Type = "launch_app",
                            Parameters = new Dictionary<string, string> { ["path"] = path },
                        };
                    }

                case "com.elgato.streamdeck.system.hotkey":
                    return ConvertHotkey(settings);

                case "com.elgato.streamdeck.profile.openchild":
                    {
                        var childUuid = GetString(settings, "ProfileUUID");
                        if (string.IsNullOrWhiteSpace(childUuid)) return null;
                        if (!pageIdMap.TryGetValue(childUuid, out var targetId))
                        {
                            targetId = Guid.NewGuid().ToString();
                            pageIdMap[childUuid] = targetId;
                        }
                        return new DeckAction
                        {
                            Type = "open_profile",
                            Parameters = new Dictionary<string, string> { ["profileId"] = targetId },
                        };
                    }

                case "com.elgato.streamdeck.profile.backtoparent":
                    return new DeckAction { Type = "back" };

                case "com.elgato.streamdeck.system.multiaction":
                    return ConvertMultiAction(item, profileName, buttonLabel, pageIdMap, result);

                default:
                    return null;
            }
        }

        private static DeckAction? ConvertMultimedia(JsonElement settings)
        {
            if (settings.ValueKind != JsonValueKind.Object || !settings.TryGetProperty("Action", out var actEl))
                return null;

            int code;
            if (actEl.ValueKind == JsonValueKind.Number && actEl.TryGetInt32(out var n))
                code = n;
            else if (actEl.ValueKind == JsonValueKind.String && int.TryParse(actEl.GetString(), out var parsed))
                code = parsed;
            else
                return null;

            return code switch
            {
                0 => new DeckAction { Type = "media", Parameters = new() { ["command"] = "playpause" } },
                1 => new DeckAction { Type = "media", Parameters = new() { ["command"] = "stop" } },
                2 => new DeckAction { Type = "media", Parameters = new() { ["command"] = "previous" } },
                3 => new DeckAction { Type = "media", Parameters = new() { ["command"] = "next" } },
                4 => new DeckAction { Type = "mixer", Parameters = new() { ["deviceId"] = "default", ["deviceKind"] = "output", ["operation"] = "toggleMute" } },
                5 => new DeckAction { Type = "mixer", Parameters = new() { ["deviceId"] = "default", ["deviceKind"] = "output", ["operation"] = "volumeDown", ["step"] = "5" } },
                6 => new DeckAction { Type = "mixer", Parameters = new() { ["deviceId"] = "default", ["deviceKind"] = "output", ["operation"] = "volumeUp", ["step"] = "5" } },
                _ => null,
            };
        }

        private static DeckAction? ConvertHotkey(JsonElement settings)
        {
            if (settings.ValueKind != JsonValueKind.Object ||
                !settings.TryGetProperty("Hotkeys", out var hotkeys) ||
                hotkeys.ValueKind != JsonValueKind.Array)
            {
                return null;
            }

            foreach (var hk in hotkeys.EnumerateArray())
            {
                if (hk.ValueKind != JsonValueKind.Object) continue;

                var mods = GetInt(hk, "KeyModifiers") ?? 0;
                var vkey = GetInt(hk, "VKeyCode") ?? GetInt(hk, "NativeCode") ?? -1;
                var keyName = MapVirtualKey(vkey);
                if (string.IsNullOrEmpty(keyName)) continue;

                var parts = new List<string>();
                if ((mods & 2) != 0) parts.Add("Ctrl");
                if ((mods & 4) != 0) parts.Add("Alt");
                if ((mods & 1) != 0) parts.Add("Shift");
                if ((mods & 8) != 0) parts.Add("Win");
                parts.Add(keyName);

                var formatted = string.Join('+', parts);
                return new DeckAction
                {
                    Type = "hotkey",
                    Parameters = new Dictionary<string, string> { ["keys"] = formatted },
                };
            }

            return null;
        }

        private static DeckAction? ConvertMultiAction(
            JsonElement item,
            string profileName,
            string buttonLabel,
            Dictionary<string, string> pageIdMap,
            BackupReadResult result)
        {
            if (!item.TryGetProperty("Actions", out var outer) || outer.ValueKind != JsonValueKind.Array)
                return null;

            var steps = new List<MultiStep>();
            var pendingDelayMs = 0;

            IEnumerable<JsonElement> FlattenChildren(JsonElement arr)
            {
                foreach (var el in arr.EnumerateArray())
                {
                    if (el.ValueKind == JsonValueKind.Object &&
                        el.TryGetProperty("Actions", out var inner) &&
                        inner.ValueKind == JsonValueKind.Array)
                    {
                        foreach (var sub in inner.EnumerateArray())
                            yield return sub;
                    }
                    else if (el.ValueKind == JsonValueKind.Object)
                    {
                        yield return el;
                    }
                }
            }

            foreach (var child in FlattenChildren(outer))
            {
                var childUuid = GetString(child, "UUID") ?? GetString(child, "ActionID") ?? "";
                if (string.Equals(childUuid, "com.elgato.streamdeck.system.delay", StringComparison.OrdinalIgnoreCase))
                {
                    if (child.TryGetProperty("Settings", out var ds) && ds.ValueKind == JsonValueKind.Object)
                    {
                        var ms = GetInt(ds, "duration") ?? 0;
                        if (ms > 0) pendingDelayMs += ms;
                    }
                    continue;
                }

                var subAction = ConvertAction(child, childUuid, profileName, buttonLabel, pageIdMap, result);
                if (subAction == null || string.Equals(subAction.Type, "multi", StringComparison.OrdinalIgnoreCase))
                {
                    result.SkippedActions.Add(new SkippedImportItem
                    {
                        ProfileName = profileName,
                        ButtonLabel = buttonLabel,
                        ActionType = string.IsNullOrWhiteSpace(childUuid) ? "unknown" : childUuid,
                        Reason = "unsupported_elgato_multi_step",
                    });
                    continue;
                }

                steps.Add(new MultiStep
                {
                    Type = subAction.Type,
                    Parameters = subAction.Parameters,
                    DelayMs = pendingDelayMs,
                });
                pendingDelayMs = 0;
            }

            if (steps.Count == 0) return null;

            return new DeckAction
            {
                Type = "multi",
                Parameters = new Dictionary<string, string>
                {
                    ["steps"] = JsonSerializer.Serialize(steps, new JsonSerializerOptions
                    {
                        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
                    }),
                },
            };
        }

        private static string? MapVirtualKey(int vk)
        {
            if (vk < 0) return null;
            if (vk >= 0x41 && vk <= 0x5A) return ((char)vk).ToString(); // A-Z
            if (vk >= 0x30 && vk <= 0x39) return ((char)vk).ToString(); // 0-9
            if (vk >= 0x70 && vk <= 0x7B) return $"F{vk - 0x70 + 1}";   // F1-F12

            return vk switch
            {
                0x08 => "Backspace",
                0x09 => "Tab",
                0x0D => "Enter",
                0x1B => "Esc",
                0x20 => "Space",
                0x21 => "PageUp",
                0x22 => "PageDown",
                0x23 => "End",
                0x24 => "Home",
                0x25 => "Left",
                0x26 => "Up",
                0x27 => "Right",
                0x28 => "Down",
                0x2C => "PrtSc",
                0x2D => "Insert",
                0x2E => "Delete",
                0xAD => "VOLUME_MUTE",
                0xAE => "VOLUME_DOWN",
                0xAF => "VOLUME_UP",
                0xB0 => "MEDIA_NEXT",
                0xB1 => "MEDIA_PREV",
                0xB2 => "MEDIA_STOP",
                0xB3 => "MEDIA_PLAY_PAUSE",
                0xBA => ";",
                0xBB => "=",
                0xBC => ",",
                0xBD => "-",
                0xBE => ".",
                0xBF => "/",
                0xDB => "[",
                0xDC => "\\",
                0xDD => "]",
                _ => null,
            };
        }

        private static (string Title, bool HideLabel, string? ImagePath) ExtractStateInfo(JsonElement item)
        {
            if (!item.TryGetProperty("States", out var states) || states.ValueKind != JsonValueKind.Array)
                return ("", false, null);

            foreach (var state in states.EnumerateArray())
            {
                if (state.ValueKind != JsonValueKind.Object) continue;
                var title = GetString(state, "Title") ?? "";
                var showTitle = !state.TryGetProperty("ShowTitle", out var st) || st.ValueKind != JsonValueKind.False;
                var image = GetString(state, "Image");
                return (title, !showTitle, string.IsNullOrWhiteSpace(image) ? null : image);
            }
            return ("", false, null);
        }

        private static string? LoadIconBase64(
            string? imagePath,
            string pageDir,
            string? rootPrefix,
            Dictionary<string, ZipArchiveEntry> entries)
        {
            if (string.IsNullOrWhiteSpace(imagePath)) return null;
            var cleanRelative = NormalizeEntryPath(imagePath);
            if (cleanRelative == null) return null;

            var candidates = new List<string>
            {
                pageDir + cleanRelative,
                pageDir + "Images/" + cleanRelative,
            };
            if (!string.IsNullOrEmpty(rootPrefix))
            {
                candidates.Add(rootPrefix + cleanRelative);
                candidates.Add(rootPrefix + "Images/" + cleanRelative);
            }

            foreach (var candidate in candidates)
            {
                if (!entries.TryGetValue(candidate, out var entry)) continue;
                if (entry.Length <= 0 || entry.Length > MaxIconBytes) return null;
                using var s = entry.Open();
                using var ms = new MemoryStream();
                CopyBounded(s, ms, MaxIconBytes);
                return Convert.ToBase64String(ms.ToArray());
            }

            return null;
        }

        private static string DefaultIconForAction(DeckAction action) => action.Type.ToLowerInvariant() switch
        {
            "media" => "play",
            "mixer" => "volume_up",
            "hotkey" => "keyboard",
            "launch_app" => "launch",
            "open_profile" => "folder",
            "back" => "arrow_back",
            "multi" => "playlist_play",
            _ => "extension",
        };

        private static bool TryParseCoordinates(string key, out int col, out int row)
        {
            col = 0;
            row = 0;
            var parts = key.Split(',');
            if (parts.Length != 2) return false;
            return int.TryParse(parts[0].Trim(), out col) &&
                   int.TryParse(parts[1].Trim(), out row) &&
                   col >= 0 && row >= 0;
        }

        private static JsonDocument? ReadJson(ZipArchiveEntry entry)
        {
            if (entry.Length > MaxManifestBytes)
                throw new InvalidDataException("Manifesto muito grande.");
            using var s = entry.Open();
            using var ms = new MemoryStream();
            CopyBounded(s, ms, MaxManifestBytes);
            ms.Position = 0;
            return JsonDocument.Parse(ms);
        }

        private static void CopyBounded(Stream source, MemoryStream dest, int maxBytes)
        {
            var buffer = new byte[8192];
            var total = 0;
            int read;
            while ((read = source.Read(buffer, 0, buffer.Length)) > 0)
            {
                total += read;
                if (total > maxBytes)
                    throw new InvalidDataException("Entrada do arquivo excede o tamanho permitido.");
                dest.Write(buffer, 0, read);
            }
        }

        private static string? GetString(JsonElement obj, string name)
        {
            if (obj.ValueKind != JsonValueKind.Object) return null;
            if (!obj.TryGetProperty(name, out var prop)) return null;
            return prop.ValueKind == JsonValueKind.String ? prop.GetString() : null;
        }

        private static int? GetInt(JsonElement obj, string name)
        {
            if (obj.ValueKind != JsonValueKind.Object) return null;
            if (!obj.TryGetProperty(name, out var prop)) return null;
            if (prop.ValueKind == JsonValueKind.Number && prop.TryGetInt32(out var val)) return val;
            if (prop.ValueKind == JsonValueKind.String && int.TryParse(prop.GetString(), out var parsed)) return parsed;
            return null;
        }
    }
}

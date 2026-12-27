using System;
using System.Collections.Generic;

namespace Command.Models
{
    /// <summary>Metadados persistidos de um pacote de ícones instalado no host (pack.json).</summary>
    public sealed class IconPackManifest
    {
        public string Id { get; set; } = string.Empty;
        public string Name { get; set; } = string.Empty;
        public string? Author { get; set; }
        public string? Version { get; set; }
        public string? Description { get; set; }

        /// <summary>"elgato", "zip" ou "personal".</summary>
        public string SourceFormat { get; set; } = "zip";

        public DateTime ImportedAtUtc { get; set; } = DateTime.UtcNow;
        public List<IconPackEntry> Icons { get; set; } = new();
    }

    /// <summary>Entrada individual de ícone armazenada dentro de um pacote.</summary>
    public sealed class IconPackEntry
    {
        public string Id { get; set; } = string.Empty;
        public string Name { get; set; } = string.Empty;
        public string FileName { get; set; } = string.Empty;
        public string ContentType { get; set; } = "image/png";
        public List<string> Tags { get; set; } = new();
        public long SizeBytes { get; set; }
    }

    public sealed class IconPackSummaryDto
    {
        public string Id { get; set; } = string.Empty;
        public string Name { get; set; } = string.Empty;
        public string? Author { get; set; }
        public string? Version { get; set; }
        public string? Description { get; set; }
        public string SourceFormat { get; set; } = "zip";
        public DateTime ImportedAtUtc { get; set; }
        public int IconCount { get; set; }
        public bool IsPersonal { get; set; }
    }

    public sealed class IconPackIconDto
    {
        public string PackId { get; set; } = string.Empty;
        public string PackName { get; set; } = string.Empty;
        public string IconId { get; set; } = string.Empty;
        public string Name { get; set; } = string.Empty;
        public string ContentType { get; set; } = "image/png";
        public List<string> Tags { get; set; } = new();
        public long SizeBytes { get; set; }
        public string AssetUrl { get; set; } = string.Empty;
    }

    public sealed class IconPackDetailDto
    {
        public string Id { get; set; } = string.Empty;
        public string Name { get; set; } = string.Empty;
        public string? Author { get; set; }
        public string? Version { get; set; }
        public string? Description { get; set; }
        public string SourceFormat { get; set; } = "zip";
        public DateTime ImportedAtUtc { get; set; }
        public int IconCount { get; set; }
        public bool IsPersonal { get; set; }
        public List<IconPackIconDto> Icons { get; set; } = new();
    }

    public sealed class IconPackSearchResponse
    {
        public string Query { get; set; } = string.Empty;
        public string? PackId { get; set; }
        public int Total { get; set; }
        public List<IconPackIconDto> Items { get; set; } = new();
    }
}

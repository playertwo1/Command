using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;

namespace Command.Services
{
    public sealed record MigrationPreviewItem(
        string RelativePath,
        string Decision,
        string Reason);

    public sealed record MigrationPreviewReport(
        string SourceRoot,
        bool DuplicateExecutorDetected,
        IReadOnlyList<MigrationPreviewItem> Items);

    public sealed record MigrationApplyResult(
        bool Applied,
        string? BackupDirectory,
        int CopiedFiles,
        int SkippedFiles,
        string StatusCode);

    /// <summary>
    /// Planejador seguro de migração opcional do Notebook Bot (U9).
    /// Opera em modo dry-run por padrão, exclui credenciais/dados do Telegram,
    /// cria backup verificável antes de importar e suporta rollback completo.
    /// </summary>
    public sealed class NotebookBotMigrationPlanner
    {
        private static readonly string[] ExcludedTokens =
        {
            "telegram", "bot_token", "chat_id", "dpapi", "secret", "credential"
        };

        private static readonly string[] AllowedExtensions =
        {
            ".json", ".csv"
        };

        public MigrationPreviewReport BuildPreview(string sourceRoot, bool isLegacyProcessRunning = false)
        {
            if (string.IsNullOrWhiteSpace(sourceRoot) || !Directory.Exists(sourceRoot))
            {
                return new MigrationPreviewReport(sourceRoot, isLegacyProcessRunning, Array.Empty<MigrationPreviewItem>());
            }

            var items = new List<MigrationPreviewItem>();
            foreach (var fullPath in Directory.EnumerateFiles(sourceRoot, "*", SearchOption.AllDirectories))
            {
                var rel = Path.GetRelativePath(sourceRoot, fullPath);
                var lower = rel.ToLowerInvariant();
                if (ExcludedTokens.Any(tok => lower.Contains(tok, StringComparison.Ordinal)))
                {
                    items.Add(new MigrationPreviewItem(rel, "SKIP", "SKIPPED_TELEGRAM_OR_SECRET"));
                    continue;
                }

                var ext = Path.GetExtension(lower);
                if (!AllowedExtensions.Contains(ext, StringComparer.Ordinal))
                {
                    items.Add(new MigrationPreviewItem(rel, "SKIP", "UNSUPPORTED_EXTENSION"));
                    continue;
                }

                items.Add(new MigrationPreviewItem(rel, "IMPORT", "COMPATIBLE_DATA"));
            }

            return new MigrationPreviewReport(sourceRoot, isLegacyProcessRunning, items);
        }

        public MigrationApplyResult ApplyWithBackup(
            string sourceRoot,
            string targetRoot,
            string backupRoot,
            bool isLegacyProcessRunning = false)
        {
            if (isLegacyProcessRunning)
            {
                return new MigrationApplyResult(false, null, 0, 0, "DUPLICATE_EXECUTOR_DETECTED");
            }

            var preview = BuildPreview(sourceRoot, isLegacyProcessRunning: false);
            var backupDir = Path.Combine(backupRoot, $"backup-{DateTimeOffset.UtcNow:yyyyMMddHHmmssfff}");
            Directory.CreateDirectory(backupDir);
            Directory.CreateDirectory(targetRoot);

            if (Directory.Exists(targetRoot))
            {
                foreach (var existing in Directory.EnumerateFiles(targetRoot, "*", SearchOption.AllDirectories))
                {
                    var rel = Path.GetRelativePath(targetRoot, existing);
                    var dest = Path.Combine(backupDir, rel);
                    Directory.CreateDirectory(Path.GetDirectoryName(dest)!);
                    File.Copy(existing, dest, overwrite: true);
                }
            }

            var copied = 0;
            var skipped = 0;
            foreach (var item in preview.Items)
            {
                if (item.Decision != "IMPORT")
                {
                    skipped++;
                    continue;
                }

                var src = Path.Combine(sourceRoot, item.RelativePath);
                var dst = Path.Combine(targetRoot, item.RelativePath);
                Directory.CreateDirectory(Path.GetDirectoryName(dst)!);
                File.Copy(src, dst, overwrite: true);
                copied++;
            }

            return new MigrationApplyResult(true, backupDir, copied, skipped, "IMPORTED_WITH_BACKUP");
        }

        public static bool RollbackFromBackup(string backupDir, string targetRoot)
        {
            if (string.IsNullOrWhiteSpace(backupDir) || !Directory.Exists(backupDir))
                return false;

            if (Directory.Exists(targetRoot))
            {
                foreach (var f in Directory.EnumerateFiles(targetRoot, "*", SearchOption.AllDirectories))
                {
                    File.Delete(f);
                }
            }

            Directory.CreateDirectory(targetRoot);
            foreach (var backupFile in Directory.EnumerateFiles(backupDir, "*", SearchOption.AllDirectories))
            {
                var rel = Path.GetRelativePath(backupDir, backupFile);
                var dst = Path.Combine(targetRoot, rel);
                Directory.CreateDirectory(Path.GetDirectoryName(dst)!);
                File.Copy(backupFile, dst, overwrite: true);
            }
            return true;
        }
    }
}

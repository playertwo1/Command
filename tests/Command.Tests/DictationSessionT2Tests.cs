using System;
using System.Collections.Generic;
using Command.Models;
using Command.Services;
using Xunit;

namespace Command.Tests
{
    public sealed class DictationSessionT2Tests
    {
        [Fact]
        public void AudioChunks_EnforceOrderLimitsAndDiscardOnCancel()
        {
            var service = new DictationSessionService(new DictationSessionLimits(MaxTotalBytes: 10));
            var session = service.StartSession("pc-1", "dev-1", AssistantInputMode.Dictation);

            var chunk0 = new byte[] { 1, 2, 3, 4 };
            Assert.True(service.AppendChunk(new(session.SessionId, "pc-1", 0, 4, false), chunk0).Ok);

            // Fora de ordem / duplicado
            var dup = service.AppendChunk(new(session.SessionId, "pc-1", 0, 4, false), chunk0);
            Assert.False(dup.Ok);
            Assert.Equal("OUT_OF_ORDER_CHUNK", dup.ErrorCode);

            // Excede limite
            var big = new byte[8];
            var over = service.AppendChunk(new(session.SessionId, "pc-1", 1, 8, false), big);
            Assert.False(over.Ok);
            Assert.Equal("AUDIO_LIMIT_EXCEEDED", over.ErrorCode);

            // Cancelamento descarta buffers e bloqueia chunks tardios
            Assert.True(service.CancelSession(session.SessionId).Ok);
            Assert.Equal(0, session.BufferedChunkCount);
            Assert.False(service.AppendChunk(new(session.SessionId, "pc-1", 1, 2, true), new byte[] { 9, 9 }).Ok);
        }

        [Fact]
        public void Commit_BlocksFocusChangeProtectedFieldAndTaskMode()
        {
            var service = new DictationSessionService();

            var dictation = service.StartSession("pc-1", "dev-1", AssistantInputMode.Dictation);
            service.AppendChunk(new(dictation.SessionId, "pc-1", 0, 2, true), new byte[] { 1, 2 });
            service.SetReviewFocusToken(dictation.SessionId, "notepad-hwnd-1");

            var changed = service.ValidateCommit(dictation.SessionId, "terminal-hwnd-2", "oi");
            Assert.False(changed.Ok);
            Assert.Equal("FOCUS_CHANGED", changed.ErrorCode);

            var protectedField = service.ValidateCommit(dictation.SessionId, "notepad-hwnd-1", "senha", isProtectedField: true);
            Assert.False(protectedField.Ok);
            Assert.Equal("PROTECTED_FIELD_BLOCKED", protectedField.ErrorCode);

            var ok = service.ValidateCommit(dictation.SessionId, "notepad-hwnd-1", "desligue o computador");
            Assert.True(ok.Ok);
            Assert.Equal("desligue o computador", ok.Text);
            Assert.Equal(0, dictation.BufferedChunkCount);

            // Modo Task nunca pode usar commit literal de ditado
            var taskSession = service.StartSession("pc-1", "dev-1", AssistantInputMode.Task);
            var blocked = service.ValidateCommit(taskSession.SessionId, "notepad-hwnd-1", "texto");
            Assert.False(blocked.Ok);
            Assert.Equal(CommandErrorCodes.DictationCommandBlocked, blocked.ErrorCode);
        }

        [Fact]
        public void VocabularyAndSnippets_ApplyDeterministically()
        {
            var dict = new Dictionary<string, string> { ["command pc"] = "CommandPC" };
            var snippets = new Dictionary<string, string> { ["minha assinatura"] = "Att., Rafael" };

            Assert.Equal("Att., Rafael", DictationSessionService.ApplyVocabularyAndSnippets("minha assinatura", dict, snippets));
            Assert.Equal("Abrir CommandPC agora", DictationSessionService.ApplyVocabularyAndSnippets("Abrir command pc agora", dict, snippets));
        }
    }
}

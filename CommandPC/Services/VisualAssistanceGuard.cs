using System;

namespace Command.Services
{
    public sealed record VisualSceneToken(
        string WindowHandle,
        long SceneGeneration,
        DateTimeOffset CapturedAtUtc);

    public sealed record VisualActionGateResult(
        bool Allowed,
        string ReasonCode);

    /// <summary>
    /// Guarda experimental de assistência visual (T4).
    /// Permanece DESABILITADA por padrão até homologação dedicada.
    /// Trata todo conteúdo da tela como dado não confiável (nenhuma instrução em tela concede autoridade).
    /// </summary>
    public sealed class VisualAssistanceGuard
    {
        public bool IsEnabled { get; }

        public VisualAssistanceGuard(bool isEnabled = false)
        {
            IsEnabled = isEnabled;
        }

        public VisualActionGateResult ValidateBeforeAction(
            VisualSceneToken capturedScene,
            string currentWindowHandle,
            long currentSceneGeneration,
            bool physicalInterruptionDetected,
            bool isSensitiveAction,
            bool localUserConfirmed)
        {
            if (!IsEnabled)
                return new(false, "EXPERIMENTAL_T4_DISABLED");

            if (physicalInterruptionDetected)
                return new(false, "PHYSICAL_INTERRUPTION_STOP");

            if (!string.Equals(capturedScene.WindowHandle, currentWindowHandle, StringComparison.Ordinal))
                return new(false, "WINDOW_FOCUS_CHANGED");

            if (capturedScene.SceneGeneration != currentSceneGeneration)
                return new(false, "STALE_SCENE_GENERATION");

            if (isSensitiveAction && !localUserConfirmed)
                return new(false, "LOCAL_CONFIRMATION_REQUIRED");

            return new(true, "ALLOWED");
        }
    }
}

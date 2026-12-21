namespace Command.Lib.Input
{
    public enum MouseButton
    {
        Left,
        Right,
        Middle
    }

    public enum MouseAction
    {
        Click,
        DoubleClick,
        Down,
        Up
    }

    public interface IRemoteInputInjector
    {
        void SendMouseMove(int dx, int dy);
        void SendMouseButton(MouseButton button, MouseAction action);
        void SendMouseClickAt(MouseButton button, MouseAction action, double normalizedX, double normalizedY);
        void SendMouseClickAt(MouseButton button, MouseAction action, double normalizedX, double normalizedY, string? displayId)
            => SendMouseClickAt(button, action, normalizedX, normalizedY);
        void SendMouseScroll(int deltaX, int deltaY);
        void SendKey(string normalizedSequence);
        void SendText(string text);
    }
}

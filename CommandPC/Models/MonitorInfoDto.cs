namespace Command.Models
{
    /// <summary>
    /// Geometria física de um monitor do Windows para seleção e mapeamento exato (U3.1 / U3.2).
    /// Suporta origens negativas (monitor secundário à esquerda/acima do primário).
    /// </summary>
    public sealed record MonitorInfoDto(
        int Index,
        string DeviceName,
        int X,
        int Y,
        int Width,
        int Height,
        bool IsPrimary,
        double ScaleFactor = 1.0)
    {
        public (int PixelX, int PixelY) MapNormalized(double nx, double ny)
        {
            var cx = Math.Clamp(nx, 0.0, 1.0);
            var cy = Math.Clamp(ny, 0.0, 1.0);
            var px = X + (int)Math.Round(cx * Math.Max(0, Width - 1));
            var py = Y + (int)Math.Round(cy * Math.Max(0, Height - 1));
            return (px, py);
        }
    }
}

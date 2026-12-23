using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Threading.Tasks;
using Command.Services;
using Xunit;

namespace Command.Tests
{
    public class MediaThumbnailCacheTests
    {
        private static byte[] CreateTestPngBytes(int width, int height)
        {
            using var bmp = new Bitmap(width, height);
            using (var g = Graphics.FromImage(bmp))
            {
                g.Clear(Color.CornflowerBlue);
            }

            using var ms = new MemoryStream();
            bmp.Save(ms, ImageFormat.Png);
            return ms.ToArray();
        }

        [Fact]
        public async Task GetOrFetchAsync_WhenIncludeThumbnailFalse_SkipsStreamRead()
        {
            var cache = new MediaThumbnailCache();
            var key = MediaThumbnailKey.Create("Spotify.exe", "Track 1", "Artist A", "Album X");
            var readCount = 0;

            var result = await cache.GetOrFetchAsync(
                key,
                includeThumbnail: false,
                hasThumbnail: true,
                () =>
                {
                    readCount++;
                    return Task.FromResult<byte[]?>(CreateTestPngBytes(400, 400));
                });

            Assert.Null(result);
            Assert.Equal(0, readCount);
            Assert.Equal(0, cache.Count);
        }

        [Fact]
        public async Task GetOrFetchAsync_CachesUnchangedTrackAndDownscalesTo200PxJpeg()
        {
            var cache = new MediaThumbnailCache();
            var key = MediaThumbnailKey.Create("Spotify.exe", "Track 1", "Artist A", "Album X");
            var raw = CreateTestPngBytes(600, 300);
            var readCount = 0;

            var first = await cache.GetOrFetchAsync(
                key,
                includeThumbnail: true,
                hasThumbnail: true,
                () =>
                {
                    readCount++;
                    return Task.FromResult<byte[]?>(raw);
                });

            var second = await cache.GetOrFetchAsync(
                key,
                includeThumbnail: true,
                hasThumbnail: true,
                () =>
                {
                    readCount++;
                    return Task.FromResult<byte[]?>(raw);
                });

            Assert.Equal(1, readCount);
            Assert.NotNull(first);
            Assert.Equal(first, second);
            Assert.StartsWith("data:image/jpeg;base64,", first, StringComparison.Ordinal);

            var decodedBytes = Convert.FromBase64String(first!["data:image/jpeg;base64,".Length..]);
            using var ms = new MemoryStream(decodedBytes);
            using var img = Image.FromStream(ms);
            Assert.True(img.Width <= MediaThumbnailCache.MaxThumbnailDimensionPx);
            Assert.True(img.Height <= MediaThumbnailCache.MaxThumbnailDimensionPx);
            Assert.Equal(200, img.Width);
            Assert.Equal(100, img.Height);
        }

        [Fact]
        public async Task SetAndEvictClosedSessions_ReplacesOldTrackAndRemovesClosedSessions()
        {
            var cache = new MediaThumbnailCache(maxEntries: 8);
            var raw = CreateTestPngBytes(120, 120);

            var spotifyTrack1 = MediaThumbnailKey.Create("Spotify.exe", "Track 1", "Artist", "Album");
            var spotifyTrack2 = MediaThumbnailKey.Create("Spotify.exe", "Track 2", "Artist", "Album");
            var chromeTrack = MediaThumbnailKey.Create("chrome.exe", "Video 1", "Channel", "");

            await cache.GetOrFetchAsync(spotifyTrack1, true, true, () => Task.FromResult<byte[]?>(raw));
            await cache.GetOrFetchAsync(chromeTrack, true, true, () => Task.FromResult<byte[]?>(raw));
            Assert.Equal(2, cache.Count);

            // Track change on Spotify replaces old Spotify track entry instead of leaking it.
            await cache.GetOrFetchAsync(spotifyTrack2, true, true, () => Task.FromResult<byte[]?>(raw));
            Assert.Equal(2, cache.Count);
            Assert.False(cache.TryGet(spotifyTrack1, out _));
            Assert.True(cache.TryGet(spotifyTrack2, out _));

            // Closing chrome evicts its cached cover.
            cache.EvictClosedSessions(new HashSet<string>(StringComparer.Ordinal) { "Spotify.exe" });
            Assert.Equal(1, cache.Count);
            Assert.False(cache.TryGet(chromeTrack, out _));
            Assert.True(cache.TryGet(spotifyTrack2, out _));
        }
    }
}

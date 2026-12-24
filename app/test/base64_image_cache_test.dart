import 'dart:convert';
import 'dart:typed_data';

import 'package:command/core/core.dart';
import 'package:command/src/stream_deck/actions/installed_app_picker_dialog.dart';
import 'package:command/src/stream_deck/buttons/button_look.dart';
import 'package:command/src/stream_deck/widgets/editor/look_pickers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';

const _tinyPngRaw =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
const _tinyPngDataUri = 'data:image/png;base64,$_tinyPngRaw';
final _tinySvgRaw = base64Encode(
  utf8.encode(
    '<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16"/>',
  ),
);

void main() {
  setUp(() {
    Base64ImageCache.clear();
  });

  group('Base64ImageCache unit tests', () {
    test('returns identical Uint8List reference on repeated decodes', () {
      final cache = Base64ImageCache();

      final first = cache.decodeBytes(_tinyPngRaw);
      final second = cache.decodeBytes(_tinyPngRaw);

      expect(first, isNotNull);
      expect(identical(first, second), isTrue);
      expect(cache.decodeCount, 1);
      expect(cache.hitCount, 1);
      expect(cache.length, 1);
      expect(cache.totalBytes, first!.lengthInBytes);
    });

    test(
      'strips data URI prefix and shares cached Uint8List with raw base64',
      () {
        final cache = Base64ImageCache();

        final fromDataUri = cache.decodeBytes(_tinyPngDataUri);
        final fromRaw = cache.decodeBytes(_tinyPngRaw);

        expect(fromDataUri, isNotNull);
        expect(identical(fromDataUri, fromRaw), isTrue);
        expect(cache.decodeCount, 1);
        expect(cache.hitCount, 1);
        expect(cache.length, 1);
      },
    );

    test(
      'returns null for null, empty, and invalid inputs without polluting cache',
      () {
        final cache = Base64ImageCache();

        expect(cache.decodeBytes(null), isNull);
        expect(cache.decodeBytes(''), isNull);
        expect(cache.decodeBytes('data:image/png;base64,'), isNull);
        expect(cache.decodeBytes('data:image/png;base64_no_comma'), isNull);
        expect(cache.decodeBytes('%%%not-valid-base64%%%'), isNull);

        expect(cache.length, 0);
        expect(cache.totalBytes, 0);
        expect(cache.hitCount, 0);
      },
    );

    test('evicts least-recently-used entry when maxEntries is exceeded', () {
      final cache = Base64ImageCache(maxEntries: 2, maxBytes: 1024);
      final a = base64Encode(Uint8List.fromList([1, 2, 3, 4]));
      final b = base64Encode(Uint8List.fromList([5, 6, 7, 8]));
      final c = base64Encode(Uint8List.fromList([9, 10, 11, 12]));

      final bytesA1 = cache.decodeBytes(a)!;
      final bytesB1 = cache.decodeBytes(b)!;
      // Touch A so B becomes the least-recently-used entry.
      expect(identical(cache.decodeBytes(a), bytesA1), isTrue);

      cache.decodeBytes(c);

      expect(cache.length, 2);
      expect(cache.totalBytes, 8);
      // A is still cached; B was evicted and must decode into a fresh Uint8List.
      expect(identical(cache.decodeBytes(a), bytesA1), isTrue);
      final bytesB2 = cache.decodeBytes(b)!;
      expect(identical(bytesB2, bytesB1), isFalse);
      expect(bytesB2, equals(bytesB1));
    });

    test('evicts oldest entries when maxBytes is exceeded', () {
      final cache = Base64ImageCache(maxEntries: 10, maxBytes: 10);
      final a = base64Encode(Uint8List.fromList([1, 2, 3, 4, 5, 6]));
      final b = base64Encode(Uint8List.fromList([7, 8, 9, 10, 11, 12]));

      final bytesA1 = cache.decodeBytes(a)!;
      expect(cache.length, 1);
      expect(cache.totalBytes, 6);

      final bytesB1 = cache.decodeBytes(b)!;
      expect(cache.length, 1);
      expect(cache.totalBytes, 6);
      expect(identical(cache.decodeBytes(b), bytesB1), isTrue);

      final bytesA2 = cache.decodeBytes(a)!;
      expect(identical(bytesA2, bytesA1), isFalse);
    });

    test(
      'decodes oversized payload without caching or evicting existing entries',
      () {
        final cache = Base64ImageCache(maxEntries: 10, maxBytes: 8);
        final small = base64Encode(Uint8List.fromList([1, 2, 3, 4]));
        final huge = base64Encode(Uint8List(32));

        final smallBytes = cache.decodeBytes(small)!;
        final hugeBytes = cache.decodeBytes(huge)!;

        expect(hugeBytes.lengthInBytes, 32);
        expect(cache.length, 1);
        expect(cache.totalBytes, 4);
        expect(identical(cache.decodeBytes(small), smallBytes), isTrue);
      },
    );
  });

  group('Widget cache reuse and fallbacks', () {
    testWidgets(
      'InstalledAppIcon reuses identical MemoryImage bytes across rebuilds',
      (tester) async {
        final tick = ValueNotifier<int>(0);
        addTearDown(tick.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: ValueListenableBuilder<int>(
              valueListenable: tick,
              builder: (_, __, ___) =>
                  const InstalledAppIcon(iconBase64: _tinyPngDataUri),
            ),
          ),
        );

        final image1 =
            tester.widget<Image>(find.byType(Image)).image as MemoryImage;
        expect(Base64ImageCache.instance.decodeCount, 1);

        tick.value = 1;
        await tester.pump();

        final image2 =
            tester.widget<Image>(find.byType(Image)).image as MemoryImage;
        expect(identical(image1.bytes, image2.bytes), isTrue);
        expect(image1 == image2, isTrue);
        expect(Base64ImageCache.instance.decodeCount, 1);
      },
    );

    testWidgets(
      'ButtonLook.base64Icon and ButtonLook.cover reuse cached bytes and handle fallbacks',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Column(
              children: [
                ButtonLook.base64Icon(_tinyPngRaw),
                ButtonLook.base64Icon(_tinySvgRaw),
                ButtonLook.base64Icon('!!!invalid!!!'),
                SizedBox(
                  width: 100,
                  height: 100,
                  child: Column(children: [ButtonLook.cover(_tinyPngDataUri)]),
                ),
                SizedBox(
                  width: 100,
                  height: 100,
                  child: Column(
                    children: [
                      ButtonLook.cover('!!!invalid!!!', fallback: Icons.album),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );

        final images = tester.widgetList<Image>(find.byType(Image)).toList();
        expect(images, hasLength(2));
        final iconImg = images[0].image as MemoryImage;
        final coverImg = images[1].image as MemoryImage;
        expect(identical(iconImg.bytes, coverImg.bytes), isTrue);
        expect(find.byType(SvgPicture), findsOneWidget);
        expect(find.byIcon(Icons.broken_image), findsOneWidget);
        expect(find.byIcon(Icons.album), findsOneWidget);
      },
    );

    testWidgets(
      'ImagePreview and MediaControlWidget reuse cached bytes and render fallbacks',
      (tester) async {
        final session = MediaSession(
          title: 'Track',
          artist: 'Artist',
          thumbnailBase64: _tinyPngDataUri,
          playbackStatus: 'Playing',
          canPlayPause: true,
          canGoNext: true,
          canGoPrevious: true,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  ImagePreview(base64: _tinyPngRaw, onRemove: () {}),
                  ImagePreview(base64: '!!!invalid!!!', onRemove: () {}),
                  MediaControlWidget(session: session, onCommand: (_) {}),
                ],
              ),
            ),
          ),
        );

        final images = tester.widgetList<Image>(find.byType(Image)).toList();
        expect(images, hasLength(2));
        final previewImg = images[0].image as MemoryImage;
        final albumImg = images[1].image as MemoryImage;
        expect(identical(previewImg.bytes, albumImg.bytes), isTrue);
        expect(find.byIcon(Icons.error), findsOneWidget);
        expect(Base64ImageCache.instance.length, 1);
        expect(Base64ImageCache.instance.hitCount, 1);
      },
    );
  });

  group('Rebuild benchmark and regression guard', () {
    testWidgets(
      'rebuilding icon list does not repeat base64Decode and beats uncached decoding',
      (tester) async {
        const iconCount = 24;
        const rebuilds = 20;

        // Build realistic ~8 KiB base64 payloads per icon.
        final payloads = List<String>.generate(iconCount, (i) {
          final raw = Uint8List(6 * 1024);
          for (var j = 0; j < raw.length; j++) {
            raw[j] = (i * 31 + j) & 0xFF;
          }
          return 'data:image/png;base64,${base64Encode(raw)}';
        });

        final tick = ValueNotifier<int>(0);
        addTearDown(tick.dispose);

        // Baseline: measure raw uncached base64Decode cost for the same rebuild count.
        final uncachedWatch = Stopwatch()..start();
        var uncachedBytesSum = 0;
        for (var r = 0; r < rebuilds; r++) {
          for (final p in payloads) {
            final clean = p.substring(p.indexOf(',') + 1);
            uncachedBytesSum += base64Decode(clean).lengthInBytes;
          }
        }
        uncachedWatch.stop();
        expect(uncachedBytesSum, greaterThan(0));

        // Cached: pump widget list once, then trigger rebuilds.
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ValueListenableBuilder<int>(
                valueListenable: tick,
                builder: (_, __, ___) => ListView(
                  children: [
                    for (final p in payloads) InstalledAppIcon(iconBase64: p),
                  ],
                ),
              ),
            ),
          ),
        );

        final initialDecodes = Base64ImageCache.instance.decodeCount;
        expect(initialDecodes, lessThanOrEqualTo(iconCount));
        expect(initialDecodes, greaterThan(0));

        final cachedWatch = Stopwatch()..start();
        for (var r = 1; r <= rebuilds; r++) {
          tick.value = r;
          await tester.pump();
        }
        cachedWatch.stop();

        // Regression guard: rebuilds must not trigger any additional base64Decode calls.
        expect(Base64ImageCache.instance.decodeCount, initialDecodes);
        expect(
          Base64ImageCache.instance.hitCount,
          greaterThanOrEqualTo(initialDecodes * rebuilds),
        );

        // Also verify cached decode lookup throughput vs uncached base64Decode directly.
        final cachedLookupWatch = Stopwatch()..start();
        for (var r = 0; r < rebuilds; r++) {
          for (final p in payloads) {
            expect(Base64ImageCache.decode(p), isNotNull);
          }
        }
        cachedLookupWatch.stop();

        expect(Base64ImageCache.instance.decodeCount, iconCount);
        expect(
          cachedLookupWatch.elapsedMicroseconds,
          lessThan(uncachedWatch.elapsedMicroseconds),
          reason:
              'Cached lookup (${cachedLookupWatch.elapsedMicroseconds}us) should be '
              'faster than uncached base64Decode (${uncachedWatch.elapsedMicroseconds}us)',
        );
      },
    );
  });
}

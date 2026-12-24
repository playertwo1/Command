import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:command/core/core.dart';
import 'package:command/src/desktop_stream/desktop_live_stream_viewer.dart';
import 'package:command/src/desktop_stream/desktop_stream_controller.dart';
import 'package:command/src/home/pc_overview_controller.dart';
import 'package:command/src/home/status_transfer_card.dart';
import 'package:command/src/stream_deck/stream_deck_controller.dart';
import 'package:command/src/stream_deck/widgets/share_profile_dialog.dart';
import 'package:command/src/transfers/remote_file_manager_page.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockStreamDeckController extends Mock implements StreamDeckController {}

class _FakeRemoteTransferClient extends CommandClient {
  _FakeRemoteTransferClient() : super(baseUrl: 'http://localhost:4787');

  List<DirectoryBrowseItem> items = const [];
  Completer<FileDownloadData>? downloadCompleter;
  void Function(int received, int total)? lastDownloadProgress;
  Completer<UploadTransferResult>? uploadCompleter;
  void Function(int sent, int total)? lastUploadProgress;

  @override
  Future<List<DestinationFolder>> listDestinations() async => const [];

  @override
  Future<DirectoryBrowseResult> browseDirectory(
    String rootId, {
    String? subPath,
    String? deviceId,
  }) async {
    return DirectoryBrowseResult(
      rootId: rootId,
      currentPath: subPath ?? '',
      items: items,
    );
  }

  @override
  Future<FileDownloadData> downloadNestedFile(
    String relativePath, {
    String rootId = 'outbound',
    String? deviceId,
    int? offset,
    int? length,
    void Function(int receivedBytes, int totalBytes)? onReceiveProgress,
    CancelToken? cancelToken,
  }) {
    lastDownloadProgress = onReceiveProgress;
    downloadCompleter = Completer<FileDownloadData>();
    return downloadCompleter!.future;
  }

  @override
  Future<UploadTransferResult> uploadInboundFile({
    required String fileName,
    required Uint8List bytes,
    String? expectedSha256,
    String? requestId,
    String? deviceId,
    String rootId = 'inbound',
    String? conflictPolicy,
    String? subPath,
    void Function(int sentBytes, int totalBytes)? onSendProgress,
    CancelToken? cancelToken,
  }) {
    lastUploadProgress = onSendProgress;
    uploadCompleter = Completer<UploadTransferResult>();
    return uploadCompleter!.future;
  }
}

class _FakeDesktopStreamController extends DesktopStreamController {
  _FakeDesktopStreamController({
    required DesktopStreamControlState initialState,
  }) : _fakeControlState = ValueNotifier<DesktopStreamControlState>(
         initialState,
       );

  final ValueNotifier<DesktopStreamControlState> _fakeControlState;
  final ValueNotifier<int> _fakeFps = ValueNotifier<int>(15);
  bool? lastRequestedAudioEnabled;

  @override
  ValueNotifier<DesktopStreamControlState> get controlStateListenable =>
      _fakeControlState;

  @override
  ValueNotifier<int> get fpsListenable => _fakeFps;

  @override
  bool get isPlaying => _fakeControlState.value.isPlaying;

  @override
  bool get audioEnabled => _fakeControlState.value.audioEnabled;

  void emitState(DesktopStreamControlState next) {
    _fakeControlState.value = next;
  }

  @override
  Future<void> setAudioEnabled(
    bool enabled, {
    String? baseUrl,
    String? apiKey,
    String? bearerToken,
    String? certificatePin,
  }) async {
    lastRequestedAudioEnabled = enabled;
    final current = _fakeControlState.value;
    _fakeControlState.value = DesktopStreamControlState(
      isPlaying: current.isPlaying,
      errorMessage: current.errorMessage,
      preset: current.preset,
      displayId: current.displayId,
      displays: current.displays,
      hasFrame: current.hasFrame,
      audioEnabled: enabled,
    );
  }

  @override
  void dispose() {
    _fakeControlState.dispose();
    _fakeFps.dispose();
    super.dispose();
  }
}

Widget _wrapApp(Widget child) {
  return MaterialApp(
    theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
    home: Scaffold(body: child),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('StatusTransferCard accessibility semantics', () {
    testWidgets(
      'exposes semantic headings (levels 3 and 4), live-region error banner, and loading spinner label',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          await tester.pumpWidget(
            _wrapApp(
              SingleChildScrollView(
                child: StatusTransferCard(
                  targetPcName: 'Workstation',
                  outboundFiles: const [],
                  loading: true,
                  error: 'Falha de conexão com o PC',
                  pendingDownloads: const {},
                  uploadingInbound: true,
                  onOpenRemoteFileManager: () {},
                  onRefresh: () {},
                  onDownloadFile: (_) {},
                  onPickAndSendFile: () {},
                ),
              ),
            ),
          );
          await tester.pump();

          final cardHeadingNode = tester.getSemantics(
            find.text(tr('Transferência de Arquivos')),
          );
          expect(cardHeadingNode.flagsCollection.isHeader, isTrue);
          expect(cardHeadingNode.getSemanticsData().headingLevel, 3);

          final sectionHeadingNode = tester.getSemantics(
            find.text(tr('Disponíveis para Download (Pasta de saída)')),
          );
          expect(sectionHeadingNode.flagsCollection.isHeader, isTrue);
          expect(sectionHeadingNode.getSemanticsData().headingLevel, 4);

          final errorBannerFinder = find.byType(StatusBanner);
          expect(errorBannerFinder, findsOneWidget);
          final errorBanner = tester.widget<StatusBanner>(errorBannerFinder);
          expect(errorBanner.tone, StatusBannerTone.error);
          expect(errorBanner.liveRegion, isTrue);
          expect(errorBanner.announcement, 'Falha de conexão com o PC');
          final errorRegionNode = tester.getSemantics(
            find.ancestor(
              of: find.text('Falha de conexão com o PC'),
              matching: find.byType(AccessibleStatusRegion),
            ),
          );
          expect(errorRegionNode.flagsCollection.isLiveRegion, isTrue);

          final loadingSpinner = tester.widget<CircularProgressIndicator>(
            find.byWidgetPredicate(
              (w) =>
                  w is CircularProgressIndicator &&
                  w.semanticsLabel == tr('Carregando arquivos...'),
            ),
          );
          expect(loadingSpinner.semanticsLabel, tr('Carregando arquivos...'));

          // Upload button spinner is decorative and wrapped in ExcludeSemantics.
          final uploadButton = find.widgetWithText(
            FilledButton,
            tr('Enviando para o PC...'),
          );
          expect(
            find.descendant(
              of: uploadButton,
              matching: find.byType(ExcludeSemantics),
            ),
            findsAtLeastNWidgets(1),
          );
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'sets localized semanticsLabel and semanticsValue on active download progress bar',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          final file = TransferItem(
            name: 'relatorio.pdf',
            sizeBytes: 10240,
            sha256: '0123456789abcdef',
            modifiedAtUtc: DateTime.utc(2026, 12, 1),
          );
          await tester.pumpWidget(
            _wrapApp(
              SingleChildScrollView(
                child: StatusTransferCard(
                  targetPcName: 'Workstation',
                  outboundFiles: [file],
                  loading: false,
                  error: null,
                  pendingDownloads: const {'relatorio.pdf'},
                  downloadProgress: const {
                    'relatorio.pdf': DownloadProgressInfo(
                      receivedBytes: 4500,
                      totalBytes: 10000,
                      bytesPerSecond: 2048,
                    ),
                  },
                  uploadingInbound: false,
                  onOpenRemoteFileManager: () {},
                  onRefresh: () {},
                  onDownloadFile: (_) {},
                  onPickAndSendFile: () {},
                ),
              ),
            ),
          );
          await tester.pump();

          final bar = tester.widget<LinearProgressIndicator>(
            find.byType(LinearProgressIndicator),
          );
          expect(
            bar.semanticsLabel,
            tr('Progresso do download de {name}', {'name': 'relatorio.pdf'}),
          );
          expect(bar.semanticsValue, '45%');

          // Decorative spinner inside disabled OutlinedButton.icon is excluded.
          final downloadBtn = find.widgetWithText(
            OutlinedButton,
            tr('Baixando...'),
          );
          expect(
            find.descendant(
              of: downloadBtn,
              matching: find.byType(ExcludeSemantics),
            ),
            findsAtLeastNWidgets(1),
          );
        } finally {
          handle.dispose();
        }
      },
    );
  });

  group('RemoteFileManagerPage accessibility semantics', () {
    testWidgets(
      'wraps upload banner in polite live region without per-chunk announcement spam and labels progress bars',
      (tester) async {
        final handle = tester.ensureSemantics();
        final announcements = <Map<Object?, Object?>>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMessageHandler('flutter/accessibility', (message) async {
              final decoded = const StandardMessageCodec().decodeMessage(
                message,
              );
              if (decoded is Map<Object?, Object?> &&
                  decoded['type'] == 'announce') {
                announcements.add(decoded);
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMessageHandler('flutter/accessibility', null);
        });

        try {
          final client = _FakeRemoteTransferClient()
            ..items = [
              DirectoryBrowseItem(
                name: 'video.mp4',
                relativePath: 'video.mp4',
                isDirectory: false,
                sizeBytes: 2048,
                modifiedAtUtc: DateTime.utc(2026, 12, 1),
                extension: '.mp4',
              ),
            ];

          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(const ThemeSettings(), Brightness.dark),
              home: RemoteFileManagerPage(
                client: client,
                initialRootId: 'inbound',
                targetPcName: 'Workstation',
                pickFiles: () async => [
                  PlatformFile(
                    name: 'foto.png',
                    size: 1000,
                    bytes: Uint8List.fromList(List<int>.filled(1000, 1)),
                  ),
                ],
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Start upload.
          await tester.tap(find.byTooltip(tr('Enviar arquivos')));
          await tester.pump();
          await tester.pump();

          final uploadBanner = find.byKey(
            const ValueKey('active_upload_banner'),
          );
          expect(uploadBanner, findsOneWidget);

          final statusRegionFinder = find.ancestor(
            of: uploadBanner,
            matching: find.byType(AccessibleStatusRegion),
          );
          expect(statusRegionFinder, findsOneWidget);
          final region = tester.widget<AccessibleStatusRegion>(
            statusRegionFinder,
          );
          expect(region.assertiveness, Assertiveness.polite);
          expect(
            tester
                .getSemantics(statusRegionFinder)
                .flagsCollection
                .isLiveRegion,
            isTrue,
          );

          final announcementsAfterStart = announcements.length;

          // Emit chunk progress updates past the 100 ms UI throttle and verify
          // no per-chunk announcement spam occurs across rebuilds.
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 110)),
          );
          client.lastUploadProgress?.call(250, 1000);
          await tester.pump();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 110)),
          );
          client.lastUploadProgress?.call(500, 1000);
          await tester.pump();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 110)),
          );
          client.lastUploadProgress?.call(750, 1000);
          await tester.pump();

          expect(announcements.length, announcementsAfterStart);

          final uploadBar = tester.widget<LinearProgressIndicator>(
            find.descendant(
              of: uploadBanner,
              matching: find.byType(LinearProgressIndicator),
            ),
          );
          expect(
            uploadBar.semanticsLabel,
            tr('Progresso do envio de {name}', {'name': 'foto.png'}),
          );
          expect(uploadBar.semanticsValue, '75%');

          // Start a per-file download and verify its LinearProgressIndicator labels.
          await tester.tap(find.byTooltip(tr('Baixar')));
          await tester.pump();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 110)),
          );
          client.lastDownloadProgress?.call(1024, 2048);
          await tester.pump();

          final downloadBar = tester.widget<LinearProgressIndicator>(
            find.byWidgetPredicate(
              (w) =>
                  w is LinearProgressIndicator &&
                  w.semanticsLabel ==
                      tr('Progresso do download de {name}', {
                        'name': 'video.mp4',
                      }),
            ),
          );
          expect(downloadBar.semanticsValue, '50%');

          // Complete upload cleanly before teardown.
          client.uploadCompleter?.complete(
            const UploadTransferResult(success: true, item: null),
          );
          client.downloadCompleter?.completeError(
            DioException(
              requestOptions: RequestOptions(path: '/download'),
              type: DioExceptionType.cancel,
            ),
          );
          await tester.pumpAndSettle();
        } finally {
          handle.dispose();
        }
      },
    );
  });

  group(
    'ShareProfileDialog and ImportSharedProfileDialog accessibility semantics',
    () {
      testWidgets(
        'ShareProfileDialog renders export errors in assertive live-region StatusBanner',
        (tester) async {
          final handle = tester.ensureSemantics();
          try {
            final controller = _MockStreamDeckController();
            when(
              () => controller.actionFailure,
            ).thenReturn(signal<String?>('Falha ao exportar perfil.'));
            when(
              () => controller.encodeSharedProfile('prof-1'),
            ).thenAnswer((_) async => null);

            final profile = DeckProfile(
              id: 'prof-1',
              name: 'Streaming',
              rows: 3,
              columns: 3,
              buttons: const [],
            );

            await tester.pumpWidget(
              _wrapApp(
                ShareProfileDialog(controller: controller, profile: profile),
              ),
            );
            await tester.pumpAndSettle();

            final bannerFinder = find.byType(StatusBanner);
            expect(bannerFinder, findsOneWidget);
            final banner = tester.widget<StatusBanner>(bannerFinder);
            expect(banner.tone, StatusBannerTone.error);
            expect(banner.liveRegion, isTrue);
            expect(banner.announcement, 'Falha ao exportar perfil.');

            final regionFinder = find.descendant(
              of: bannerFinder,
              matching: find.byType(AccessibleStatusRegion),
            );
            expect(regionFinder, findsOneWidget);
            expect(
              tester.widget<AccessibleStatusRegion>(regionFinder).assertiveness,
              Assertiveness.assertive,
            );
            expect(
              tester.getSemantics(regionFinder).flagsCollection.isLiveRegion,
              isTrue,
            );
          } finally {
            handle.dispose();
          }
        },
      );

      testWidgets(
        'ImportSharedProfileDialog exposes assertive error banner and polite privileged warning banner',
        (tester) async {
          final handle = tester.ensureSemantics();
          try {
            final controller = _MockStreamDeckController();
            when(
              () => controller.actionFailure,
            ).thenReturn(signal<String?>(null));
            when(
              () => controller.previewSharedProfile('BAD'),
            ).thenAnswer((_) async => null);
            when(
              () => controller.previewSharedProfile('CMD1:VALID'),
            ).thenAnswer(
              (_) async => const SharedProfilePreview(
                name: 'Admin Deck',
                buttonCount: 4,
                rows: 2,
                columns: 2,
                actionTypes: ['power.shutdown'],
                containsPrivilegedActions: true,
              ),
            );

            await tester.pumpWidget(
              _wrapApp(ImportSharedProfileDialog(controller: controller)),
            );
            await tester.pumpAndSettle();

            // Invalid code -> assertive error StatusBanner.
            await tester.enterText(find.byType(TextField).first, 'BAD');
            await tester.tap(find.text(tr('Pré-visualizar')));
            await tester.pumpAndSettle();

            final errorBannerFinder = find.byType(StatusBanner);
            expect(errorBannerFinder, findsOneWidget);
            final errorBanner = tester.widget<StatusBanner>(errorBannerFinder);
            expect(errorBanner.tone, StatusBannerTone.error);
            expect(errorBanner.liveRegion, isTrue);
            final errorRegionFinder = find.descendant(
              of: errorBannerFinder,
              matching: find.byType(AccessibleStatusRegion),
            );
            expect(
              tester
                  .widget<AccessibleStatusRegion>(errorRegionFinder)
                  .assertiveness,
              Assertiveness.assertive,
            );
            expect(
              tester
                  .getSemantics(errorRegionFinder)
                  .flagsCollection
                  .isLiveRegion,
              isTrue,
            );

            // Valid code with privileged actions -> polite warning StatusBanner.
            await tester.enterText(find.byType(TextField).first, 'CMD1:VALID');
            await tester.tap(find.text(tr('Pré-visualizar')));
            await tester.pumpAndSettle();

            final warningBannerFinder = find.byType(StatusBanner);
            expect(warningBannerFinder, findsOneWidget);
            final warningBanner = tester.widget<StatusBanner>(
              warningBannerFinder,
            );
            expect(warningBanner.tone, StatusBannerTone.warning);
            expect(warningBanner.liveRegion, isTrue);
            final warningRegionFinder = find.descendant(
              of: warningBannerFinder,
              matching: find.byType(AccessibleStatusRegion),
            );
            expect(
              tester
                  .widget<AccessibleStatusRegion>(warningRegionFinder)
                  .assertiveness,
              Assertiveness.polite,
            );
            expect(
              tester
                  .getSemantics(warningRegionFinder)
                  .flagsCollection
                  .isLiveRegion,
              isTrue,
            );
          } finally {
            handle.dispose();
          }
        },
      );
    },
  );

  group('DesktopLiveStreamViewer audio toggle accessibility semantics', () {
    testWidgets(
      'live-stream-audio-toggle exposes toggled semantics matching state.audioEnabled',
      (tester) async {
        final handle = tester.ensureSemantics();
        final controller = _FakeDesktopStreamController(
          initialState: const DesktopStreamControlState(
            isPlaying: true,
            errorMessage: null,
            preset: StreamQualityPreset.medium,
            displayId: null,
            displays: [],
            hasFrame: false,
            audioEnabled: false,
          ),
        );
        addTearDown(controller.dispose);

        try {
          await tester.pumpWidget(
            _wrapApp(
              SingleChildScrollView(
                child: DesktopLiveStreamViewer(
                  controller: controller,
                  baseUrl: 'http://localhost:4787',
                ),
              ),
            ),
          );
          await tester.pump();

          final toggleFinder = find.byKey(
            const Key('live-stream-audio-toggle'),
          );
          expect(toggleFinder, findsOneWidget);
          expect(
            tester.widget<AccessibleIconButton>(toggleFinder).toggled,
            isFalse,
          );

          final offData = tester.getSemantics(toggleFinder).getSemanticsData();
          expect(offData.flagsCollection.isToggled, Tristate.isFalse);

          await tester.tap(toggleFinder);
          await tester.pump();

          expect(controller.lastRequestedAudioEnabled, isTrue);
          expect(
            tester.widget<AccessibleIconButton>(toggleFinder).toggled,
            isTrue,
          );
          final onData = tester.getSemantics(toggleFinder).getSemanticsData();
          expect(onData.flagsCollection.isToggled, Tristate.isTrue);
        } finally {
          handle.dispose();
        }
      },
    );
  });
}

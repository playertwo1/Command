import 'dart:io';

import 'package:command/core/core.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

import '../connection/pc_store.dart';
import '../desktop_stream/desktop_live_stream_viewer.dart';
import '../services/signalr_service.dart';
import '../transfers/android_share_upload_helper.dart';
import '../transfers/remote_file_manager_page.dart';
import 'actions_clipboard_card.dart';
import 'actions_quick_controls_section.dart';
import 'pc_overview_controller.dart';
import 'status_screenshot_card.dart';
import 'status_transfer_card.dart';

/// Screen and files operational section for [ActionsPage], grouping live
/// stream, screenshots, file transfers, and clipboard sync.
class ActionsScreenFilesSection extends StatefulWidget {
  const ActionsScreenFilesSection({
    super.key,
    required this.controller,
    required this.targetPc,
    required this.signalR,
    required this.screenshotCardKey,
    required this.capturedViaShortcut,
    required this.onTriggerManualScreenshot,
  });

  final PcOverviewController controller;
  final SavedPc? targetPc;
  final SignalRService? signalR;
  final GlobalKey screenshotCardKey;
  final bool capturedViaShortcut;
  final Future<void> Function() onTriggerManualScreenshot;

  @override
  State<ActionsScreenFilesSection> createState() =>
      _ActionsScreenFilesSectionState();
}

class _ActionsScreenFilesSectionState extends State<ActionsScreenFilesSection> {
  Future<void> _pickAndSendFile() async {
    final controller = widget.controller;
    final client = controller.targetClient;
    final target = controller.targetPc;
    if (client == null || controller.uploadingInbound) return;

    controller.setUploadingInbound(true);
    try {
      if (!kIsWeb && Platform.isAndroid) {
        final source = await androidShareUploadChannel
            .invokeMapMethod<String, dynamic>('pick');
        if (source != null) {
          if (!mounted) {
            await releaseAndroidSharedFile(source['id'] as String);
            return;
          }
          await showAndroidShareUpload(
            context: context,
            source: source,
            client: client,
            targetPc: target,
            onCompleted: controller.fetchJobs,
          );
        }
        return;
      }
      final picked = (await FilePicker.pickFiles(
        withData: false,
      ))?.files.single;
      final path = picked?.path;
      if (picked == null || path == null || !mounted) return;
      final file = File(path);
      final original = await file.stat();
      if (!mounted) return;
      await showShareUploadSheet(
        context: context,
        client: client,
        targetPc: target,
        fileName: picked.name,
        fileSize: original.size,
        onCompleted: controller.fetchJobs,
        openRead: (start, end) async* {
          final current = await file.stat();
          if (current.size != original.size ||
              current.modified != original.modified) {
            throw const FormatException('O arquivo escolhido foi alterado.');
          }
          yield* file.openRead(start, end);
        },
      );
    } catch (e) {
      debugPrint('[ActionsPage] Failed to upload picked file: $e');
      if (mounted) {
        showShareErrorSnackBar(
          context,
          tr('Não foi possível abrir o arquivo escolhido.'),
        );
      }
    } finally {
      if (mounted) {
        controller.setUploadingInbound(false);
      }
    }
  }

  Future<void> _handleDownloadFile(TransferItem file) async {
    final result = await widget.controller.downloadFile(file);
    if (!mounted || result == null || result.cancelled) return;
    final colors = CommandColors.of(context);
    if (result.errorMessage != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('Falha ao baixar o arquivo: {error}', {
              'error': result.errorMessage,
            }),
            style: TextStyle(color: colors.onDanger),
          ),
          backgroundColor: colors.danger,
        ),
      );
      return;
    }
    if (result.isValid) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('{fileName}: Download concluído! SHA-256 verificado ({v}...)', {
              'fileName': result.fileName,
              'v': result.shaPrefix ?? '',
            }),
            style: TextStyle(color: colors.onSuccess),
          ),
          backgroundColor: colors.success,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr(
              'AVISO DE SEGURANÇA: Divergência de checksum SHA-256 no arquivo {fileName}!',
              {'fileName': result.fileName},
            ),
            style: TextStyle(color: colors.onDanger),
          ),
          backgroundColor: colors.danger,
        ),
      );
    }
  }

  Widget _buildLiveStreamCard() {
    final controller = widget.controller;
    final pc = controller.targetPc ?? controller.currentPc;
    final client = controller.targetClient ?? controller.client;
    String baseUrl = '';
    if (pc != null && pc.ip.isNotEmpty) {
      baseUrl = 'http://${pc.ip}:${pc.port}';
    } else if (client != null) {
      try {
        baseUrl = client.baseUrl;
      } catch (e) {
        debugPrint('[ActionsPage] Failed to read client baseUrl: $e');
        baseUrl = '';
      }
    }
    String? apiKey = pc?.apiKey;
    if (apiKey == null && client != null) {
      try {
        apiKey = client.apiKey;
      } catch (e) {
        debugPrint('[ActionsPage] Failed to read client apiKey: $e');
        apiKey = null;
      }
    }

    return DesktopLiveStreamViewer(
      controller: controller.streamController,
      baseUrl: baseUrl,
      apiKey: apiKey,
      client: client,
      displays: controller.displays,
      selectedDisplayId: controller.selectedDisplayId,
      onSelectDisplay: (display) => controller.selectDisplay(display.id),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final targetPc = widget.targetPc;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ActionsSectionHeader(
          key: const Key('actions_section_screen_and_files'),
          title: tr('Tela e arquivos'),
        ),
        const SizedBox(height: 8),
        _buildLiveStreamCard(),
        const SizedBox(height: 12),
        StatusScreenshotCard(
          key: widget.screenshotCardKey,
          lastScreenshot: controller.lastScreenshot,
          lastScreenshotBytes: controller.lastScreenshotBytes,
          capturing: controller.capturingScreenshot,
          error: controller.screenshotError,
          onCapture: controller.targetClient != null
              ? widget.onTriggerManualScreenshot
              : null,
          capturedViaShortcut: widget.capturedViaShortcut,
          displays: controller.displays,
          selectedDisplayId: controller.selectedDisplayId,
          onSelectDisplay: (display) => controller.selectDisplay(display.id),
        ),
        const SizedBox(height: 12),
        StatusTransferCard(
          targetPcName: targetPc?.name,
          outboundFiles: controller.outboundFiles,
          loading: controller.loadingTransfers,
          error: controller.transferError,
          pendingDownloads: controller.pendingDownloads,
          downloadProgress: controller.downloadProgress,
          uploadingInbound: controller.uploadingInbound,
          onOpenRemoteFileManager: () {
            final pc = controller.currentPc;
            final effectiveClient =
                controller.client ??
                CommandClient(
                  baseUrl: pc != null
                      ? 'http://${pc.ip}:${pc.port}'
                      : 'http://10.0.2.2:4787',
                );
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => RemoteFileManagerPage(
                  client: controller.targetClient ?? effectiveClient,
                  targetPcName: targetPc?.name,
                ),
              ),
            );
          },
          onRefresh: controller.fetchTransfers,
          onDownloadFile: _handleDownloadFile,
          onCancelDownload: controller.cancelDownload,
          onPickAndSendFile: _pickAndSendFile,
        ),
        const SizedBox(height: 12),
        ActionsClipboardCard(
          client: controller.targetClient,
          signalR: widget.signalR,
        ),
      ],
    );
  }
}

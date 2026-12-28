import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'clients/clients.dart';
import 'command_http_transport.dart';
import 'models/models.dart';
import 'transfer_upload_coordinator.dart';

export 'clients/clients.dart';
export 'command_http_transport.dart';
export 'control_certificate_pin.dart';
export 'models/models.dart';
export 'pinned_tls_client.dart';
export 'transfer_upload_coordinator.dart';

/// Fachada fina sobre os módulos de domínio do cliente HTTP do Command.
class CommandClient {
  final CommandHttpTransport transport;
  final String baseUrl;

  late final MixerClient mixer = MixerClient(transport);
  late final SliderClient slider = SliderClient(transport);
  late final MediaClient media = MediaClient(transport);
  late final IntegrationsClient integrations = IntegrationsClient(transport);
  late final StreamDeckClient streamDeck = StreamDeckClient(transport);
  late final IconPacksClient iconPacks = IconPacksClient(transport);
  late final SoundboardClient soundboard = SoundboardClient(transport);
  late final AppsJobsClient appsJobs = AppsJobsClient(transport);
  late final ScreenshotsClient screenshots = ScreenshotsClient(transport);
  late final TransfersClient transfers = TransfersClient(transport);
  late final DiagnosticsClient diagnostics = DiagnosticsClient(transport);
  late final RoutinesClient routinesClient = RoutinesClient(transport);
  late final PowerClient power = PowerClient(transport);
  late final DisplayClient display = DisplayClient(transport);
  late final SecurityUpdatesClient security = SecurityUpdatesClient(transport);
  late final RemoteInputClient remoteInput = RemoteInputClient(transport);
  late final ClipboardClient clipboard = ClipboardClient(transport);
  late final PairingClient pairing = PairingClient(transport);
  late final StreamClient stream = StreamClient(transport);
  late final NotificationsClient notifications = NotificationsClient(transport);
  late final CallAudioClient callAudio = CallAudioClient(transport);
  late final VariablesClient variables = VariablesClient(transport);
  late final TriggersClient triggers = TriggersClient(transport);
  late final WindowsClient windows = WindowsClient(transport);
  late final SmsClient sms = SmsClient(transport);

  CommandClient({required this.baseUrl, Dio? dio})
    : transport = CommandHttpTransport(baseUrl: baseUrl, dio: dio);

  void setBaseUrl(String url) => transport.setBaseUrl(url);
  String get currentBaseUrl => transport.currentBaseUrl;
  void setApiKey(String? key) => transport.setApiKey(key);
  String? get apiKey => transport.apiKey;
  String? get bearerToken => transport.bearerToken;
  String? get certificatePin => transport.certificatePin;
  void configurePinnedHttps({
    required String baseUrl,
    required String bearerToken,
    required String certificatePin,
  }) => transport.configurePinnedHttps(
    baseUrl: baseUrl,
    bearerToken: bearerToken,
    certificatePin: certificatePin,
  );
  void configureUnpinnedHttp({required String baseUrl, String? apiKey}) =>
      transport.configureUnpinnedHttp(baseUrl: baseUrl, apiKey: apiKey);
  void close({bool force = false}) => transport.close(force: force);

  // ---- Mixer ----
  Future<List<MixerEntity>> getOutputs() => mixer.getOutputs();
  Future<MixerMaster> setOutput(String id, MixerData data) =>
      mixer.setOutput(id, data);
  Future<List<MixerEntity>> getInputs() => mixer.getInputs();
  Future<MixerMaster> setInput(String id, MixerData data) =>
      mixer.setInput(id, data);
  Future<Map<String, String?>> getDefaultDevices() => mixer.getDefaultDevices();
  Future<Map<String, String?>> setDefaultDevice(String id) =>
      mixer.setDefaultDevice(id);
  Future<void> setAppOutputDevice(int pid, String? deviceId) =>
      mixer.setAppOutputDevice(pid, deviceId);
  Future<Map<String, dynamic>> mute(AudioTarget target) async =>
      (await mixer.mute(target)).toJson();
  Future<Map<String, dynamic>> toggleMute(AudioTarget target) async =>
      (await mixer.toggleMute(target)).toJson();
  Future<bool?> getMuteState(String process) => mixer.getMuteState(process);

  // ---- Sliders ----
  Future<List<SliderTargetCategory>> getSliderTargets() => slider.getTargets();
  Future<SliderValue> getSliderValue(String target, String entityId) =>
      slider.getValue(target, entityId);
  Future<SliderValue> setSliderValue(
    String target,
    String entityId,
    double value,
  ) => slider.setValue(target, entityId, value);

  // ---- Integrations (Discord, OBS, Tuya) ----
  Future<Map<String, dynamic>?> getDiscordState({
    bool throwOnError = false,
  }) async => (await integrations.getDiscordState(
    throwOnError: throwOnError,
  ))?.toJson();
  Future<List<Map<String, String>>> getDiscordGuilds() async =>
      (await integrations.getDiscordGuilds())
          .map((e) => e.toStringMap())
          .toList();
  Future<List<Map<String, String>>> getDiscordChannels(String guildId) async =>
      (await integrations.getDiscordChannels(
        guildId,
      )).map((e) => e.toStringMap()).toList();
  Future<void> setDiscordConfig(String clientId, String clientSecret) =>
      integrations.setDiscordConfig(clientId, clientSecret);
  Future<Map<String, dynamic>> connectDiscord() async =>
      (await integrations.connectDiscord()).toJson();
  Future<List<Map<String, String>>> getDiscordSoundboardSounds() async =>
      (await integrations.getDiscordSoundboardSounds())
          .map((e) => e.toStringMap())
          .toList();
  Future<void> playDiscordSoundboard(String soundId, String? guildId) =>
      integrations.playDiscordSoundboard(soundId, guildId);
  Future<Map<String, dynamic>?> getObsState({
    bool throwOnError = false,
  }) async =>
      (await integrations.getObsState(throwOnError: throwOnError))?.toJson();
  Future<void> setObsConfig(String host, int port, String? password) =>
      integrations.setObsConfig(host, port, password);
  Future<Map<String, dynamic>> connectObs() async =>
      (await integrations.connectObs()).toJson();
  Future<Map<String, dynamic>?> getTuyaState({
    bool throwOnError = false,
  }) async =>
      (await integrations.getTuyaState(throwOnError: throwOnError))?.toJson();
  Future<Map<String, dynamic>> startTuyaPairing(String userCode) async =>
      (await integrations.startTuyaPairing(userCode)).toJson();
  Future<bool> pollTuyaPairing() => integrations.pollTuyaPairing();
  Future<Map<String, dynamic>> refreshTuyaDevices() async =>
      (await integrations.refreshTuyaDevices()).toJson();
  Future<void> sendTuyaCommand(String deviceId, String code, Object? value) =>
      integrations.sendTuyaCommand(deviceId, code, value);
  Future<Map<String, dynamic>> revokeTuyaAccount() async =>
      (await integrations.revokeTuyaAccount()).toJson();

  // ---- Media ----
  Future<List<MediaSession>> getMediaSessions({
    bool includeThumbnails = true,
  }) => media.getMediaSessions(includeThumbnails: includeThumbnails);
  Future<MediaSession> getMediaSession(
    String id, {
    bool includeThumbnails = true,
  }) => media.getMediaSession(id, includeThumbnails: includeThumbnails);
  Future<Map<String, dynamic>> sendMediaCommand(
    String id,
    String command,
  ) async => (await media.sendMediaCommand(id, command)).toJson();
  Future<Map<String, dynamic>> seekMediaSession(
    String id,
    double positionSeconds,
  ) async => (await media.seekMediaSession(id, positionSeconds)).toJson();
  Future<Map<String, dynamic>> setMediaShuffle(String id, bool enabled) async =>
      (await media.setMediaShuffle(id, enabled)).toJson();
  Future<Map<String, dynamic>> setMediaRepeat(String id, String mode) async =>
      (await media.setMediaRepeat(id, mode)).toJson();
  Future<Map<String, dynamic>> skipMediaSession(
    String id,
    double deltaSeconds,
  ) async => (await media.skipMediaSession(id, deltaSeconds)).toJson();

  // ---- StreamDeck ----
  Future<List<DeckProfile>> getProfiles() => streamDeck.getProfiles();
  Future<DeckProfile> saveProfile(DeckProfile profile) =>
      streamDeck.saveProfile(profile);
  Future<void> transferDeckButton({
    required bool duplicate,
    required DeckProfile source,
    required DeckProfile target,
    required String buttonId,
    required int row,
    required int column,
  }) => streamDeck.transferDeckButton(
    duplicate: duplicate,
    source: source,
    target: target,
    buttonId: buttonId,
    row: row,
    column: column,
  );
  Future<void> deleteProfile(String id) => streamDeck.deleteProfile(id);
  Future<DeckProfile> duplicateProfile(String id) =>
      streamDeck.duplicateProfile(id);
  Future<SharedProfileCode> encodeSharedProfile(String profileId) =>
      streamDeck.encodeSharedProfile(profileId);
  Future<SharedProfilePreview> previewSharedProfile(String code) =>
      streamDeck.previewSharedProfile(code);
  Future<DeckProfile> importSharedProfile(String code, {String? name}) =>
      streamDeck.importSharedProfile(code, name: name);
  Future<void> sendKeyEvent(String profileId, String buttonId, String state) =>
      streamDeck.sendKeyEvent(profileId, buttonId, state);
  Future<List<DeckProfile>> reorderProfiles(List<String> profileIds) =>
      streamDeck.reorderProfiles(profileIds);
  Future<void> executeDeckAction(String type, Map<String, String> parameters) =>
      streamDeck.executeDeckAction(type, parameters);
  Future<void> pressButton(
    String profileId,
    String buttonId, {
    String gesture = 'tap',
    bool confirmed = false,
  }) => streamDeck.pressButton(
    profileId,
    buttonId,
    gesture: gesture,
    confirmed: confirmed,
  );
  Future<List<int>> exportBackup() => streamDeck.exportBackup();
  Future<BackupRestorePreviewModel> previewBackupImport(List<int> bytes) =>
      streamDeck.previewBackupImport(bytes);
  Future<BackupImportResult> importBackupDetailed(
    List<int> bytes, {
    bool stripPrivileged = false,
  }) =>
      streamDeck.importBackupDetailed(bytes, stripPrivileged: stripPrivileged);
  Future<List<StarterTemplateSummary>> getStarterTemplates() =>
      streamDeck.getStarterTemplates();
  Future<DeckProfile> applyStarterTemplate(String templateId) =>
      streamDeck.applyStarterTemplate(templateId);
  Future<List<ActionSchema>> getActionSchema() => streamDeck.getActionSchema();
  Future<List<FieldOption>> getActionOptions(String optionsSource) =>
      streamDeck.getActionOptions(optionsSource);
  Future<List<FieldOption>> getSteamGames() => streamDeck.getSteamGames();
  Future<String?> getSteamGameIcon(String appId) =>
      streamDeck.getSteamGameIcon(appId);
  Future<List<FieldOption>> getSystemApps() => appsJobs.getSystemApps();
  Future<List<FieldOption>> refreshInstalledApps() =>
      appsJobs.refreshInstalledApps();
  Future<Map<String, dynamic>?> getActionState(String type) async =>
      (await streamDeck.getActionState(type))?.toJson();
  Future<void> executeAction(DeckAction action, {bool confirmed = false}) =>
      streamDeck.executeAction(action, confirmed: confirmed);
  Future<Map<String, int>> getLayout() => streamDeck.getLayout();
  Future<void> saveLayout(int rows, int columns) =>
      streamDeck.saveLayout(rows, columns);

  // ---- Soundboard ----
  Future<List<SoundResult>> searchSounds(String query) =>
      soundboard.searchSounds(query);
  Future<List<SoundResult>> getTrendingSounds() =>
      soundboard.getTrendingSounds();
  Future<void> playSound(String id, String url, String title) =>
      soundboard.playSound(id, url, title);
  Future<void> stopSounds() => soundboard.stopSounds();
  Future<List<Map<String, String>>> getSoundDevices({
    bool throwOnError = false,
  }) async => (await soundboard.getSoundDevices(
    throwOnError: throwOnError,
  )).map((e) => e.toStringMap()).toList();
  Future<Map<String, dynamic>?> getSoundboardConfig({
    bool throwOnError = false,
  }) async => (await soundboard.getSoundboardConfig(
    throwOnError: throwOnError,
  ))?.toJson();
  Future<void> saveSoundboardConfig({
    String? cableDeviceId,
    String? monitorDeviceId,
    bool? monitorEnabled,
    int? volume,
  }) => soundboard.saveSoundboardConfig(
    cableDeviceId: cableDeviceId,
    monitorDeviceId: monitorDeviceId,
    monitorEnabled: monitorEnabled,
    volume: volume,
  );

  // ---- Apps & Jobs ----
  Future<List<AllowedApp>> getApps() => appsJobs.getApps();
  Future<CommandJob> launchApp(
    String appId, {
    required String requestId,
    String? deviceId,
  }) => appsJobs.launchApp(appId, requestId: requestId, deviceId: deviceId);
  Future<CommandJob> killApp(
    String appId, {
    required String requestId,
    required bool confirmed,
    int? processId,
    DateTime? startTimeUtc,
    String? deviceId,
  }) => appsJobs.killApp(
    appId,
    requestId: requestId,
    confirmed: confirmed,
    processId: processId,
    startTimeUtc: startTimeUtc,
    deviceId: deviceId,
  );
  Future<List<CommandJob>> getJobs({String? deviceId, int limit = 50}) =>
      appsJobs.getJobs(deviceId: deviceId, limit: limit);
  Future<void> clearJobs({String? deviceId}) =>
      appsJobs.clearJobs(deviceId: deviceId);

  // ---- Screenshots & Displays ----
  Future<List<DisplayInfo>> getDisplays({String? deviceId}) =>
      stream.getDisplays(deviceId: deviceId);
  Future<bool> getPrivacyMode({String? deviceId}) =>
      stream.getPrivacyMode(deviceId: deviceId);
  Future<bool> setPrivacyMode(bool enabled, {String? deviceId}) =>
      stream.setPrivacyMode(enabled, deviceId: deviceId);
  Future<Map<String, dynamic>> getMicUplinkStatus({String? deviceId}) =>
      stream.getMicUplinkStatus(deviceId: deviceId);
  String buildMicUplinkWebSocketUrl({String? deviceId}) =>
      stream.buildMicUplinkWebSocketUrl(deviceId: deviceId);
  Future<ScreenshotInfo> captureScreenshot({
    required String requestId,
    String? deviceId,
    String? displayId,
  }) => screenshots.captureScreenshot(
    requestId: requestId,
    deviceId: deviceId,
    displayId: displayId,
  );
  Future<Uint8List> getScreenshotBytes(
    String screenshotId, {
    String? deviceId,
  }) => screenshots.getScreenshotBytes(screenshotId, deviceId: deviceId);

  // ---- Transfers ----
  Future<List<TransferItem>> listOutboundTransfers({String? deviceId}) =>
      transfers.listOutboundTransfers(deviceId: deviceId);
  Future<DirectoryBrowseResult> browseDirectory(
    String rootId, {
    String? subPath,
    String? deviceId,
  }) => transfers.browseDirectory(rootId, subPath: subPath, deviceId: deviceId);
  Future<FileDownloadData> downloadNestedFile(
    String relativePath, {
    String rootId = 'outbound',
    String? deviceId,
    int? offset,
    int? length,
    void Function(int receivedBytes, int totalBytes)? onReceiveProgress,
    CancelToken? cancelToken,
  }) => transfers.downloadNestedFile(
    relativePath,
    rootId: rootId,
    deviceId: deviceId,
    offset: offset,
    length: length,
    onReceiveProgress: onReceiveProgress,
    cancelToken: cancelToken,
  );
  Future<FileDownloadData> downloadOutboundFile(
    String fileName, {
    String? deviceId,
    int? offset,
    int? length,
    void Function(int receivedBytes, int totalBytes)? onReceiveProgress,
    CancelToken? cancelToken,
  }) => transfers.downloadOutboundFile(
    fileName,
    deviceId: deviceId,
    offset: offset,
    length: length,
    onReceiveProgress: onReceiveProgress,
    cancelToken: cancelToken,
  );
  Future<DirectoryBrowseItem> createDirectory(
    String rootId, {
    String? subPath,
    required String name,
    String? deviceId,
  }) => transfers.createDirectory(
    rootId,
    subPath: subPath,
    name: name,
    deviceId: deviceId,
  );
  Future<DirectoryBrowseItem> renameItem(
    String rootId, {
    required String relativePath,
    required String newName,
    String? deviceId,
  }) => transfers.renameItem(
    rootId,
    relativePath: relativePath,
    newName: newName,
    deviceId: deviceId,
  );
  Future<void> deleteItem(
    String rootId, {
    required String relativePath,
    String? deviceId,
  }) => transfers.deleteItem(
    rootId,
    relativePath: relativePath,
    deviceId: deviceId,
  );
  Future<FileDownloadData> downloadArchive(
    String rootId, {
    required List<String> paths,
    String? fallbackFileName,
    String? deviceId,
    void Function(int receivedBytes, int totalBytes)? onReceiveProgress,
    CancelToken? cancelToken,
  }) => transfers.downloadArchive(
    rootId,
    paths: paths,
    fallbackFileName: fallbackFileName,
    deviceId: deviceId,
    onReceiveProgress: onReceiveProgress,
    cancelToken: cancelToken,
  );
  Future<Map<String, dynamic>> deleteBatch(
    String rootId, {
    required List<String> paths,
    String? deviceId,
  }) => transfers.deleteBatch(rootId, paths: paths, deviceId: deviceId);
  Future<Map<String, dynamic>> openFileOnPc(
    String rootId, {
    required String relativePath,
    String? deviceId,
  }) => transfers.openFileOnPc(
    rootId,
    relativePath: relativePath,
    deviceId: deviceId,
  );
  Future<Uint8List?> getFileThumbnail(
    String rootId, {
    required String relativePath,
    int maxDimension = 128,
    String? deviceId,
    CancelToken? cancelToken,
  }) => transfers.getFileThumbnail(
    rootId,
    relativePath: relativePath,
    maxDimension: maxDimension,
    deviceId: deviceId,
    cancelToken: cancelToken,
  );
  Future<Map<String, dynamic>> copyBatch(
    String rootId, {
    String? sourceRootId,
    required List<String> paths,
    String? destinationSubPath,
    String conflictPolicy = 'fail',
    String? deviceId,
  }) => transfers.copyBatch(
    rootId,
    sourceRootId: sourceRootId,
    paths: paths,
    destinationSubPath: destinationSubPath,
    conflictPolicy: conflictPolicy,
    deviceId: deviceId,
  );
  Future<Map<String, dynamic>> moveBatch(
    String rootId, {
    String? sourceRootId,
    required List<String> paths,
    String? destinationSubPath,
    String conflictPolicy = 'fail',
    String? deviceId,
  }) => transfers.moveBatch(
    rootId,
    sourceRootId: sourceRootId,
    paths: paths,
    destinationSubPath: destinationSubPath,
    conflictPolicy: conflictPolicy,
    deviceId: deviceId,
  );
  Future<SharePushPayload> pushShareToPhone({
    required String kind,
    String? filePath,
    String? rootId,
    String? relativePath,
    String? url,
    String? deviceId,
  }) => transfers.pushShareToPhone(
    kind: kind,
    filePath: filePath,
    rootId: rootId,
    relativePath: relativePath,
    url: url,
    deviceId: deviceId,
  );
  Future<FileDownloadData> downloadPushedFile(
    String token, {
    String? fileName,
    String? deviceId,
    CancelToken? cancelToken,
  }) => transfers.downloadPushedFile(
    token,
    fileName: fileName,
    deviceId: deviceId,
    cancelToken: cancelToken,
  );
  Future<void> acknowledgeSharePush(
    String pushId, {
    String? deviceId,
    CancelToken? cancelToken,
  }) => transfers.acknowledgeSharePush(
    pushId,
    deviceId: deviceId,
    cancelToken: cancelToken,
  );
  Future<List<DestinationFolder>> listDestinations() =>
      transfers.listDestinations();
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
  }) => transfers.uploadInboundFile(
    fileName: fileName,
    bytes: bytes,
    expectedSha256: expectedSha256,
    requestId: requestId,
    deviceId: deviceId,
    rootId: rootId,
    conflictPolicy: conflictPolicy,
    subPath: subPath,
    onSendProgress: onSendProgress,
    cancelToken: cancelToken,
  );
  Future<ChunkUploadResponse> uploadStream({
    required String sessionId,
    required String deviceId,
    required String fileName,
    required int length,
    required Stream<List<int>> Function(int start, int end) openRead,
    required String rootId,
    required CancelToken cancelToken,
    int confirmedOffset = 0,
    String? conflictPolicy,
    String? subPath,
    void Function(int confirmed)? onProgress,
    void Function(UploadPhase phase)? onPhase,
  }) => transfers.uploadStream(
    sessionId: sessionId,
    deviceId: deviceId,
    fileName: fileName,
    length: length,
    openRead: openRead,
    rootId: rootId,
    cancelToken: cancelToken,
    confirmedOffset: confirmedOffset,
    conflictPolicy: conflictPolicy,
    subPath: subPath,
    onProgress: onProgress,
    onPhase: onPhase,
  );
  Future<void> cancelStreamUpload(String sessionId, String deviceId) =>
      transfers.cancelStreamUpload(sessionId, deviceId);
  Future<ChunkUploadResponse> uploadFileResumable({
    required String fileName,
    required Uint8List bytes,
    String? uploadId,
    int chunkSize = 4 * 1024 * 1024,
    void Function(int sentBytes, int totalBytes)? onProgress,
    String? expectedSha256,
    String? rootId,
    String? requestId,
    String? deviceId,
    String? subPath,
    CancelToken? cancelToken,
  }) => transfers.uploadFileResumable(
    fileName: fileName,
    bytes: bytes,
    uploadId: uploadId,
    chunkSize: chunkSize,
    onProgress: onProgress,
    expectedSha256: expectedSha256,
    rootId: rootId,
    requestId: requestId,
    deviceId: deviceId,
    subPath: subPath,
    cancelToken: cancelToken,
  );

  // ---- Diagnostics ----
  Future<List<WindowsServiceItem>> getServices({List<String>? names}) =>
      diagnostics.getServices(names: names);
  Future<TopProcessesData> getTopProcesses({int count = 5}) =>
      diagnostics.getTopProcesses(count: count);
  Future<ProcessTerminateResult> terminateProcess({
    required int pid,
    required String requestId,
    String mode = 'graceful',
    DateTime? expectedStartTimeUtc,
    bool confirmed = true,
  }) => diagnostics.terminateProcess(
    pid: pid,
    requestId: requestId,
    mode: mode,
    expectedStartTimeUtc: expectedStartTimeUtc,
    confirmed: confirmed,
  );
  Future<PingResult> ping() => diagnostics.ping();
  Future<PcNetworkDiagnosticsReport?> getNetworkDiagnostics({
    Duration? timeout,
  }) => diagnostics.getNetworkDiagnostics(timeout: timeout);
  Future<PcServerLogsResponse?> getServerLogs({
    int limit = 200,
    String? minLevel,
    bool sanitize = true,
    Duration? timeout,
  }) => diagnostics.getServerLogs(
    limit: limit,
    minLevel: minLevel,
    sanitize: sanitize,
    timeout: timeout,
  );

  // ---- Routines ----
  Future<List<RoutineDefinitionData>> getRoutines() =>
      routinesClient.getRoutines();
  Future<RoutineDefinitionData> saveRoutine(RoutineDefinitionData routine) =>
      routinesClient.saveRoutine(routine);
  Future<void> deleteRoutine(String id) => routinesClient.deleteRoutine(id);
  Future<RoutineExecutionResult> executeRoutine(
    String id, {
    bool confirmed = true,
    String? deviceId,
  }) => routinesClient.executeRoutine(
    id,
    confirmed: confirmed,
    deviceId: deviceId,
  );

  // ---- Power ----
  Future<NetworkWakeInfo> getWakeInfo() => power.getWakeInfo();
  Future<PowerActionResult> executePowerAction({
    required String action,
    required bool confirmed,
    String? requestId,
    String? deviceId,
    int? delaySeconds,
    bool replaceExisting = false,
  }) => power.executePowerAction(
    action: action,
    confirmed: confirmed,
    requestId: requestId,
    deviceId: deviceId,
    delaySeconds: delaySeconds,
    replaceExisting: replaceExisting,
  );
  Future<ScheduledPowerAction> getPowerSchedule() => power.getPowerSchedule();
  Future<CancelScheduledPowerActionResult> cancelPowerSchedule({
    String? scheduleId,
    String? requestId,
  }) => power.cancelPowerSchedule(scheduleId: scheduleId, requestId: requestId);
  Future<LidPowerPolicyStatus> getLidPolicyStatus() =>
      power.getLidPolicyStatus();
  Future<LidPowerPolicyStatus> setLidPolicy({
    required bool keepAwakeOnAc,
    required bool confirmed,
    String? requestId,
  }) => power.setLidPolicy(
    keepAwakeOnAc: keepAwakeOnAc,
    confirmed: confirmed,
    requestId: requestId,
  );

  // ---- Display Control ----
  Future<DisplayControlState> getDisplayState() => display.getDisplayState();
  Future<DisplayControlResult> setDisplayBrightness({
    required String monitorId,
    required int brightness,
    String? requestId,
  }) => display.setBrightness(
    monitorId: monitorId,
    brightness: brightness,
    requestId: requestId,
  );
  Future<DisplayControlResult> setDisplayMode({
    required String mode,
    String? requestId,
  }) => display.setDisplayMode(mode: mode, requestId: requestId);
  Future<DisplayControlResult> setDisplayContrast({
    required String monitorId,
    required int contrast,
    String? requestId,
  }) => display.setContrast(
    monitorId: monitorId,
    contrast: contrast,
    requestId: requestId,
  );
  Future<DisplayControlResult> setDisplayInputSource({
    required String monitorId,
    String? inputSource,
    int? inputCode,
    String? requestId,
  }) => display.setInputSource(
    monitorId: monitorId,
    inputSource: inputSource,
    inputCode: inputCode,
    requestId: requestId,
  );

  // ---- Security & Updates ----
  Future<List<DevicePermissionModel>> getSecurityDevices() =>
      security.getSecurityDevices();
  Future<DevicePermissionModel> setDeviceRole(String deviceId, String role) =>
      security.setDeviceRole(deviceId, role);
  Future<List<PairedDeviceModel>> getPairedDevices() =>
      security.getPairedDevices();
  Future<void> revokePairedDevice(String deviceId) =>
      security.revokePairedDevice(deviceId);
  Future<List<SecurityAuditEntryModel>> getSecurityAudit({int limit = 100}) =>
      security.getSecurityAudit(limit: limit);
  Future<ScriptsPolicyModel> getScriptsPolicy() => security.getScriptsPolicy();
  Future<EncryptedBackupEnvelopeModel> exportEncryptedBackup(
    String passphrase,
  ) => security.exportEncryptedBackup(passphrase);
  Future<EncryptedBackupRestoreResultModel> restoreEncryptedBackup(
    EncryptedBackupEnvelopeModel envelope,
    String passphrase, {
    bool stripPrivileged = false,
  }) => security.restoreEncryptedBackup(
    envelope,
    passphrase,
    stripPrivileged: stripPrivileged,
  );
  Future<BackupRestorePreviewModel> previewEncryptedBackupRestore(
    EncryptedBackupEnvelopeModel envelope,
    String passphrase,
  ) => security.previewEncryptedBackupRestore(envelope, passphrase);
  Future<LocalBackupCatalogModel> getLocalBackupCatalog() =>
      security.getLocalBackupCatalog();
  Future<LocalBackupScheduleSettingsModel> updateLocalBackupSettings(
    LocalBackupScheduleSettingsModel settings,
  ) => security.updateLocalBackupSettings(settings);
  Future<LocalBackupSnapshotModel> triggerLocalBackup({String? note}) =>
      security.triggerLocalBackup(note: note);
  Future<LocalBackupSnapshotModel> setLocalBackupPinned(
    String snapshotId,
    bool isPinned,
  ) => security.setLocalBackupPinned(snapshotId, isPinned);
  Future<void> deleteLocalBackup(String snapshotId) =>
      security.deleteLocalBackup(snapshotId);
  Future<BackupRestorePreviewModel> previewLocalBackupRestore(
    String snapshotId,
  ) => security.previewLocalBackupRestore(snapshotId);
  Future<EncryptedBackupRestoreResultModel> restoreLocalBackup(
    String snapshotId, {
    bool stripPrivileged = false,
  }) =>
      security.restoreLocalBackup(snapshotId, stripPrivileged: stripPrivileged);
  Future<EncryptedBackupRestoreResultModel> rollbackLocalBackup({
    String? snapshotId,
    bool stripPrivileged = false,
  }) => security.rollbackLocalBackup(
    snapshotId: snapshotId,
    stripPrivileged: stripPrivileged,
  );
  Future<UpdateStatusModel> getUpdateStatus() => security.getUpdateStatus();
  Future<SystemStabilityModel> getSystemStability() =>
      security.getSystemStability();

  // ---- Remote Input ----
  Future<RemoteControlSessionInfo> startRemoteInputSession({
    String? deviceId,
  }) => remoteInput.startRemoteInputSession(deviceId: deviceId);
  Future<void> endRemoteInputSession({String? deviceId}) =>
      remoteInput.endRemoteInputSession(deviceId: deviceId);
  Future<void> sendMouseMove(double dx, double dy, {String? deviceId}) =>
      remoteInput.sendMouseMove(dx, dy, deviceId: deviceId);
  Future<void> sendMouseClick(
    String button, {
    String action = 'click',
    double? normalizedX,
    double? normalizedY,
    String? deviceId,
    String? displayId,
  }) => remoteInput.sendMouseClick(
    button,
    action: action,
    normalizedX: normalizedX,
    normalizedY: normalizedY,
    deviceId: deviceId,
    displayId: displayId,
  );
  Future<void> sendMouseScroll(int deltaX, int deltaY, {String? deviceId}) =>
      remoteInput.sendMouseScroll(deltaX, deltaY, deviceId: deviceId);
  Future<void> sendKeyInput(String key, {String? deviceId}) =>
      remoteInput.sendKeyInput(key, deviceId: deviceId);
  Future<void> sendTextInput(String text, {String? deviceId}) =>
      remoteInput.sendTextInput(text, deviceId: deviceId);

  // ---- Clipboard ----
  Future<ClipboardPayload> getClipboardText() => clipboard.getClipboardText();
  Future<ClipboardWriteResult> setClipboardText(
    String text, {
    bool openUrl = false,
  }) => clipboard.setClipboardText(text, openUrl: openUrl);
  Future<ClipboardImagePayload?> getClipboardImage() =>
      clipboard.getClipboardImage();
  Future<ClipboardImageWriteResult> setClipboardImage(
    Uint8List bytes, {
    String mimeType = 'image/png',
  }) => clipboard.setClipboardImage(bytes, mimeType: mimeType);
  Future<ClipboardHistorySnapshot> getClipboardHistory() =>
      clipboard.getClipboardHistory();
  Future<Uint8List?> getClipboardHistoryImage(
    String entryId, {
    int? maxDimension,
  }) => clipboard.getClipboardHistoryImage(entryId, maxDimension: maxDimension);
  Future<ClipboardHistoryRestoreResult> restoreClipboardHistoryEntry(
    String entryId,
  ) => clipboard.restoreClipboardHistoryEntry(entryId);
  Future<int> clearClipboardHistory() => clipboard.clearClipboardHistory();

  // ---- Pairing ----
  Future<PairingSession> createPairingSession() =>
      pairing.createPairingSession();
  Future<PairingSessionStatus> getPairingSessionStatus(String sessionId) =>
      pairing.getPairingSessionStatus(sessionId);

  // ---- Notification Mirroring ----
  Future<MirroredNotificationResult> mirrorNotification(
    MirroredNotificationPayload payload,
  ) => notifications.mirrorNotification(payload);
  Future<NotificationMirrorStatus> getMirrorStatus() =>
      notifications.getMirrorStatus();

  // ---- Call Audio Policy ----
  Future<CallStateEventResult> sendCallState(CallStateEventPayload payload) =>
      callAudio.sendCallState(payload);
  Future<CallAudioPolicyState> getCallAudioState() =>
      callAudio.getCallAudioState();
  Future<CallStateEventResult> resumeCallAudio() => callAudio.resumeCallAudio();
  Future<CallStateEventResult> dismissCallAudio() =>
      callAudio.dismissCallAudio();

  // ---- Variables ----
  Future<List<UserVariableModel>> getVariables() => variables.getVariables();
  Future<UserVariableModel> upsertVariable({
    required String name,
    required String type,
    required String value,
    String? initialValue,
  }) => variables.upsertVariable(
    name: name,
    type: type,
    value: value,
    initialValue: initialValue,
  );
  Future<void> deleteVariable(String name) => variables.deleteVariable(name);

  // ---- Windows ----
  Future<List<DesktopWindow>> getWindows() => windows.getWindows();
  Future<WindowActionResult> performWindowAction({
    required int handle,
    required String action,
    bool confirmed = false,
  }) => windows.performWindowAction(
    handle: handle,
    action: action,
    confirmed: confirmed,
  );
}

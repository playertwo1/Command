/// Estado do Discord (`GET /api/discord/state`, `POST /api/discord/connect`).
class DiscordState {
  final bool configured;
  final String? clientId;
  final bool connected;
  final bool mute;
  final bool deaf;
  final String? channelId;
  final String? channelName;
  final double? inputVolume;
  final double? outputVolume;
  final String? voiceMode;
  final List<Map<String, dynamic>> participants;
  final Map<String, dynamic> raw;

  const DiscordState({
    this.configured = false,
    this.clientId,
    this.connected = false,
    this.mute = false,
    this.deaf = false,
    this.channelId,
    this.channelName,
    this.inputVolume,
    this.outputVolume,
    this.voiceMode,
    this.participants = const [],
    this.raw = const {},
  });

  factory DiscordState.fromJson(Map<String, dynamic> json) {
    final rawParticipants = json['participants'];
    final participants = rawParticipants is List
        ? rawParticipants
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList()
        : const <Map<String, dynamic>>[];
    return DiscordState(
      configured: json['configured'] == true,
      clientId: json['clientId']?.toString(),
      connected: json['connected'] == true,
      mute: json['mute'] == true,
      deaf: json['deaf'] == true,
      channelId: json['channelId']?.toString(),
      channelName: json['channelName']?.toString(),
      inputVolume: (json['inputVolume'] as num?)?.toDouble(),
      outputVolume: (json['outputVolume'] as num?)?.toDouble(),
      voiceMode: json['voiceMode']?.toString(),
      participants: participants,
      raw: Map<String, dynamic>.unmodifiable(json),
    );
  }

  Map<String, dynamic> toJson() {
    if (raw.isNotEmpty) return Map<String, dynamic>.from(raw);
    return <String, dynamic>{
      'configured': configured,
      if (clientId != null) 'clientId': clientId,
      'connected': connected,
      'mute': mute,
      'deaf': deaf,
      if (channelId != null) 'channelId': channelId,
      if (channelName != null) 'channelName': channelName,
      if (inputVolume != null) 'inputVolume': inputVolume,
      if (outputVolume != null) 'outputVolume': outputVolume,
      if (voiceMode != null) 'voiceMode': voiceMode,
      'participants': participants,
    };
  }
}

/// Servidor (guild) do Discord (`GET /api/discord/guilds`).
class DiscordGuild {
  final String id;
  final String name;

  const DiscordGuild({
    required this.id,
    required this.name,
  });

  factory DiscordGuild.fromJson(Map<String, dynamic> json) {
    return DiscordGuild(
      id: '${json['id']}',
      name: '${json['name'] ?? ''}',
    );
  }

  Map<String, String> toStringMap() => {'id': id, 'name': name};

  Map<String, dynamic> toJson() => {'id': id, 'name': name};
}

/// Canal de voz do Discord (`GET /api/discord/channels/{guildId}`).
class DiscordChannel {
  final String id;
  final String name;

  const DiscordChannel({
    required this.id,
    required this.name,
  });

  factory DiscordChannel.fromJson(Map<String, dynamic> json) {
    return DiscordChannel(
      id: '${json['id']}',
      name: '${json['name'] ?? ''}',
    );
  }

  Map<String, String> toStringMap() => {'id': id, 'name': name};

  Map<String, dynamic> toJson() => {'id': id, 'name': name};
}

/// Som da soundboard nativa do Discord (`GET /api/discord/soundboard-sounds`).
class DiscordSoundboardSound {
  final String soundId;
  final String name;
  final String guildId;
  final String emojiName;

  const DiscordSoundboardSound({
    required this.soundId,
    required this.name,
    this.guildId = '',
    this.emojiName = '',
  });

  factory DiscordSoundboardSound.fromJson(Map<String, dynamic> json) {
    return DiscordSoundboardSound(
      soundId: '${json['soundId'] ?? ''}',
      name: '${json['name'] ?? ''}',
      guildId: '${json['guildId'] ?? ''}',
      emojiName: '${json['emojiName'] ?? ''}',
    );
  }

  Map<String, String> toStringMap() => {
        'soundId': soundId,
        'name': name,
        'guildId': guildId,
        'emojiName': emojiName,
      };

  Map<String, dynamic> toJson() => toStringMap();
}

/// Estado do OBS Studio (`GET /api/obs/state`, `POST /api/obs/connect`).
class ObsState {
  final bool connected;
  final String? currentScene;
  final bool recording;
  final bool recordPaused;
  final bool streaming;
  final bool virtualCam;
  final bool replayBuffer;
  final List<String> scenes;
  final List<Map<String, dynamic>> audioInputs;
  final Map<String, dynamic> raw;

  const ObsState({
    this.connected = false,
    this.currentScene,
    this.recording = false,
    this.recordPaused = false,
    this.streaming = false,
    this.virtualCam = false,
    this.replayBuffer = false,
    this.scenes = const [],
    this.audioInputs = const [],
    this.raw = const {},
  });

  factory ObsState.fromJson(Map<String, dynamic> json) {
    final rawScenes = json['scenes'];
    final scenes = rawScenes is List
        ? rawScenes.map((e) => '$e').toList()
        : const <String>[];
    final rawInputs = json['audioInputs'];
    final audioInputs = rawInputs is List
        ? rawInputs
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList()
        : const <Map<String, dynamic>>[];
    return ObsState(
      connected: json['connected'] == true,
      currentScene: json['currentScene']?.toString(),
      recording: json['recording'] == true,
      recordPaused: json['recordPaused'] == true,
      streaming: json['streaming'] == true,
      virtualCam: json['virtualCam'] == true,
      replayBuffer: json['replayBuffer'] == true,
      scenes: scenes,
      audioInputs: audioInputs,
      raw: Map<String, dynamic>.unmodifiable(json),
    );
  }

  Map<String, dynamic> toJson() {
    if (raw.isNotEmpty) return Map<String, dynamic>.from(raw);
    return <String, dynamic>{
      'connected': connected,
      if (currentScene != null) 'currentScene': currentScene,
      'recording': recording,
      'recordPaused': recordPaused,
      'streaming': streaming,
      'virtualCam': virtualCam,
      'replayBuffer': replayBuffer,
      'scenes': scenes,
      'audioInputs': audioInputs,
    };
  }
}

/// Dispositivo Tuya dentro do estado do plugin (`devices[]`).
class TuyaDevice {
  final String id;
  final String name;
  final String category;
  final String? productName;
  final String? homeId;
  final String? homeName;
  final String? roomId;
  final String? roomName;
  final bool online;
  final String? icon;
  final Map<String, dynamic> status;
  final Map<String, dynamic> functions;
  final Map<String, dynamic> raw;

  const TuyaDevice({
    required this.id,
    required this.name,
    this.category = '',
    this.productName,
    this.homeId,
    this.homeName,
    this.roomId,
    this.roomName,
    this.online = false,
    this.icon,
    this.status = const {},
    this.functions = const {},
    this.raw = const {},
  });

  factory TuyaDevice.fromJson(Map<String, dynamic> json) {
    return TuyaDevice(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      category: json['category']?.toString() ?? '',
      productName: json['productName']?.toString(),
      homeId: json['homeId']?.toString(),
      homeName: json['homeName']?.toString(),
      roomId: json['roomId']?.toString(),
      roomName: json['roomName']?.toString(),
      online: json['online'] == true,
      icon: json['icon']?.toString(),
      status: json['status'] is Map
          ? Map<String, dynamic>.from(json['status'] as Map)
          : const {},
      functions: json['functions'] is Map
          ? Map<String, dynamic>.from(json['functions'] as Map)
          : const {},
      raw: Map<String, dynamic>.unmodifiable(json),
    );
  }

  Map<String, dynamic> toJson() {
    if (raw.isNotEmpty) return Map<String, dynamic>.from(raw);
    return <String, dynamic>{
      'id': id,
      'name': name,
      'category': category,
      if (productName != null) 'productName': productName,
      if (homeId != null) 'homeId': homeId,
      if (homeName != null) 'homeName': homeName,
      if (roomId != null) 'roomId': roomId,
      if (roomName != null) 'roomName': roomName,
      'online': online,
      if (icon != null) 'icon': icon,
      'status': status,
      'functions': functions,
    };
  }
}

/// Estado do plugin Tuya (`GET /api/tuya/state`, refresh, revoke).
class TuyaState {
  final bool connected;
  final bool push;
  final bool paired;
  final String? userCode;
  final Map<String, dynamic> buttons;
  final List<TuyaDevice> devices;
  final Map<String, dynamic> raw;

  const TuyaState({
    this.connected = false,
    this.push = false,
    this.paired = false,
    this.userCode,
    this.buttons = const {},
    this.devices = const [],
    this.raw = const {},
  });

  factory TuyaState.fromJson(Map<String, dynamic> json) {
    final rawDevices = json['devices'];
    final devices = rawDevices is List
        ? rawDevices
            .whereType<Map>()
            .map((e) => TuyaDevice.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : const <TuyaDevice>[];
    return TuyaState(
      connected: json['connected'] == true,
      push: json['push'] == true,
      paired: json['paired'] == true,
      userCode: json['userCode']?.toString(),
      buttons: json['buttons'] is Map
          ? Map<String, dynamic>.from(json['buttons'] as Map)
          : const {},
      devices: devices,
      raw: Map<String, dynamic>.unmodifiable(json),
    );
  }

  Map<String, dynamic> toJson() {
    if (raw.isNotEmpty) return Map<String, dynamic>.from(raw);
    return <String, dynamic>{
      'connected': connected,
      'push': push,
      'paired': paired,
      if (userCode != null) 'userCode': userCode,
      'buttons': buttons,
      'devices': devices.map((d) => d.toJson()).toList(),
    };
  }
}

/// Resposta do passo 1 de pareamento Tuya (`POST /api/tuya/pair/start`).
class TuyaPairingStartResult {
  final String qrPayload;
  final String qrPng;
  final int expiresInSeconds;
  final Map<String, dynamic> raw;

  const TuyaPairingStartResult({
    this.qrPayload = '',
    this.qrPng = '',
    this.expiresInSeconds = 120,
    this.raw = const {},
  });

  factory TuyaPairingStartResult.fromJson(Map<String, dynamic> json) {
    return TuyaPairingStartResult(
      qrPayload: json['qrPayload']?.toString() ?? '',
      qrPng: json['qrPng']?.toString() ?? '',
      expiresInSeconds: (json['expiresInSeconds'] as num?)?.toInt() ?? 120,
      raw: Map<String, dynamic>.unmodifiable(json),
    );
  }

  Map<String, dynamic> toJson() {
    if (raw.isNotEmpty) return Map<String, dynamic>.from(raw);
    return <String, dynamic>{
      'qrPayload': qrPayload,
      'qrPng': qrPng,
      'expiresInSeconds': expiresInSeconds,
    };
  }
}

/// Resumo de uma integração na listagem (`GET /api/integrations`).
class IntegrationSummary {
  final String name;
  final String title;
  final bool connected;
  final String? account;

  const IntegrationSummary({
    required this.name,
    this.title = '',
    this.connected = false,
    this.account,
  });

  factory IntegrationSummary.fromJson(Map<String, dynamic> json) {
    return IntegrationSummary(
      name: json['name']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      connected: json['connected'] == true,
      account: json['account']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'title': title,
        'connected': connected,
        if (account != null) 'account': account,
      };
}

/// Status de uma integração com conta (`GET/POST/DELETE /api/integrations/{name}`).
class AccountIntegrationStatus {
  final bool connected;
  final bool configured;
  final String? account;
  final String? message;
  final bool loginPending;
  final String? userCode;
  final String? verificationUri;
  final Map<String, String> fields;
  final String? redirectUri;

  const AccountIntegrationStatus({
    this.connected = false,
    this.configured = false,
    this.account,
    this.message,
    this.loginPending = false,
    this.userCode,
    this.verificationUri,
    this.fields = const {},
    this.redirectUri,
  });

  factory AccountIntegrationStatus.fromJson(Map<String, dynamic> json) {
    final rawFields = json['fields'];
    final fields = <String, String>{};
    if (rawFields is Map) {
      rawFields.forEach((k, v) {
        if (k != null && v != null) {
          fields[k.toString()] = v.toString();
        }
      });
    }
    return AccountIntegrationStatus(
      connected: json['connected'] == true,
      configured: json['configured'] == true,
      account: json['account']?.toString(),
      message: json['message']?.toString(),
      loginPending: json['loginPending'] == true,
      userCode: json['userCode']?.toString(),
      verificationUri: json['verificationUri']?.toString(),
      fields: Map<String, String>.unmodifiable(fields),
      redirectUri: json['redirectUri']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'connected': connected,
        'configured': configured,
        if (account != null) 'account': account,
        if (message != null) 'message': message,
        'loginPending': loginPending,
        if (userCode != null) 'userCode': userCode,
        if (verificationUri != null) 'verificationUri': verificationUri,
        'fields': fields,
        if (redirectUri != null) 'redirectUri': redirectUri,
      };
}

import 'dart:typed_data';

class TransferItem {
  final String name;
  final int sizeBytes;
  final String sha256;
  final DateTime modifiedAtUtc;

  TransferItem({
    required this.name,
    required this.sizeBytes,
    required this.sha256,
    required this.modifiedAtUtc,
  });

  String get fileName => name;
  String get checksumSha256 => sha256;

  factory TransferItem.fromJson(Map<String, dynamic> json) {
    return TransferItem(
      name: json['name'] as String? ?? json['fileName'] as String? ?? '',
      sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
      sha256:
          json['sha256'] as String? ?? json['checksumSha256'] as String? ?? '',
      modifiedAtUtc: json['modifiedAtUtc'] != null
          ? DateTime.tryParse(json['modifiedAtUtc'].toString())?.toUtc() ??
                DateTime.now().toUtc()
          : DateTime.now().toUtc(),
    );
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'sizeBytes': sizeBytes,
    'sha256': sha256,
    'modifiedAtUtc': modifiedAtUtc.toIso8601String(),
  };

  String get formattedSize {
    if (sizeBytes < 1024) return '$sizeBytes B';
    if (sizeBytes < 1024 * 1024) {
      return '${(sizeBytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

class UploadTransferResult {
  final bool success;
  final String? message;
  final TransferItem? item;

  const UploadTransferResult({required this.success, this.message, this.item});
}

/// Pasta de destino nomeada cadastrada no PC. O caminho real nunca chega ao celular.
class DestinationFolder {
  final String id;
  final String name;
  final String icon;

  const DestinationFolder({
    required this.id,
    required this.name,
    required this.icon,
  });

  factory DestinationFolder.fromJson(Map<String, dynamic> json) =>
      DestinationFolder(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        icon: json['icon'] as String? ?? 'folder',
      );
}

class FileDownloadData {
  final String fileName;
  final Uint8List bytes;
  final String checksumSha256;

  const FileDownloadData({
    required this.fileName,
    required this.bytes,
    required this.checksumSha256,
  });
}

class DirectoryBrowseItem {
  final String name;
  final String relativePath;
  final int sizeBytes;
  final DateTime modifiedAtUtc;
  final String extension;
  final bool isDirectory;

  const DirectoryBrowseItem({
    required this.name,
    required this.relativePath,
    required this.sizeBytes,
    required this.modifiedAtUtc,
    required this.extension,
    required this.isDirectory,
  });

  factory DirectoryBrowseItem.fromJson(Map<String, dynamic> json) {
    return DirectoryBrowseItem(
      name: json['name'] as String? ?? '',
      relativePath: json['relativePath'] as String? ?? '',
      sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
      modifiedAtUtc: json['modifiedAtUtc'] != null
          ? DateTime.tryParse(json['modifiedAtUtc'].toString())?.toUtc() ??
                DateTime.now().toUtc()
          : DateTime.now().toUtc(),
      extension: json['extension'] as String? ?? '',
      isDirectory: json['isDirectory'] as bool? ?? false,
    );
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'relativePath': relativePath,
    'sizeBytes': sizeBytes,
    'modifiedAtUtc': modifiedAtUtc.toIso8601String(),
    'extension': extension,
    'isDirectory': isDirectory,
  };

  String get formattedSize {
    if (isDirectory) return '';
    if (sizeBytes < 1024) return '$sizeBytes B';
    if (sizeBytes < 1024 * 1024) {
      return '${(sizeBytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

class DirectoryBrowseResult {
  final String rootId;
  final String currentPath;
  final List<DirectoryBrowseItem> items;

  const DirectoryBrowseResult({
    required this.rootId,
    required this.currentPath,
    required this.items,
  });

  factory DirectoryBrowseResult.fromJson(Map<String, dynamic> json) {
    final list = json['items'] as List<dynamic>? ?? [];
    return DirectoryBrowseResult(
      rootId: json['rootId'] as String? ?? '',
      currentPath: json['currentPath'] as String? ?? '',
      items: list
          .map((e) => DirectoryBrowseItem.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }
}

class ChunkUploadResponse {
  final bool success;
  final String errorCode;
  final String errorMessage;
  final String uploadId;
  final String fileName;
  final int bytesReceived;
  final bool isComplete;

  /// A sessão usa digest tardio: o SHA-256 só é entregue na finalização.
  final bool lateDigest;

  /// Todos os bytes foram recebidos; falta finalizar com o digest.
  final bool awaitingDigest;
  final TransferItem? item;

  const ChunkUploadResponse({
    required this.success,
    this.errorCode = '',
    this.errorMessage = '',
    this.uploadId = '',
    this.fileName = '',
    this.bytesReceived = 0,
    this.isComplete = false,
    this.lateDigest = false,
    this.awaitingDigest = false,
    this.item,
  });

  factory ChunkUploadResponse.fromJson(Map<String, dynamic> json) {
    return ChunkUploadResponse(
      success: json['success'] as bool? ?? false,
      errorCode: json['errorCode'] as String? ?? '',
      errorMessage: json['errorMessage'] as String? ?? '',
      uploadId: json['uploadId'] as String? ?? '',
      fileName: json['fileName'] as String? ?? '',
      bytesReceived: (json['bytesReceived'] as num?)?.toInt() ?? 0,
      isComplete: json['isComplete'] as bool? ?? false,
      lateDigest: json['lateDigest'] as bool? ?? false,
      awaitingDigest: json['awaitingDigest'] as bool? ?? false,
      item: json['item'] != null
          ? TransferItem.fromJson(json['item'] as Map<String, dynamic>)
          : null,
    );
  }
}

class ResumableUploadStatus {
  final bool exists;
  final String uploadId;
  final String fileName;
  final int bytesReceived;
  final int totalSize;
  final bool isComplete;

  const ResumableUploadStatus({
    required this.exists,
    required this.uploadId,
    required this.fileName,
    required this.bytesReceived,
    required this.totalSize,
    required this.isComplete,
  });

  factory ResumableUploadStatus.fromJson(Map<String, dynamic> json) {
    return ResumableUploadStatus(
      exists: json['exists'] as bool? ?? false,
      uploadId: json['uploadId'] as String? ?? '',
      fileName: json['fileName'] as String? ?? '',
      bytesReceived: (json['bytesReceived'] as num?)?.toInt() ?? 0,
      totalSize: (json['totalSize'] as num?)?.toInt() ?? 0,
      isComplete: json['isComplete'] as bool? ?? false,
    );
  }
}

class SharePushFileItem {
  final String fileName;
  final int sizeBytes;
  final String sha256;
  final String token;

  const SharePushFileItem({
    required this.fileName,
    required this.sizeBytes,
    required this.sha256,
    required this.token,
  });

  factory SharePushFileItem.fromJson(Map<String, dynamic> json) {
    final rawSize = json['sizeBytes'] ?? json['SizeBytes'];
    return SharePushFileItem(
      fileName: (json['fileName'] ?? json['FileName'] ?? '').toString(),
      sizeBytes: rawSize is num ? rawSize.toInt() : 0,
      sha256: (json['sha256'] ?? json['Sha256'] ?? '').toString(),
      token: (json['token'] ?? json['Token'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() => {
    'fileName': fileName,
    'sizeBytes': sizeBytes,
    'sha256': sha256,
    'token': token,
  };
}

class SharePushPayload {
  final String pushId;
  final String kind;
  final String? fileName;
  final int? sizeBytes;
  final String? sha256;
  final String? token;
  final String? url;
  final List<SharePushFileItem> files;
  final String senderHost;
  final DateTime? expiresAtUtc;

  const SharePushPayload({
    required this.pushId,
    required this.kind,
    this.fileName,
    this.sizeBytes,
    this.sha256,
    this.token,
    this.url,
    this.files = const [],
    this.senderHost = '',
    this.expiresAtUtc,
  });

  bool get isFile => kind == 'file';
  bool get isFileBatch => kind == 'file_batch';
  bool get isUrl => kind == 'url';

  int get totalSizeBytes {
    if (isFileBatch) {
      if (sizeBytes != null) return sizeBytes!;
      return files.fold<int>(0, (sum, item) => sum + item.sizeBytes);
    }
    return sizeBytes ?? 0;
  }

  bool get hasValidHttpUrl {
    final raw = url?.trim();
    if (raw == null || raw.isEmpty) return false;
    final uri = Uri.tryParse(raw);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return false;
    final scheme = uri.scheme.toLowerCase();
    return scheme == 'http' || scheme == 'https';
  }

  String get formattedSize {
    final bytes = totalSizeBytes;
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  factory SharePushPayload.fromJson(Map<String, dynamic> json) {
    final rawKind = (json['kind'] ?? json['Kind'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    final rawExpires = json['expiresAtUtc'] ?? json['ExpiresAtUtc'];
    final rawFiles = json['files'] ?? json['Files'];
    final parsedFiles = <SharePushFileItem>[];
    if (rawFiles is List) {
      for (final entry in rawFiles) {
        if (entry is Map) {
          parsedFiles.add(
            SharePushFileItem.fromJson(Map<String, dynamic>.from(entry)),
          );
        }
      }
    }
    return SharePushPayload(
      pushId: (json['pushId'] ?? json['PushId'] ?? '').toString().trim(),
      kind: rawKind,
      fileName: (json['fileName'] ?? json['FileName'])?.toString(),
      sizeBytes: (json['sizeBytes'] ?? json['SizeBytes']) is num
          ? ((json['sizeBytes'] ?? json['SizeBytes']) as num).toInt()
          : null,
      sha256: (json['sha256'] ?? json['Sha256'])?.toString(),
      token: (json['token'] ?? json['Token'])?.toString(),
      url: (json['url'] ?? json['Url'])?.toString(),
      files: parsedFiles,
      senderHost: (json['senderHost'] ?? json['SenderHost'] ?? '')
          .toString()
          .trim(),
      expiresAtUtc: rawExpires != null
          ? DateTime.tryParse(rawExpires.toString())?.toUtc()
          : null,
    );
  }

  Map<String, dynamic> toJson() => {
    'pushId': pushId,
    'kind': kind,
    if (fileName != null) 'fileName': fileName,
    if (sizeBytes != null) 'sizeBytes': sizeBytes,
    if (sha256 != null) 'sha256': sha256,
    if (token != null) 'token': token,
    if (url != null) 'url': url,
    if (files.isNotEmpty) 'files': files.map((f) => f.toJson()).toList(),
    'senderHost': senderHost,
    if (expiresAtUtc != null) 'expiresAtUtc': expiresAtUtc!.toIso8601String(),
  };
}

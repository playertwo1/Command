/// Model for an open Windows desktop window returned by `/api/windows`.
class DesktopWindowInfo {
  final int handle;
  final String title;
  final String processName;
  final int processId;
  final bool isMinimized;
  final bool isForeground;

  const DesktopWindowInfo({
    required this.handle,
    required this.title,
    required this.processName,
    required this.processId,
    this.isMinimized = false,
    this.isForeground = false,
  });

  factory DesktopWindowInfo.fromJson(Map<String, dynamic> json) {
    return DesktopWindowInfo(
      handle: (json['handle'] as num?)?.toInt() ?? 0,
      title: (json['title'] as String?) ?? '',
      processName: (json['processName'] as String?) ?? '',
      processId: (json['processId'] as num?)?.toInt() ?? 0,
      isMinimized: (json['isMinimized'] as bool?) ?? false,
      isForeground: (json['isForeground'] as bool?) ?? false,
    );
  }
}

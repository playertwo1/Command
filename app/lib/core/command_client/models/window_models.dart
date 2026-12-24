import 'json_parse_helpers.dart';

class DesktopWindow {
  final int handle;
  final String title;
  final String processName;
  final int processId;
  final bool isFocused;
  final bool isMinimized;

  const DesktopWindow({
    required this.handle,
    required this.title,
    required this.processName,
    this.processId = 0,
    this.isFocused = false,
    this.isMinimized = false,
  });

  factory DesktopWindow.fromJson(Map<String, dynamic> json) {
    return DesktopWindow(
      handle: parseJsonInt(json['handle'] ?? json['Handle']),
      title: (json['title'] ?? json['Title'] ?? '').toString(),
      processName: (json['processName'] ?? json['ProcessName'] ?? '')
          .toString(),
      processId: parseJsonInt(json['processId'] ?? json['ProcessId']),
      isFocused: json['isFocused'] == true || json['IsFocused'] == true,
      isMinimized: json['isMinimized'] == true || json['IsMinimized'] == true,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'handle': handle,
      'title': title,
      'processName': processName,
      'processId': processId,
      'isFocused': isFocused,
      'isMinimized': isMinimized,
    };
  }
}

class WindowActionResult {
  final bool success;
  final int handle;
  final String action;
  final String? errorCode;
  final String? errorMessage;

  const WindowActionResult({
    required this.success,
    required this.handle,
    required this.action,
    this.errorCode,
    this.errorMessage,
  });

  factory WindowActionResult.fromJson(Map<String, dynamic> json) {
    return WindowActionResult(
      success: json['success'] == true || json['Success'] == true,
      handle: parseJsonInt(json['handle'] ?? json['Handle']),
      action: (json['action'] ?? json['Action'] ?? '').toString(),
      errorCode: (json['errorCode'] ?? json['ErrorCode'])?.toString(),
      errorMessage: (json['errorMessage'] ?? json['ErrorMessage'])?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'success': success,
      'handle': handle,
      'action': action,
      if (errorCode != null) 'errorCode': errorCode,
      if (errorMessage != null) 'errorMessage': errorMessage,
    };
  }
}

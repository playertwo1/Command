class UserVariableModel {
  final String name;
  final String type;
  final String value;
  final String initialValue;

  const UserVariableModel({
    required this.name,
    required this.type,
    required this.value,
    required this.initialValue,
  });

  factory UserVariableModel.fromJson(Map<String, dynamic> json) {
    return UserVariableModel(
      name: (json['name'] ?? '').toString(),
      type: (json['type'] ?? 'string').toString(),
      value: (json['value'] ?? '').toString(),
      initialValue: (json['initialValue'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'type': type,
        'value': value,
        'initialValue': initialValue,
      };
}

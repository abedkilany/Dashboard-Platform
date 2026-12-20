import 'package:dashboard_contracts/dashboard_contracts.dart';

const _sqlServerProviderId = 'sql_server';
const _sqlPasswordAuthMode = 'sqlPassword';
const _windowsIntegratedAuthMode = 'windowsIntegrated';

/// UI-independent form model. App package registration and routes are reserved.
final class SqlServerConnectionFormModel {
  const SqlServerConnectionFormModel({
    required this.projectId,
    required this.profileId,
    required this.name,
    required this.host,
    required this.portText,
    required this.authMode,
    this.database,
    this.username,
    this.windowsIntegratedAvailable = false,
  });

  final String projectId;
  final String profileId;
  final String name;
  final String host;
  final String portText;
  final String authMode;
  final String? database;
  final String? username;
  final bool windowsIntegratedAvailable;

  List<String> validate() {
    final errors = <String>[];
    final port = int.tryParse(portText.trim());
    if (projectId.trim().isEmpty) errors.add('project_required');
    if (profileId.trim().isEmpty) errors.add('profile_id_required');
    if (name.trim().isEmpty) errors.add('profile_name_required');
    if (!_isValidHost(host)) errors.add('host_invalid');
    if (port == null || port < 1 || port > 65535) errors.add('port_invalid');
    if (database != null &&
        (database!.trim().isEmpty || database!.length > 128)) {
      errors.add('database_invalid');
    }
    if (authMode == _sqlPasswordAuthMode) {
      if (username == null ||
          username!.trim().isEmpty ||
          username!.length > 256) {
        errors.add('username_required');
      }
    } else if (authMode == _windowsIntegratedAuthMode) {
      if (!windowsIntegratedAvailable)
        errors.add('integrated_auth_unavailable');
    } else {
      errors.add('auth_mode_unsupported');
    }
    return List<String>.unmodifiable(errors);
  }

  ConnectionProfileDraft toDraft() {
    final errors = validate();
    if (errors.isNotEmpty) throw SqlServerFormValidationException(errors);
    final parameters = <String, ConnectionParameterValue?>{
      'authMode': TextParameterValue(authMode),
      if (authMode == _sqlPasswordAuthMode)
        'username': TextParameterValue(username!.trim()),
    };
    return ConnectionProfileDraft(
      id: profileId.trim(),
      projectId: projectId.trim(),
      name: name.trim(),
      providerId: _sqlServerProviderId,
      endpoint: Uri(
        scheme: 'sqlserver',
        host: host.trim(),
        port: int.parse(portText.trim()),
      ),
      database: database?.trim(),
      parameters: parameters,
    );
  }

  bool _isValidHost(String value) {
    final hostValue = value.trim();
    if (hostValue.isEmpty ||
        hostValue.length > 253 ||
        hostValue.contains('/') ||
        hostValue.contains('@') ||
        hostValue.contains('\\') ||
        hostValue.contains(' ')) {
      return false;
    }
    return true;
  }
}

final class SqlServerFormValidationException implements Exception {
  const SqlServerFormValidationException(this.codes);
  final List<String> codes;
}

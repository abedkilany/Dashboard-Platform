import 'dart:io';

import 'framed_host_transport.dart';

/// Launches the signed, self-contained SQL Server provider host at its fixed
/// install path. No profile-controlled path, shell, arguments, or inherited env.
final class FixedWindowsSqlServerHostFactory
    implements ProviderHostProcessFactory {
  const FixedWindowsSqlServerHostFactory({required this.executablePath});

  final String executablePath;

  @override
  Future<ProviderHostChannel> start() async {
    final executable = File(executablePath);
    if (!Platform.isWindows || !executable.isAbsolute) {
      throw ProcessException(
        'sqlserver-provider-host',
        [],
        'The SQL Server host is only available from its fixed Windows install path.',
      );
    }
    if (!await executable.exists()) {
      throw ProcessException(
        'sqlserver-provider-host',
        [],
        'The bundled SQL Server provider host is unavailable.',
      );
    }
    final systemRoot = Platform.environment['SystemRoot'];
    final process = await Process.start(
      executablePath,
      const <String>[],
      workingDirectory: executable.parent.path,
      mode: ProcessStartMode.normal,
      includeParentEnvironment: false,
      environment: <String, String>{
        if (systemRoot != null && systemRoot.isNotEmpty)
          'SystemRoot': systemRoot,
      },
    );
    return ProcessHostChannel(process);
  }
}

import 'dart:io';

import 'framed_host_transport.dart';

/// Launches the signed, self-contained database provider host at its fixed
/// install path. No profile-controlled path, shell, arguments, or inherited env.
final class FixedWindowsProviderHostFactory
    implements ProviderHostProcessFactory {
  const FixedWindowsProviderHostFactory({required this.executablePath});

  final String executablePath;

  @override
  Future<ProviderHostChannel> start() async {
    final executable = File(executablePath);
    if (!Platform.isWindows || !executable.isAbsolute) {
      throw ProcessException(
        'dashboard-provider-host',
        [],
        'The database provider host is only available from its fixed Windows install path.',
      );
    }
    if (!await executable.exists()) {
      throw ProcessException(
        'dashboard-provider-host',
        [],
        'The bundled database provider host is unavailable.',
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

typedef FixedWindowsSqlServerHostFactory = FixedWindowsProviderHostFactory;

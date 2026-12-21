import 'dart:io';

import 'package:dashboard_contracts/dashboard_contracts.dart';

import 'api_authenticated_executor.dart';

/// Pins a checked DNS result while preserving the approved TLS hostname.
Future<ConnectionTask<Socket>> openPublicApiSocket(
  Uri uri,
  OperationContext context,
) async {
  context.checkActive();
  final remaining = context.deadlineUtc.difference(DateTime.now().toUtc());
  if (remaining <= Duration.zero) throw const OperationDeadlineExceeded();
  final addresses = await InternetAddress.lookup(uri.host).timeout(remaining);
  context.checkActive();
  if (addresses.isEmpty ||
      addresses.any(
        (address) =>
            address.host.toLowerCase() != uri.host.toLowerCase() ||
            !isPublicApiAddress(address),
      )) {
    throw const ApiExecutionException('network_address_denied');
  }
  // Lookup results carry the original hostname, which SecureSocket uses for
  // SNI and certificate validation while connecting to the resolved address.
  return SecureSocket.startConnect(addresses.first, uri.port);
}

bool isPublicApiAddress(InternetAddress address) {
  final bytes = address.rawAddress;
  if (address.type == InternetAddressType.IPv4) {
    final a = bytes[0], b = bytes[1], c = bytes[2];
    return a > 0 &&
        a < 224 &&
        a != 10 &&
        a != 127 &&
        !(a == 100 && b >= 64 && b <= 127) &&
        !(a == 169 && b == 254) &&
        !(a == 172 && b >= 16 && b <= 31) &&
        !(a == 192 &&
            ((b == 0 && (c == 0 || c == 2)) ||
                b == 168 ||
                (b == 88 && c == 99))) &&
        !(a == 198 && (b == 18 || b == 19 || (b == 51 && c == 100))) &&
        !(a == 203 && b == 0 && c == 113);
  }
  if (address.type != InternetAddressType.IPv6) return false;
  return bytes[0] >= 0x20 &&
      bytes[0] <= 0x3f &&
      !(bytes[0] == 0x20 &&
          bytes[1] == 0x01 &&
          (bytes[2] < 0x02 || (bytes[2] == 0x0d && bytes[3] == 0xb8))) &&
      !(bytes[0] == 0x20 && bytes[1] == 0x02) &&
      !(bytes[0] == 0x3f && bytes[1] == 0xff);
}

// Gate-only file. Deliberately does NOT end in `_test.dart` so ordinary
// `flutter test` directory discovery never picks it up on its own --
// tools/verify_protected_behaviour.sh includes it by its explicit path.
//
// BUILD 8's isolation incident showed the gate isolated HOME and
// CREWS_CONFIG_DIR but let every Flutter-side bridge call default to port
// 8765 -- the real installed app's port. A mismatched isolated token
// happened to produce a fast 401 there, which looked safe but was not
// isolation: given the right (real) token, those same calls would have
// reached the real, running, installed backend. This file proves the real
// production bridge client (CrewsBridge, unmodified) actually targets
// whatever port CREWS_PORT names -- by making it talk to a loopback
// oracle this file controls, on that exact port, with the exact isolated
// token already on disk -- and that it refuses to even try when that
// variable is missing, malformed, or set to 8765.
import 'dart:convert';
import 'dart:io';

import 'package:crews_app/bridge.dart';
import 'package:crews_app/platform_paths.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('protected gate: real CrewsBridge traffic reaches an isolated loopback '
      'oracle on the selected CREWS_PORT, and never on 8765', () async {
    final rawPort = (Platform.environment['CREWS_PORT'] ?? '').trim();
    final port = int.tryParse(rawPort);

    // Must fail here, before any socket is opened, when CREWS_PORT is
    // absent, not a number, or the installed app's default port.
    expect(
      port != null && port != 8765 && port >= 1024 && port <= 65535,
      isTrue,
      reason:
          'CREWS_PORT must be an isolated, non-default port (not 8765, '
          'not absent, not malformed); got '
          '${rawPort.isEmpty ? "<absent>" : rawPort}',
    );

    final tokenPath = crewsBridgeTokenPath();
    expect(
      tokenPath,
      isNotEmpty,
      reason: 'CREWS_CONFIG_DIR must already be isolated for this gate',
    );
    final expectedToken = File(tokenPath).readAsStringSync().trim();
    expect(
      expectedToken.length,
      greaterThanOrEqualTo(32),
      reason:
          'the isolated bridge token must already exist under '
          'CREWS_CONFIG_DIR (the cold-start step creates it)',
    );

    var requestCount = 0;
    var authorizedGetAppStateCount = 0;

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port!);
    CrewsBridge? bridge;
    try {
      server.listen((request) async {
        requestCount++;
        final token = request.headers.value('X-Crews-Token');
        if (request.method == 'GET' &&
            request.uri.path == '/app-state' &&
            token == expectedToken) {
          authorizedGetAppStateCount++;
          request.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'state': <String, dynamic>{}}));
        } else {
          request.response.statusCode = 401;
        }
        await request.response.close();
      });

      // The real, unmodified production bridge client -- not a
      // reimplementation of its request shape.
      bridge = CrewsBridge();
      await bridge.loadToken();
      await bridge.appState();

      expect(
        requestCount,
        1,
        reason: 'exactly one HTTP request should have reached the oracle',
      );
      expect(
        authorizedGetAppStateCount,
        1,
        reason:
            'that one request must be an authenticated GET /app-state '
            'carrying the real isolated token',
      );

      // ignore: avoid_print
      print(
        'PASS: Flutter bridge traffic reached the isolated loopback '
        'oracle on port $port',
      );
    } finally {
      bridge?.close();
      await server.close(force: true);
    }
  });
}

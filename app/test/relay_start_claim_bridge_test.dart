// BUILD 52 correction (Architect return, 2026-09-17): the required real
// Dart bridge mapping oracle. Proves CrewsBridge.claimRelayStart() posts
// the Architect session id to the exact narrow endpoint and preserves
// claimed:true/claimed:false exactly -- a real isolated loopback HTTP
// server, never a source-string substitute.
//
// BUILD 56 correction (Coordinator return, 2026-09-17): this file used to
// read the shared, process-wide CREWS_PORT env var and write the shared
// CREWS_CONFIG_DIR/bridge-token file -- the exact same resources
// crew_workspace_mounted_production_test.dart's real backend subprocess
// uses. At `flutter test`'s normal concurrency, two test files scheduled
// together in the same process environment could bind/overwrite the same
// port and token file. Each test here now binds loopback port 0 (OS
// picks an unused one) and writes its own disposable token file under a
// temp directory it creates and removes itself, then constructs
// `CrewsBridge(port: ..., tokenPath: ...)` -- the per-instance seam added
// to bridge.dart for exactly this. No serialization, no fixed second
// port, no environment variable: every test run is independently
// isolated regardless of what else is running alongside it.
import 'dart:convert';
import 'dart:io';

import 'package:crews_app/bridge.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'claimRelayStart posts the Architect session id and preserves claimed:true exactly',
    () async {
      const expectedToken =
          'test-only-isolated-bridge-token-0123456789abcdef0123456789';
      final tokenDir = Directory.systemTemp.createTempSync(
        'crews-relay-start-claim-token-',
      );
      final tokenFile = File('${tokenDir.path}/bridge-token');
      await tokenFile.writeAsString(expectedToken);

      var requestCount = 0;
      var postedArchitectId = '';
      const architectId = 'architect-real-session-1';

      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      CrewsBridge? bridge;
      try {
        server.listen((request) async {
          requestCount++;
          final token = request.headers.value('X-Crews-Token');
          final body = jsonDecode(await utf8.decodeStream(request));
          if (request.method == 'POST' &&
              request.uri.path == '/session/relay-start-claim' &&
              token == expectedToken &&
              body is Map &&
              body.length == 1 &&
              body['session_id'] is String) {
            postedArchitectId = body['session_id'] as String;
            request.response
              ..statusCode = 200
              ..headers.contentType = ContentType.json
              ..write(
                jsonEncode({
                  'ok': true,
                  'claimed': true,
                  'sent_at': '2026-09-17T00:00:00+00:00',
                }),
              );
          } else {
            request.response.statusCode = 401;
          }
          await request.response.close();
        });

        bridge = CrewsBridge(port: server.port, tokenPath: tokenFile.path);
        await bridge.loadToken();
        final result = await bridge.claimRelayStart(sessionId: architectId);

        expect(requestCount, 1);
        expect(
          postedArchitectId,
          architectId,
          reason: 'the exact Architect session id must be what is posted',
        );
        expect(result.claimed, isTrue);
        expect(result.sentAt, '2026-09-17T00:00:00+00:00');
      } finally {
        bridge?.close();
        await server.close(force: true);
        HttpOverrides.global = previousOverrides;
        if (tokenDir.existsSync()) tokenDir.deleteSync(recursive: true);
      }
    },
  );

  test(
    'claimRelayStart preserves claimed:false exactly, with the existing timestamp',
    () async {
      const expectedToken =
          'test-only-isolated-bridge-token-0123456789abcdef0123456789';
      final tokenDir = Directory.systemTemp.createTempSync(
        'crews-relay-start-claim-token-',
      );
      final tokenFile = File('${tokenDir.path}/bridge-token');
      await tokenFile.writeAsString(expectedToken);

      const architectId = 'architect-real-session-2';

      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      CrewsBridge? bridge;
      try {
        server.listen((request) async {
          request.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode({
                'ok': true,
                'claimed': false,
                'sent_at': '2026-09-16T12:00:00+00:00',
              }),
            );
          await request.response.close();
        });

        bridge = CrewsBridge(port: server.port, tokenPath: tokenFile.path);
        await bridge.loadToken();
        final result = await bridge.claimRelayStart(sessionId: architectId);

        expect(result.claimed, isFalse);
        expect(result.sentAt, '2026-09-16T12:00:00+00:00');
      } finally {
        bridge?.close();
        await server.close(force: true);
        HttpOverrides.global = previousOverrides;
        if (tokenDir.existsSync()) tokenDir.deleteSync(recursive: true);
      }
    },
  );

  test('the default constructor still derives its port from the existing '
      'environment helper/default, with no port/tokenPath override and no '
      'network call', () {
    final bridge = CrewsBridge();
    try {
      expect(bridge.port, bridgePortFromEnvironment(Platform.environment));
    } finally {
      bridge.close();
    }
  });
}

import 'dart:convert';

import 'package:hermes_client/hermes_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  test(
    'OAuth APIs keep the existing session token and profile scope',
    () async {
      final requests = <http.Request>[];
      final client = HermesRestClient(
        MockClient((request) async {
          requests.add(request);
          return http.Response(
            '{"session_id":"session-1","status":"pending"}',
            200,
          );
        }),
        baseUrl: Uri.parse('https://hermes.example'),
        sessionToken: 'session-token',
        profile: 'work',
      );

      await client.startOAuth('openai-codex');
      await client.pollOAuth('openai-codex', 'session-1');
      await client.disconnectOAuthProvider('openai-codex');

      expect(requests.map((request) => request.method), [
        'POST',
        'GET',
        'DELETE',
      ]);
      expect(
        requests.every(
          (request) =>
              request.headers['x-hermes-session-token'] == 'session-token',
        ),
        true,
      );
      expect(
        requests.every(
          (request) => request.url.queryParameters['profile'] == 'work',
        ),
        true,
      );
    },
  );

  test(
    'provider REST methods use Hermes endpoints and request bodies',
    () async {
      final requests = <http.Request>[];
      final client = HermesRestClient(
        MockClient((request) async {
          requests.add(request);
          return http.Response('{}', 200);
        }),
        baseUrl: Uri.parse('https://hermes.example'),
      );

      await client.getEnvVars();
      await client.setEnvVar('OPENAI_API_KEY', 'api-secret');
      await client.deleteEnvVar('OPENAI_API_KEY');
      await client.getModelOptions(includeUnconfigured: true, refresh: true);
      await client.disconnectOAuthProvider('provider/name');

      expect(requests.map((request) => request.method), [
        'GET',
        'PUT',
        'DELETE',
        'GET',
        'DELETE',
      ]);
      expect(requests.map((request) => request.url.path), [
        '/api/env',
        '/api/env',
        '/api/env',
        '/api/model/options',
        '/api/providers/oauth/provider%2Fname',
      ]);
      expect(jsonDecode(requests[1].body), {
        'key': 'OPENAI_API_KEY',
        'value': 'api-secret',
      });
      expect(jsonDecode(requests[2].body), {'key': 'OPENAI_API_KEY'});
      expect(requests[3].url.queryParameters, {
        'include_unconfigured': 'true',
        'refresh': 'true',
      });
    },
  );
}

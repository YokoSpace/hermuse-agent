import 'dart:convert';

import 'package:hermes_client/hermes_client.dart';
import 'package:hermuse_data/native.dart';
import 'package:hermuse_state/hermuse_state.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:test/test.dart';

void main() {
  test(
    'provider settings are profile-scoped and keep credentials out of data',
    () async {
      final db = openMemoryDatabase();
      var configured = false;
      var confirmModel = false;
      var defaultProvider = '';
      var defaultModel = '';
      final requests = <http.Request>[];
      final mock = MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/model/options') {
          return http.Response(
            jsonEncode({
              'provider': defaultProvider,
              'model': defaultModel,
              'providers': [
                {
                  'slug': 'openai',
                  'name': 'OpenAI',
                  'models': ['gpt-test'],
                  'authenticated': configured,
                  if (!configured) 'auth_type': 'api_key',
                  if (!configured) 'key_env': 'OPENAI_API_KEY',
                },
                {
                  'slug': 'oauth-only',
                  'name': 'OAuth Only',
                  'models': <String>[],
                  'authenticated': false,
                  'auth_type': 'oauth',
                  'key_env': 'OTHER_TOKEN',
                },
              ],
            }),
            200,
          );
        }
        if (request.url.path == '/api/env' && request.method == 'GET') {
          return http.Response(
            jsonEncode({
              'OPENAI_API_KEY': {
                'is_set': configured,
                'is_password': true,
                'provider': 'openai',
                'provider_label': 'OpenAI',
                'channel_managed': false,
                'custom': false,
                'redacted_value': 'must-not-enter-state',
              },
              'OTHER_TOKEN': {
                'is_set': false,
                'is_password': true,
                'provider': 'oauth-only',
                'channel_managed': false,
                'custom': false,
              },
            }),
            200,
          );
        }
        if (request.url.path == '/api/providers/oauth') {
          return http.Response(
            jsonEncode({
              'providers': [
                {
                  'id': 'openai-codex',
                  'name': 'OpenAI Codex',
                  'flow': 'device_code',
                  'disconnectable': true,
                  'status': {'logged_in': true},
                },
              ],
            }),
            200,
          );
        }
        if (request.url.path == '/api/env' && request.method == 'PUT') {
          configured = true;
          return http.Response('{}', 200);
        }
        if (request.url.path == '/api/model/set') {
          if (confirmModel) {
            return http.Response(
              jsonEncode({
                'ok': false,
                'confirm_required': true,
                'confirm_message': 'This model may incur extra charges.',
              }),
              200,
            );
          }
          final body = jsonDecode(request.body) as Map<String, Object?>;
          defaultProvider = body['provider'] as String;
          defaultModel = body['model'] as String;
          return http.Response('{"ok":true}', 200);
        }
        return http.Response('{}', 200);
      });
      final container = ProviderContainer(
        overrides: [
          hermuseDatabaseProvider.overrideWithValue(db),
          restClientProvider('server', profile: 'work').overrideWith(
            (ref) => HermesRestClient(
              mock,
              baseUrl: Uri.parse('https://hermes.example'),
              profile: 'work',
            ),
          ),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await db.close();
        mock.close();
      });

      final providerState = providerSettingsProvider('server', profile: 'work');
      final initial = await container.read(providerState.future);
      final openAi = initial.providers.firstWhere((p) => p.slug == 'openai');
      expect(openAi.models, ['gpt-test']);
      expect(openAi.authenticated, false);
      final openAiCredential = initial.credentials.firstWhere(
        (credential) => credential.key == 'OPENAI_API_KEY',
      );
      expect(openAiCredential.isSet, false);
      final openAiOAuth = initial.oauthProviders.firstWhere(
        (provider) => provider.id == 'openai-codex',
      );
      expect(openAiOAuth.supportsDeviceLogin, true);
      expect(openAiOAuth.connected, true);
      expect(container.read(providerState.notifier).canStartOAuth, false);
      await expectLater(
        container.read(providerState.notifier).startOAuth('openai-codex'),
        throwsStateError,
      );
      await expectLater(
        container
            .read(providerState.notifier)
            .saveCredential('oauth-only', 'not-an-api-key'),
        throwsStateError,
      );
      expect(
        requests
            .where((r) => r.url.path == '/api/model/options')
            .single
            .url
            .queryParameters,
        {'include_unconfigured': '1', 'refresh': '0', 'profile': 'work'},
      );

      await container
          .read(providerState.notifier)
          .saveCredential('openai', 'api-secret');
      final afterSave = container.read(providerState).requireValue;
      expect(
        afterSave.credentials
            .firstWhere((credential) => credential.key == 'OPENAI_API_KEY')
            .isSet,
        true,
      );
      expect(afterSave.keyEnvForProvider('openai'), 'OPENAI_API_KEY');
      expect(afterSave.credentialForProvider('openai')?.isSet, true);
      expect(afterSave.providers.firstWhere((p) => p.slug == 'openai').models, [
        'gpt-test',
      ]);
      await container
          .read(providerState.notifier)
          .saveCredential('openai', 'replacement-api-secret');
      expect(
        requests.any(
          (request) =>
              request.method == 'PUT' &&
              request.url.queryParameters['profile'] == 'work' &&
              (jsonDecode(request.body) as Map)['value'] == 'api-secret',
        ),
        true,
      );
      confirmModel = true;
      await expectLater(
        container
            .read(providerState.notifier)
            .setDefaultModel('openai', 'gpt-expensive'),
        throwsA(
          isA<ExpensiveModelConfirmation>().having(
            (error) => error.message,
            'message',
            'This model may incur extra charges.',
          ),
        ),
      );
      expect(container.read(providerState).hasValue, true);
      expect(
        requests
            .where((request) => request.url.path == '/api/model/options')
            .any((request) => request.url.queryParameters['refresh'] == '1'),
        true,
      );
      expect(await db.readSetting('OPENAI_API_KEY'), isNull);

      confirmModel = false;
      await container
          .read(providerState.notifier)
          .setDefaultModel('openai', 'gpt-test');
      expect(
        container.read(providerState).requireValue.defaultProvider,
        'openai',
      );
      expect(
        container.read(providerState).requireValue.defaultModel,
        'gpt-test',
      );
      expect(
        requests.any(
          (request) =>
              request.method == 'POST' &&
              request.url.path == '/api/model/set' &&
              request.url.queryParameters['profile'] == 'work',
        ),
        true,
      );
    },
  );

  group('Dashboard URL validation', () {
    test('normalizes root HTTPS origins and local HTTP origins', () {
      expect(
        normalizeDashboardOrigin(' HTTPS://Dash.Example:8443/ '),
        'https://dash.example:8443',
      );
      expect(
        normalizeDashboardOrigin('http://localhost:8788'),
        'http://localhost:8788',
      );
    });

    test('rejects credentials, paths, query, fragment, and remote HTTP', () {
      for (final url in [
        'https://user:pass@dash.example',
        'https://dash.example/subpath',
        'https://dash.example/?instance=one',
        'https://dash.example/#fragment',
        'http://dash.example',
      ]) {
        expect(
          () => normalizeDashboardOrigin(url),
          throwsFormatException,
          reason: url,
        );
      }
    });

    test('Relay launch keeps instance selection at the root origin', () {
      final instance = HermesInstance(
        id: 'instance-local',
        label: 'Relay',
        kind: InstanceKind.remote,
        baseUrl: normalizeBaseUrl('https://app.example/hermes/upstream_123'),
        auth: AuthMethod.password,
      );
      expect(relayUpstreamId(instance.baseUrl), 'upstream_123');
      expect(
        dashboardLaunchUri(
          instance,
          'https://dashboard.example:8443',
        ).toString(),
        'https://dashboard.example:8443?instance=upstream_123',
      );
      expect(dashboardLaunchUri(instance, null), isNull);
    });
  });
}

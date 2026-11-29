import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_client/hermes_client.dart';
import 'package:hermuse_app/shell/provider_settings.dart';
import 'package:hermuse_data/hermuse_data.dart' show HermuseDatabase;
import 'package:hermuse_data/native.dart';
import 'package:hermuse_state/hermuse_state.dart';
import 'package:yellow_stick_ui/yellow_stick_ui.dart';
import 'package:yellow_stick_ui_core/yellow_stick_ui_core.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('scope key discards an unsaved credential draft', (tester) async {
    final db = openMemoryDatabase();
    addTearDown(db.close);
    var instanceId = 'one';
    late StateSetter updateScope;
    await tester.pumpWidget(
      _scope(
        db,
        {
          'one': _FakeProviderSettings(_data),
          'two': _FakeProviderSettings(_data),
        },
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: YsTheme(
                palette: YsPalette.dark,
                child: StatefulBuilder(
                  builder: (context, setState) {
                    updateScope = setState;
                    return ProviderSettingsSection(
                      key: ValueKey('$instanceId:default'),
                      instanceId: instanceId,
                      profile: 'default',
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final input = find.byType(EditableText).first;
    await tester.enterText(input, 'unsaved-secret');
    updateScope(() => instanceId = 'two');
    await tester.pumpAndSettle();

    expect(tester.widget<EditableText>(input).controller.text, isEmpty);
  });

  testWidgets('credential failure can be retried and one model is selectable', (
    tester,
  ) async {
    final db = openMemoryDatabase();
    addTearDown(db.close);
    var attempts = 0;
    final fake = _FakeProviderSettings(
      _data,
      onSave: (_, _) async {
        attempts++;
        if (attempts == 1) throw StateError('temporary failure');
      },
    );
    await tester.pumpWidget(
      _scope(
        db,
        {'one': fake},
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: YsTheme(
                palette: YsPalette.dark,
                child: ProviderSettingsSection(
                  key: const ValueKey('one:default'),
                  instanceId: 'one',
                  profile: 'default',
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('model-only'), findsOneWidget);
    expect(tester.widget<YsSelect>(find.byType(YsSelect)).value, 'model-only');
    expect(find.widgetWithText(YsButton, 'Save credential'), findsOneWidget);
    final defaultButton = tester.widget<YsButton>(
      find.widgetWithText(YsButton, 'Set as default'),
    );
    expect(defaultButton.onPressed, isNotNull);
    expect(find.widgetWithText(YsButton, 'Remove'), findsOneWidget);
    expect(find.widgetWithText(YsButton, 'Disconnect'), findsOneWidget);
    final input = find.byType(EditableText).first;
    await tester.enterText(input, 'temporary-secret');
    await tester.tap(find.widgetWithText(YsButton, 'Save credential'));
    await tester.pumpAndSettle();
    expect(find.text('Could not save this credential.'), findsOneWidget);
    expect(
      tester.widget<EditableText>(input).controller.text,
      'temporary-secret',
    );

    await tester.tap(find.widgetWithText(YsButton, 'Save credential'));
    await tester.pumpAndSettle();
    expect(find.text('Credential saved in Hermes.'), findsNWidgets(2));
    expect(tester.widget<EditableText>(input).controller.text, isEmpty);
    expect(attempts, 2);
  });

  testWidgets('model confirmation directs the user to Hermes Dashboard', (
    tester,
  ) async {
    final db = openMemoryDatabase();
    addTearDown(db.close);
    final fake = _FakeProviderSettings(
      _data,
      onSetDefault: (_, _) async => throw const ExpensiveModelConfirmation(
        message: 'This model may incur extra charges.',
      ),
    );
    await tester.pumpWidget(_settingsWidget(db, fake));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(YsButton, 'Set as default'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Open the Hermes Dashboard to confirm this model: This model may incur extra charges.',
      ),
      findsOneWidget,
    );
    expect(find.text('Default model updated.'), findsNothing);
  });

  testWidgets('new OAuth code replaces the previous credential message', (
    tester,
  ) async {
    final db = openMemoryDatabase();
    addTearDown(db.close);
    final fake = _FakeProviderSettings(
      _dataWithOAuth(false),
      onStartOAuth: (_) async => {
        'verification_url': 'no-scheme',
        'user_code': 'ABCD-EFGH',
        'session_id': 'oauth-session',
      },
    );
    await tester.pumpWidget(_settingsWidget(db, fake));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(EditableText).first, 'test-key');
    await tester.tap(find.widgetWithText(YsButton, 'Save credential'));
    await tester.pumpAndSettle();
    expect(find.text('Credential saved in Hermes.'), findsNWidgets(2));

    await tester.tap(find.widgetWithText(YsButton, 'Connect').last);
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('ABCD-EFGH'), findsOneWidget);
    expect(find.text('Credential saved in Hermes.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}

Widget _settingsWidget(HermuseDatabase db, _FakeProviderSettings fake) =>
    _scope(
      db,
      {'one': fake},
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: YsTheme(
              palette: YsPalette.dark,
              child: ProviderSettingsSection(
                key: const ValueKey('one:default'),
                instanceId: 'one',
                profile: 'default',
              ),
            ),
          ),
        ),
      ),
    );

ProviderScope _scope(
  HermuseDatabase db,
  Map<String, _FakeProviderSettings> providers, {
  required Widget child,
}) => ProviderScope(
  overrides: [
    hermuseDatabaseProvider.overrideWithValue(db),
    secretStoreProvider.overrideWithValue(MemorySecretStore()),
    for (final entry in providers.entries)
      providerSettingsProvider(
        entry.key,
        profile: 'default',
      ).overrideWith(() => entry.value),
  ],
  child: child,
);

final _data = ProviderSettingsData(
  providers: const [
    ProviderModelOption(
      slug: 'acme',
      name: 'Acme',
      models: ['model-only'],
      keyEnv: null,
      authType: null,
      authenticated: true,
      warning: null,
    ),
    ProviderModelOption(
      slug: 'oauth-only',
      name: 'OAuth Only',
      models: [],
      keyEnv: 'OTHER_TOKEN',
      authType: 'oauth',
      authenticated: false,
      warning: null,
    ),
  ],
  credentials: const [
    ProviderCredential(
      key: 'ACME_API_KEY',
      isSet: true,
      isPassword: true,
      provider: 'acme',
      providerLabel: 'Acme',
      description: '',
      url: null,
      channelManaged: false,
      custom: false,
    ),
    ProviderCredential(
      key: 'OTHER_TOKEN',
      isSet: false,
      isPassword: true,
      provider: 'oauth-only',
      providerLabel: 'OAuth Only',
      description: '',
      url: null,
      channelManaged: false,
      custom: false,
    ),
  ],
  oauthProviders: const [
    OAuthProviderOption(
      id: 'openai-codex',
      name: 'OpenAI Codex',
      flow: 'device_code',
      disconnectable: true,
      disconnectHint: null,
      connected: true,
    ),
  ],
  defaultProvider: '',
  defaultModel: '',
);

ProviderSettingsData _dataWithOAuth(bool connected) => ProviderSettingsData(
  providers: [_data.providers.first],
  credentials: [_data.credentials.first],
  oauthProviders: [
    OAuthProviderOption(
      id: 'openai-codex',
      name: 'OpenAI Codex',
      flow: 'device_code',
      disconnectable: true,
      disconnectHint: null,
      connected: connected,
    ),
  ],
  defaultProvider: _data.defaultProvider,
  defaultModel: _data.defaultModel,
);

class _FakeProviderSettings extends ProviderSettings {
  _FakeProviderSettings(
    this.data, {
    this.onSave,
    this.onSetDefault,
    this.onStartOAuth,
  });

  final ProviderSettingsData data;
  final Future<void> Function(String provider, String value)? onSave;
  final Future<void> Function(String provider, String model)? onSetDefault;
  final Future<Map<String, Object?>> Function(String provider)? onStartOAuth;

  @override
  bool get canStartOAuth => true;

  @override
  bool get canDisconnectOAuth => true;

  @override
  Future<ProviderSettingsData> build(
    String instanceId, {
    String? profile,
  }) async => data;

  @override
  Future<void> saveCredential(String provider, String value) async {
    await onSave?.call(provider, value);
  }

  @override
  Future<void> setDefaultModel(String provider, String model) async {
    await onSetDefault?.call(provider, model);
  }

  @override
  Future<Map<String, Object?>> startOAuth(String provider) async =>
      await onStartOAuth?.call(provider) ?? {};

  @override
  Future<Map<String, Object?>> pollOAuth(
    String provider,
    String sessionId,
  ) async => {'status': 'pending'};
}

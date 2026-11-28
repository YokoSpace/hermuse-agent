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
    expect(find.text('Credential saved in Hermes.'), findsOneWidget);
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
    await tester.pumpWidget(
      _settingsWidget(db, fake),
    );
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

class _FakeProviderSettings extends ProviderSettings {
  _FakeProviderSettings(
    this.data, {
    this.onSave,
    this.onSetDefault,
  });

  final ProviderSettingsData data;
  final Future<void> Function(String provider, String value)? onSave;
  final Future<void> Function(String provider, String model)? onSetDefault;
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
}

import 'dart:async';

import 'package:hermes_client/hermes_client.dart';
import 'package:hermuse_data/hermuse_data.dart' show HermuseDatabase;
import 'package:hermuse_data/native.dart';
import 'package:hermuse_state/hermuse_state.dart';
import 'package:hermuse_web/provider_settings.dart';
import 'package:hermuse_web/scope.dart';
import 'package:jaspr/dom.dart';
import 'package:jaspr/jaspr.dart';
import 'package:jaspr_test/jaspr_test.dart';
import 'package:riverpod/riverpod.dart';

void main() {
  testComponents(
    'single model is selected and credential save can be retried',
    (tester) async {
      final db = openMemoryDatabase();
      var attempts = 0;
      final fake = _FakeProviderSettings(
        _data,
        onSave: (_, _) async {
          attempts++;
          if (attempts == 1) throw StateError('temporary failure');
        },
      );
      final container = _container(db, {'one:default': fake});
      HermuseScope.debugContainer = container;
      addTearDown(() async {
        HermuseScope.debugContainer = null;
        container.dispose();
        await db.close();
      });

      tester.pumpComponent(
        const ProviderSettingsPanel(instanceId: 'one', profile: 'default'),
      );
      await _until(tester, () => _shows('Acme'));
      expect(
        find
            .byComponentPredicate(
              (component) =>
                  component is input<String> &&
                  component.attributes?['aria-label'] == 'OAuth Only API key',
            )
            .evaluate(),
        isEmpty,
      );

      expect(_shows('model-only'), isTrue);
      final modelSelect =
          find
                  .byComponentPredicate(
                    (component) =>
                        component is select &&
                        component.attributes?['aria-label'] ==
                            'Available models for Acme',
                  )
                  .evaluate()
                  .single
                  .component
              as select;
      expect(modelSelect.value, 'model-only');
      final defaultButton =
          find
                  .ancestor(
                    of: find.text('Set as default'),
                    matching: find.tag('button'),
                  )
                  .evaluate()
                  .single
                  .component
              as DomComponent;
      expect(defaultButton.attributes?.containsKey('disabled'), isFalse);
      expect(_shows('Remove'), isTrue);
      expect(_shows('Disconnect'), isTrue);

      _credentialInput().onInput!('temporary-secret');
      await tester.pump();
      await tester.click(
        find.ancestor(
          of: find.text('Save credential'),
          matching: find.tag('button'),
        ),
      );
      await _until(tester, () => _shows('Could not save this credential.'));
      expect(_credentialInput().value, 'temporary-secret');

      await tester.click(
        find.ancestor(
          of: find.text('Save credential'),
          matching: find.tag('button'),
        ),
      );
      await _until(tester, () => _shows('Credential saved in Hermes.'));
      expect(_credentialInput().value, isEmpty);
      expect(attempts, 2);
    },
  );

  testComponents('changing provider scope discards an unsaved credential', (
    tester,
  ) async {
    final db = openMemoryDatabase();
    final container = _container(db, {
      'one:default': _FakeProviderSettings(_data),
      'one:work': _FakeProviderSettings(_data),
      'two:work': _FakeProviderSettings(_data),
    });
    HermuseScope.debugContainer = container;
    addTearDown(() async {
      HermuseScope.debugContainer = null;
      container.dispose();
      await db.close();
    });

    tester.pumpComponent(_ScopeHarness());
    await _until(tester, () => _shows('Acme'));
    _credentialInput().onInput!('unsaved-secret');
    await tester.pump();
    await tester.click(
      find.ancestor(
        of: find.text('Switch profile'),
        matching: find.tag('button'),
      ),
    );
    await _until(tester, () => _credentialInput().value?.isEmpty ?? true);

    _credentialInput().onInput!('another-unsaved-secret');
    await tester.pump();
    await tester.click(
      find.ancestor(
        of: find.text('Switch instance'),
        matching: find.tag('button'),
      ),
    );
    await _until(tester, () => _credentialInput().value?.isEmpty ?? true);
  });

  testComponents('model confirmation directs users to the Dashboard', (
    tester,
  ) async {
    final db = openMemoryDatabase();
    final fake = _FakeProviderSettings(
      _data,
      onSetDefault: (_, _) async => throw const ExpensiveModelConfirmation(
        message: 'This model may incur extra charges.',
      ),
    );
    final container = _container(db, {'one:default': fake});
    HermuseScope.debugContainer = container;
    addTearDown(() async {
      HermuseScope.debugContainer = null;
      container.dispose();
      await db.close();
    });

    tester.pumpComponent(
      const ProviderSettingsPanel(instanceId: 'one', profile: 'default'),
    );
    await _until(tester, () => _shows('Acme'));
    await tester.click(
      find.ancestor(
        of: find.text('Set as default'),
        matching: find.tag('button'),
      ),
    );
    await _until(
      tester,
      () => _shows(
        'Open the Hermes Dashboard to confirm this model: This model may incur extra charges.',
      ),
    );
    expect(_shows('Default model updated.'), isFalse);
  });
}

ProviderContainer _container(
  HermuseDatabase db,
  Map<String, _FakeProviderSettings> settings,
) => ProviderContainer(
  overrides: [
    hermuseDatabaseProvider.overrideWithValue(db),
    secretStoreProvider.overrideWithValue(MemorySecretStore()),
    for (final entry in settings.entries)
      providerSettingsProvider(
        entry.key.split(':').first,
        profile: entry.key.split(':').last,
      ).overrideWith(() => entry.value),
  ],
);

input<String> _credentialInput() =>
    find
            .byComponentPredicate(
              (component) =>
                  component is input<String> &&
                  component.attributes?['aria-label'] == 'Acme API key',
            )
            .evaluate()
            .single
            .component
        as input<String>;

bool _shows(String text) => find.text(text).evaluate().isNotEmpty;

Future<void> _until(ComponentTester tester, bool Function() done) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!done()) {
    if (DateTime.now().isAfter(deadline)) fail('condition not reached');
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await tester.pump();
  }
}

class _ScopeHarness extends StatefulComponent {
  @override
  State<_ScopeHarness> createState() => _ScopeHarnessState();
}

class _ScopeHarnessState extends State<_ScopeHarness> {
  String _instance = 'one';
  String _profile = 'default';

  @override
  Component build(BuildContext context) => .fragment([
    button(type: .button, onClick: () => setState(() => _profile = 'work'), [
      .text('Switch profile'),
    ]),
    button(type: .button, onClick: () => setState(() => _instance = 'two'), [
      .text('Switch instance'),
    ]),
    ProviderSettingsPanel(
      key: ValueKey('$_instance:$_profile'),
      instanceId: _instance,
      profile: _profile,
    ),
  ]);
}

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

class _FakeProviderSettings extends ProviderSettings {
  _FakeProviderSettings(this.data, {this.onSave, this.onSetDefault});

  final ProviderSettingsData data;
  final Future<void> Function(String provider, String value)? onSave;
  final Future<void> Function(String provider, String model)? onSetDefault;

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
}

import 'dart:async';

import 'package:hermes_client/hermes_client.dart';
import 'package:hermuse_state/hermuse_state.dart';
import 'package:jaspr/dom.dart';
import 'package:jaspr/jaspr.dart';
import 'package:jaspr_riverpod/jaspr_riverpod.dart';
import 'package:yellow_stick_ui_core/yellow_stick_ui_core.dart';

import 'scope.dart';
import 'screens.dart';

class ProviderSettingsPanel extends StatefulComponent {
  const ProviderSettingsPanel({
    required this.instanceId,
    required this.profile,
    super.key,
  });

  final String? instanceId;
  final String profile;

  @override
  State<ProviderSettingsPanel> createState() => _ProviderSettingsPanelState();

  @css
  static List<StyleRule> get styles => [
    css('.hermuse-provider-settings-list').styles(
      margin: .only(top: YsSpace.lg.px),
      display: .flex,
      flexDirection: .column,
      gap: .all(YsSpace.md.px),
    ),
    css('.hermuse-provider-settings-card').styles(
      padding: .all(YsSpace.md.px),
      border: .all(color: .variable('--line'), width: 1.px),
      radius: .circular(YsRadius.row.px),
      backgroundColor: .variable('--canvas'),
      display: .flex,
      flexDirection: .column,
      gap: .all(YsSpace.sm.px),
    ),
    css('.hermuse-provider-settings-actions').styles(
      display: .flex,
      flexWrap: .wrap,
      alignItems: .center,
      gap: .all(YsSpace.sm.px),
    ),
    css(
      '.hermuse-provider-settings-input, .hermuse-provider-settings-select',
    ).styles(
      width: 100.percent,
      minHeight: 44.px,
      padding: .symmetric(horizontal: YsSpace.md.px, vertical: YsSpace.sm.px),
      boxSizing: .borderBox,
      border: .all(color: .variable('--line'), width: 1.px),
      radius: .circular(YsRadius.row.px),
      color: .variable('--content'),
      backgroundColor: .variable('--canvas'),
    ),
    css('.hermuse-provider-settings-link')
        .styles(color: .variable('--primary')),
    css('.hermuse-provider-settings-error')
        .styles(color: .variable('--error'), fontSize: YsType.small.size.px),
  ];
}

class _ProviderSettingsPanelState extends State<ProviderSettingsPanel> {
  final _credentialValues = <String, String>{};
  final _selectedModels = <String, String>{};
  String _dashboardDraft = '';
  bool _dashboardDirty = false;
  bool _busy = false;
  String? _error;
  String? _message;
  String? _oauthUrl;
  String? _oauthCode;
  Timer? _oauthTimer;
  String? _oauthProvider;
  String? _oauthSession;

  @override
  void dispose() {
    _oauthTimer?.cancel();
    _credentialValues.clear();
    _dashboardDraft = '';
    _oauthUrl = null;
    _oauthCode = null;
    super.dispose();
  }

  @override
  Component build(BuildContext context) {
    final instanceId = component.instanceId;
    if (instanceId == null || instanceId.isEmpty) {
      return section(classes: 'hermuse-settings-section', [
        h2([.text('Providers and models')]),
        p([.text('Open an instance to manage its providers and models.')]),
      ]);
    }
    return HermuseWatch(
      provider: registryProvider,
      builder: (context, registry) {
        final instance = registry.value?.byId(instanceId);
        return HermuseWatch(
          provider: dashboardAccessUrlProvider(instanceId),
          builder: (context, dashboard) {
            final savedUrl = dashboard.value;
            if (!_dashboardDirty && savedUrl != null) {
              _dashboardDraft = savedUrl;
            }
            return HermuseWatch(
              provider: providerSettingsProvider(
                instanceId,
                profile: component.profile,
              ),
              builder: (context, settings) => .fragment([
                _providerSection(context, instance, savedUrl, settings),
                _dashboardSection(context, instance, savedUrl, dashboard),
              ]),
            );
          },
        );
      },
    );
  }

  Component _providerSection(
    BuildContext context,
    HermesInstance? instance,
    String? dashboardUrl,
    AsyncValue<ProviderSettingsData> settings,
  ) {
    final data = settings.value;
    final notifier = context.readProvider(
      providerSettingsProvider(
        component.instanceId!,
        profile: component.profile,
      ).notifier,
    );
    return section(classes: 'hermuse-settings-section', [
      h2([.text('Providers and models')]),
      p([
        .text('Credentials are sent to Hermes and are not saved by Hermuse.'),
      ]),
      if (settings.isLoading && data == null)
        p(attributes: {'role': 'status'}, [.text('Loading providers…')])
      else if (settings.hasError && data == null)
        div(classes: 'hermuse-provider-settings-error', [
          .text('Could not load provider settings.'),
          button(
            type: .button,
            onClick: () => unawaited(
              context
                  .readProvider(
                    providerSettingsProvider(
                      component.instanceId!,
                      profile: component.profile,
                    ).notifier,
                  )
                  .refresh(),
            ),
            [.text('Try again')],
          ),
        ])
      else if (data != null) ...[
        div(classes: 'hermuse-provider-settings-list', [
          for (final provider in data.providers)
            _providerCard(
              context,
              notifier,
              provider,
              data,
              instance,
              dashboardUrl,
            ),
        ]),
        if (data.oauthProviders.isNotEmpty) ...[
          h3([.text('Sign in with a provider')]),
          div(classes: 'hermuse-provider-settings-list', [
            for (final oauth in data.oauthProviders)
              _oauthCard(context, notifier, oauth, instance, dashboardUrl),
          ]),
        ],
        if (settings.isLoading)
          p(
            attributes: {'role': 'status'},
            [.text('Refreshing provider choices…')],
          ),
      ],
      if (_error != null)
        p(
          classes: 'hermuse-provider-settings-error',
          attributes: {'role': 'alert'},
          [.text(_error!)],
        ),
      if (_message != null)
        p(attributes: {'role': 'status'}, [.text(_message!)]),
      div(classes: 'hermuse-provider-settings-actions', [
        button(
          type: .button,
          disabled: _busy || settings.isLoading,
          onClick: () => unawaited(notifier.refresh()),
          [
            _busy
                ? .text('Refreshing…')
                : .text('Refresh providers and models'),
          ],
        ),
      ]),
    ]);
  }

  Component _providerCard(
    BuildContext context,
    ProviderSettings notifier,
    ProviderModelOption provider,
    ProviderSettingsData data,
    HermesInstance? instance,
    String? dashboardUrl,
  ) {
    final credential =
        data.credentialForProvider(provider.slug) ??
        data.credentialFor(provider.keyEnv);
    final keyEnv = data.keyEnvForProvider(provider.slug);
    final canEdit =
        (provider.authType == 'api_key' ||
            (provider.authType == null && credential?.isPassword == true)) &&
        keyEnv != null &&
        credential != null &&
        credential.isPassword &&
        !credential.channelManaged &&
        !credential.custom;
    final selected = _selectedModel(provider, data);
    return div(classes: 'hermuse-provider-settings-card', [
      h3([.text(provider.name)]),
      if (canEdit) ...[
        p([
          .text(
            credential.isSet
                ? 'Credential saved in Hermes.'
                : 'Not configured.',
          ),
        ]),
        input<String>(
          type: .password,
          value: _credentialValues[provider.slug] ?? '',
          classes: 'hermuse-provider-settings-input',
          attributes: {'aria-label': '${provider.name} API key'},
          onInput: (value) => _credentialValues[provider.slug] = value,
        ),
        div(classes: 'hermuse-provider-settings-actions', [
          button(
            type: .button,
            disabled: _busy,
            onClick: () =>
                unawaited(_saveCredential(context, notifier, provider.slug)),
            [_busy ? .text('Saving…') : .text('Save credential')],
          ),
          if (credential.isSet)
            button(
              type: .button,
              disabled: _busy,
              onClick: () => unawaited(
                _deleteCredential(context, notifier, credential.key),
              ),
              [.text('Remove')],
            ),
        ]),
      ] else ...[
        p([
          .text(
            provider.warning ?? 'Credential setup is not available here. Use the Hermes Dashboard to configure this provider.',
          ),
        ]),
        _dashboardLink(instance, dashboardUrl),
      ],
      if (provider.models.isNotEmpty &&
          (provider.authenticated == true ||
              credential?.isSet == true ||
              data.defaultProvider == provider.slug)) ...[
        label([.text('Available model')]),
        select(
          value: selected,
          classes: 'hermuse-provider-settings-select',
          attributes: {'aria-label': 'Available models for ${provider.name}'},
          onChange: (values) {
            if (values.isNotEmpty) {
              setState(() => _selectedModels[provider.slug] = values.first);
            }
          },
          [
            for (final model in provider.models)
              option(value: model, selected: model == selected, [.text(model)]),
          ],
        ),
        button(
          type: .button,
          disabled: _busy || selected.isEmpty,
          onClick: () => unawaited(
            _setDefault(context, notifier, provider.slug, selected),
          ),
          [
            .text(
              data.defaultProvider == provider.slug &&
                      data.defaultModel == selected
                  ? 'Default model'
                  : 'Set as default',
            ),
          ],
        ),
      ],
    ]);
  }

  String _selectedModel(
    ProviderModelOption provider,
    ProviderSettingsData data,
  ) {
    final current =
        _selectedModels[provider.slug] ??
        (data.defaultProvider == provider.slug ? data.defaultModel : '');
    final selected = provider.models.contains(current)
        ? current
        : provider.models.firstOrNull ?? '';
    _selectedModels[provider.slug] = selected;
    return selected;
  }

  Component _oauthCard(
    BuildContext context,
    ProviderSettings notifier,
    OAuthProviderOption provider,
    HermesInstance? instance,
    String? dashboardUrl,
  ) => div(classes: 'hermuse-provider-settings-card', [
    h3([.text(provider.name)]),
    p([
      .text(
        provider.supportsDeviceLogin && notifier.canStartOAuth
            ? provider.connected
                  ? 'Connected through Hermes.'
                  : 'Sign-in is handled by Hermes.'
            : provider.supportsDeviceLogin
            ? 'This sign-in needs a Hermes session token; use the Dashboard. An API key will not be requested.'
            : provider.disconnectHint ?? 'This sign-in flow is not supported in the app. Use the Hermes Dashboard; an API key will not be requested.',
      ),
    ]),
    div(classes: 'hermuse-provider-settings-actions', [
      if (provider.supportsDeviceLogin && notifier.canStartOAuth)
        button(
          type: .button,
          disabled: _busy,
          onClick: () => unawaited(_startOAuth(context, notifier, provider.id)),
          [.text(provider.connected ? 'Reconnect' : 'Connect')],
        )
      else
        _dashboardLink(instance, dashboardUrl),
      if (provider.connected &&
          provider.disconnectable &&
          notifier.canDisconnectOAuth)
        button(
          type: .button,
          disabled: _busy,
          onClick: () =>
              unawaited(_disconnectOAuth(context, notifier, provider.id)),
          [.text('Disconnect')],
        ),
    ]),
    if (_oauthProvider == provider.id && _oauthUrl != null) ...[
      a(
        href: _oauthUrl!,
        target: .blank,
        attributes: {
          'rel': 'noopener noreferrer',
          'referrerpolicy': 'no-referrer',
        },
        classes: 'hermuse-provider-settings-link',
        [.text('Open provider sign-in')],
      ),
      if (_oauthCode != null)
        p(
          attributes: {'role': 'status'},
          [
            .text('Enter code '),
            code([.text(_oauthCode!)]),
            .text(' to finish signing in.'),
          ],
        ),
    ],
  ]);

  Component _dashboardSection(
    BuildContext context,
    HermesInstance? instance,
    String? savedUrl,
    AsyncValue<String?> state,
  ) {
    if (instance == null) {
      return section(classes: 'hermuse-settings-section', [
        h2([.text('Hermes Dashboard')]),
        p([.text('The selected instance is not available.')]),
      ]);
    }
    final launchUrl = dashboardLaunchUri(instance, savedUrl);
    return section(classes: 'hermuse-settings-section', [
      h2([.text('Hermes Dashboard')]),
      p([
        .text(
          'Set an optional Dashboard origin for this instance. The address is stored locally and must use HTTPS outside this device.',
        ),
      ]),
      input<String>(
        type: .url,
        value: _dashboardDraft,
        classes: 'hermuse-provider-settings-input',
        attributes: {'aria-label': 'Hermes Dashboard URL'},
        onInput: (value) => setState(() {
          _dashboardDraft = value;
          _dashboardDirty = true;
        }),
      ),
      if (state.hasError)
        p(classes: 'hermuse-provider-settings-error', [
          .text('Could not load the saved Dashboard URL.'),
        ]),
      div(classes: 'hermuse-provider-settings-actions', [
        button(
          type: .button,
          disabled: _busy || !_dashboardDirty,
          onClick: () => unawaited(_saveDashboard(context)),
          [_busy ? .text('Saving…') : .text('Save URL')],
        ),
        if (launchUrl != null)
          a(
            href: launchUrl.toString(),
            target: .blank,
            attributes: {'rel': 'noopener noreferrer'},
            classes: 'hermuse-provider-settings-link',
            [.text('Open Hermes Dashboard')],
          )
        else
          span([.text('Set a Dashboard origin to open this Relay instance.')]),
        if (savedUrl != null && savedUrl.isNotEmpty)
          button(
            type: .button,
            disabled: _busy,
            onClick: () => unawaited(
              context
                  .readProvider(
                    dashboardAccessUrlProvider(component.instanceId!).notifier,
                  )
                  .clear()
                  .then(
                    (_) => setState(() {
                      _dashboardDraft = '';
                      _dashboardDirty = false;
                    }),
                  ),
            ),
            [.text('Clear URL')],
          ),
      ]),
    ]);
  }

  Component _dashboardLink(HermesInstance? instance, String? dashboardUrl) {
    final uri = instance == null
        ? null
        : dashboardLaunchUri(instance, dashboardUrl);
    if (uri == null) return .empty();
    return a(
      href: uri.toString(),
      target: .blank,
      attributes: {'rel': 'noopener noreferrer'},
      classes: 'hermuse-provider-settings-link',
      [.text('Open Hermes Dashboard')],
    );
  }

  Future<void> _saveCredential(
    BuildContext context,
    ProviderSettings notifier,
    String provider,
  ) async {
    final value = _credentialValues[provider] ?? '';
    if (value.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
      _oauthUrl = null;
      _oauthCode = null;
    });
    try {
      await notifier.saveCredential(provider, value);
      _credentialValues.remove(provider);
      if (mounted) setState(() => _message = 'Credential saved in Hermes.');
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not save this credential.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteCredential(
    BuildContext context,
    ProviderSettings notifier,
    String key,
  ) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await notifier.deleteCredential(key);
      if (mounted) setState(() => _message = 'Credential removed from Hermes.');
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not remove this credential.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setDefault(
    BuildContext context,
    ProviderSettings notifier,
    String provider,
    String model,
  ) async {
    if (_busy || model.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await notifier.setDefaultModel(provider, model);
      if (mounted) setState(() => _message = 'Default model updated.');
    } on ExpensiveModelConfirmation catch (error) {
      if (mounted) {
        setState(
          () => _error =
              'Open the Hermes Dashboard to confirm this model: ${error.message}',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not update the default model.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _startOAuth(
    BuildContext context,
    ProviderSettings notifier,
    String provider,
  ) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
      _oauthUrl = null;
      _oauthCode = null;
    });
    try {
      final result = await notifier.startOAuth(provider);
      if (!mounted) return;
      final session = result['session_id'] as String?;
      final rawUrl = result['verification_url'] as String?;
      final code = result['user_code'] as String?;
      final uri = rawUrl == null ? null : Uri.tryParse(rawUrl);
      if (session == null ||
          uri == null ||
          !const {'http', 'https'}.contains(uri.scheme) ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty) {
        throw StateError('Unsafe or unsupported verification URL.');
      }
      _oauthProvider = provider;
      _oauthSession = session;
      _oauthUrl = uri.toString();
      _oauthCode = code;
      setState(
        () => _message = code == null
            ? 'Open the provider sign-in link to continue.'
            : 'Enter code $code in the provider sign-in page.',
      );
      final interval = (result['poll_interval'] as num?)?.toInt() ?? 5;
      _oauthTimer?.cancel();
      _oauthTimer = Timer.periodic(
        Duration(seconds: interval.clamp(2, 30).toInt()),
        (_) => unawaited(_pollOAuth(notifier)),
      );
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not start provider sign-in.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pollOAuth(ProviderSettings notifier) async {
    final provider = _oauthProvider;
    final session = _oauthSession;
    if (provider == null || session == null) return;
    try {
      final result = await notifier.pollOAuth(provider, session);
      final status = result['status'];
      if (status == 'approved' ||
          status == 'denied' ||
          status == 'expired' ||
          status == 'error') {
        _oauthTimer?.cancel();
        if (mounted) {
          setState(() {
            _oauthProvider = null;
            _oauthSession = null;
            _oauthUrl = null;
            _oauthCode = null;
            _message = status == 'approved'
                ? 'Provider sign-in completed.'
                : 'Provider sign-in did not complete. Try again.';
          });
        }
      }
    } catch (_) {
      _oauthTimer?.cancel();
      if (mounted) setState(() => _error = 'Could not check provider sign-in.');
    }
  }

  Future<void> _disconnectOAuth(
    BuildContext context,
    ProviderSettings notifier,
    String provider,
  ) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await notifier.disconnectOAuth(provider);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not disconnect this provider.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveDashboard(BuildContext context) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await context
          .readProvider(
            dashboardAccessUrlProvider(component.instanceId!).notifier,
          )
          .save(_dashboardDraft);
      if (mounted) setState(() => _dashboardDirty = false);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Enter a safe HTTPS Dashboard origin.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

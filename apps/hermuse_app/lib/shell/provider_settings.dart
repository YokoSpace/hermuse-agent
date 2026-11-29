import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hermes_client/hermes_client.dart';
import 'package:hermuse_state/hermuse_state.dart';
import 'package:yellow_stick_ui/yellow_stick_ui.dart';
import 'package:yellow_stick_ui_core/yellow_stick_ui_core.dart';

import '../platform/open_url.dart';

final class ProviderSettingsSection extends ConsumerStatefulWidget {
  const ProviderSettingsSection({
    required this.instanceId,
    required this.profile,
    super.key,
  });

  final String instanceId;
  final String profile;

  @override
  ConsumerState<ProviderSettingsSection> createState() =>
      _ProviderSettingsSectionState();
}

final class _ProviderSettingsSectionState
    extends ConsumerState<ProviderSettingsSection> {
  final _dashboardUrl = TextEditingController();
  final _credentialInputs = <String, TextEditingController>{};
  final _selectedModels = <String, String>{};
  Timer? _oauthTimer;
  String? _oauthProvider;
  String? _oauthSession;
  String? _oauthMessage;
  String? _error;
  String? _message;
  bool _busy = false;
  bool _dashboardDirty = false;

  @override
  void dispose() {
    _oauthTimer?.cancel();
    _dashboardUrl.clear();
    _dashboardUrl.dispose();
    for (final controller in _credentialInputs.values) {
      controller.clear();
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _saveCredential(String provider) async {
    final input = _credentialInputs[provider];
    if (input == null || input.text.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      await ref
          .read(
            providerSettingsProvider(
              widget.instanceId,
              profile: widget.profile,
            ).notifier,
          )
          .saveCredential(provider, input.text);
      if (!mounted) return;
      input.clear();
      if (mounted) setState(() => _message = 'Credential saved in Hermes.');
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not save this credential.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteCredential(String key) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      await ref
          .read(
            providerSettingsProvider(
              widget.instanceId,
              profile: widget.profile,
            ).notifier,
          )
          .deleteCredential(key);
      if (mounted) setState(() => _message = 'Credential removed from Hermes.');
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not remove this credential.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setDefault(String provider, String model) async {
    if (_busy || model.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      await ref
          .read(
            providerSettingsProvider(
              widget.instanceId,
              profile: widget.profile,
            ).notifier,
          )
          .setDefaultModel(provider, model);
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

  Future<void> _disconnectOAuth(String provider) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(
            providerSettingsProvider(
              widget.instanceId,
              profile: widget.profile,
            ).notifier,
          )
          .disconnectOAuth(provider);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not disconnect this provider.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openDashboard(
    HermesInstance? instance,
    String? configuredUrl,
  ) async {
    final url = instance == null
        ? null
        : dashboardLaunchUri(instance, configuredUrl);
    if (url == null) {
      if (mounted) {
        setState(
          () => _error = 'Set a Dashboard URL for this Relay instance first.',
        );
      }
      return;
    }
    try {
      await openExternalUrl(url.toString());
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not open the Dashboard.');
    }
  }

  Future<void> _startOAuth(String provider) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
      _oauthMessage = null;
    });
    try {
      final result = await ref
          .read(
            providerSettingsProvider(
              widget.instanceId,
              profile: widget.profile,
            ).notifier,
          )
          .startOAuth(provider);
      if (!mounted) return;
      final verificationUrl = result['verification_url'] as String?;
      final userCode = result['user_code'] as String?;
      final sessionId = result['session_id'] as String?;
      if (verificationUrl == null || sessionId == null) {
        throw StateError('Unsupported OAuth flow.');
      }
      _oauthProvider = provider;
      _oauthSession = sessionId;
      if (mounted) {
        setState(
          () => _oauthMessage = userCode == null
              ? 'Finish signing in in the browser.'
              : 'Enter code $userCode in the browser to finish signing in.',
        );
      }
      await openExternalUrl(verificationUrl);
      if (!mounted) return;
      final interval = (result['poll_interval'] as num?)?.toInt() ?? 5;
      _oauthTimer?.cancel();
      _oauthTimer = Timer.periodic(
        Duration(seconds: interval.clamp(2, 30).toInt()),
        (_) {
          unawaited(_pollOAuth());
        },
      );
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not start provider sign-in.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pollOAuth() async {
    final provider = _oauthProvider;
    final session = _oauthSession;
    if (provider == null || session == null) return;
    try {
      final result = await ref
          .read(
            providerSettingsProvider(
              widget.instanceId,
              profile: widget.profile,
            ).notifier,
          )
          .pollOAuth(provider, session);
      final status = result['status'];
      if (status == 'approved') {
        _oauthTimer?.cancel();
        if (mounted) {
          setState(() {
            _oauthProvider = null;
            _oauthSession = null;
            _oauthMessage = 'Provider sign-in completed.';
          });
        }
      } else if (status == 'denied' ||
          status == 'expired' ||
          status == 'error') {
        _oauthTimer?.cancel();
        if (mounted) {
          setState(() {
            _oauthProvider = null;
            _oauthSession = null;
            _oauthMessage = 'Provider sign-in did not complete. Try again.';
          });
        }
      }
    } catch (_) {
      _oauthTimer?.cancel();
      if (mounted) setState(() => _error = 'Could not check provider sign-in.');
    }
  }

  Future<void> _saveDashboardUrl() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      await ref
          .read(dashboardAccessUrlProvider(widget.instanceId).notifier)
          .save(_dashboardUrl.text);
      if (mounted) {
        setState(() {
          _dashboardDirty = false;
          _message = 'Dashboard address saved for this instance.';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Enter a safe HTTPS Dashboard origin.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clearDashboardUrl() async {
    await ref
        .read(dashboardAccessUrlProvider(widget.instanceId).notifier)
        .clear();
    if (mounted) {
      setState(() {
        _dashboardUrl.clear();
        _dashboardDirty = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = YsTheme.of(context);
    if (widget.instanceId.isEmpty) {
      return _section(
        palette,
        'Providers and models',
        const Text('Open an instance to manage its providers and models.'),
      );
    }

    final settings = ref.watch(
      providerSettingsProvider(widget.instanceId, profile: widget.profile),
    );
    final dashboard = ref.watch(dashboardAccessUrlProvider(widget.instanceId));
    final instance = ref.watch(registryProvider).value?.byId(widget.instanceId);
    final configuredUrl = dashboard.value;
    if (!_dashboardDirty &&
        configuredUrl != null &&
        _dashboardUrl.text != configuredUrl) {
      _dashboardUrl.text = configuredUrl;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _section(
          palette,
          'Providers and models',
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Credentials are sent to Hermes and are not saved by Hermuse.',
                style: YsType.body.flutter.copyWith(
                  color: palette.contentMutedColor,
                ),
              ),
              const SizedBox(height: YsSpace.md),
              if (settings.isLoading && settings.value == null)
                const Text('Loading providers…')
              else if (settings.hasError && settings.value == null)
                Wrap(
                  spacing: YsSpace.sm,
                  children: [
                    const Text('Could not load provider settings.'),
                    YsButton.neutral(
                      label: 'Try again',
                      onPressed: () => ref.invalidate(
                        providerSettingsProvider(
                          widget.instanceId,
                          profile: widget.profile,
                        ),
                      ),
                    ),
                  ],
                )
              else if (settings.value case final data?) ...[
                for (final provider in data.providers)
                  _providerCard(
                    palette,
                    provider,
                    data,
                    instance,
                    configuredUrl,
                  ),
                if (data.oauthProviders.isNotEmpty) ...[
                  const SizedBox(height: YsSpace.lg),
                  Text(
                    'Sign in with a provider',
                    style: YsType.heading.flutter,
                  ),
                  const SizedBox(height: YsSpace.sm),
                  for (final oauth in data.oauthProviders)
                    Padding(
                      padding: const EdgeInsets.only(bottom: YsSpace.sm),
                      child: _oauthRow(palette, oauth, instance, configuredUrl),
                    ),
                ],
              ],
              if (settings.isLoading && settings.value != null)
                const Padding(
                  padding: EdgeInsets.only(top: YsSpace.sm),
                  child: Text('Refreshing provider choices…'),
                ),
              if (_error != null) ...[
                const SizedBox(height: YsSpace.sm),
                Text(
                  _error!,
                  style: YsType.body.flutter.copyWith(
                    color: palette.errorColor,
                  ),
                ),
              ],
              if (_message != null || _oauthMessage != null) ...[
                const SizedBox(height: YsSpace.sm),
                Text(
                  _message ?? _oauthMessage!,
                  style: YsType.caption.flutter.copyWith(
                    color: palette.contentMutedColor,
                  ),
                ),
              ],
              Align(
                alignment: Alignment.centerLeft,
                child: YsButton.neutral(
                  label: _busy ? 'Refreshing…' : 'Refresh providers and models',
                  onPressed: _busy || settings.isLoading
                      ? null
                      : () => ref
                            .read(
                              providerSettingsProvider(
                                widget.instanceId,
                                profile: widget.profile,
                              ).notifier,
                            )
                            .refresh(),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: YsSpace.lg),
        _section(
          palette,
          'Hermes Dashboard',
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Set an optional Dashboard origin for this instance. The address is stored locally and must use HTTPS outside this device.',
                style: YsType.body.flutter.copyWith(
                  color: palette.contentMutedColor,
                ),
              ),
              const SizedBox(height: YsSpace.md),
              YsField(
                label: 'Dashboard URL',
                child: YsInputBox(
                  controller: _dashboardUrl,
                  semanticLabel: 'Hermes Dashboard URL',
                  placeholder: 'https://dashboard.example.com',
                  url: true,
                  onChanged: (_) => _dashboardDirty = true,
                ),
              ),
              const SizedBox(height: YsSpace.md),
              Wrap(
                spacing: YsSpace.sm,
                runSpacing: YsSpace.sm,
                children: [
                  YsButton.primary(
                    label: _busy ? 'Saving…' : 'Save URL',
                    onPressed: _busy ? null : _saveDashboardUrl,
                  ),
                  YsButton.neutral(
                    label: 'Open Hermes Dashboard',
                    onPressed: instance == null || dashboard.isLoading
                        ? null
                        : () => _openDashboard(instance, configuredUrl),
                  ),
                  if (configuredUrl != null && configuredUrl.isNotEmpty)
                    YsButton.neutral(
                      label: 'Clear URL',
                      onPressed: _busy ? null : _clearDashboardUrl,
                    ),
                ],
              ),
              if (dashboard.hasError)
                const Padding(
                  padding: EdgeInsets.only(top: YsSpace.sm),
                  child: Text('Could not load the saved Dashboard URL.'),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _providerCard(
    YsPalette palette,
    ProviderModelOption provider,
    ProviderSettingsData data,
    HermesInstance? instance,
    String? configuredUrl,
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
    return Padding(
      padding: const EdgeInsets.only(bottom: YsSpace.md),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: palette.canvasColor,
          borderRadius: BorderRadius.circular(YsRadius.row),
          border: Border.all(color: palette.lineColor, width: ysHairline),
        ),
        child: Padding(
          padding: const EdgeInsets.all(YsSpace.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(provider.name, style: YsType.heading.flutter),
              if (credential != null && canEdit) ...[
                const SizedBox(height: YsSpace.sm),
                Text(
                  credential.isSet
                      ? 'Credential saved in Hermes.'
                      : 'Not configured.',
                  style: YsType.caption.flutter.copyWith(
                    color: palette.contentMutedColor,
                  ),
                ),
                const SizedBox(height: YsSpace.sm),
                YsInputBox(
                  controller: _credentialInputs.putIfAbsent(
                    provider.slug,
                    TextEditingController.new,
                  ),
                  semanticLabel: '${provider.name} API key',
                  placeholder: credential.isSet
                      ? 'Enter a replacement key'
                      : 'Paste an API key',
                  obscure: true,
                ),
                const SizedBox(height: YsSpace.sm),
                Wrap(
                  spacing: YsSpace.sm,
                  children: [
                    YsButton.primary(
                      label: _busy ? 'Saving…' : 'Save credential',
                      onPressed: _busy
                          ? null
                          : () => _saveCredential(provider.slug),
                    ),
                    if (credential.isSet)
                      YsButton.neutral(
                        label: 'Remove',
                        onPressed: _busy
                            ? null
                            : () => _deleteCredential(credential.key),
                      ),
                  ],
                ),
              ] else ...[
                const SizedBox(height: YsSpace.sm),
                Text(
                  provider.warning ?? 'Credential setup is not available here. Use the Hermes Dashboard to configure this provider.',
                  style: YsType.body.flutter.copyWith(
                    color: palette.contentMutedColor,
                  ),
                ),
                const SizedBox(height: YsSpace.sm),
                Align(
                  alignment: Alignment.centerLeft,
                  child: YsButton.neutral(
                    label: 'Open Hermes Dashboard',
                    onPressed: () => _openDashboard(instance, configuredUrl),
                  ),
                ),
              ],
              if (provider.models.isNotEmpty) ...[
                const SizedBox(height: YsSpace.md),
                YsField(
                  label: 'Available model',
                  child: YsSelect(
                    value: selected,
                    placeholder: 'Choose a model',
                    semanticLabel: 'Available models for ${provider.name}',
                    options: [
                      for (final model in provider.models) (model, model),
                    ],
                    onChanged: (model) =>
                        setState(() => _selectedModels[provider.slug] = model),
                  ),
                ),
                const SizedBox(height: YsSpace.sm),
                Align(
                  alignment: Alignment.centerLeft,
                  child: YsButton.neutral(
                    label:
                        data.defaultProvider == provider.slug &&
                            data.defaultModel == selected
                        ? 'Default model'
                        : 'Set as default',
                    onPressed: _busy || selected.isEmpty
                        ? null
                        : () => _setDefault(provider.slug, selected),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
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

  Widget _oauthRow(
    YsPalette palette,
    OAuthProviderOption provider,
    HermesInstance? instance,
    String? configuredUrl,
  ) {
    final canStartOAuth = ref
        .read(
          providerSettingsProvider(
            widget.instanceId,
            profile: widget.profile,
          ).notifier,
        )
        .canStartOAuth;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.canvasColor,
        borderRadius: BorderRadius.circular(YsRadius.row),
        border: Border.all(color: palette.lineColor, width: ysHairline),
      ),
      child: Padding(
        padding: const EdgeInsets.all(YsSpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(provider.name, style: YsType.body.flutter),
            const SizedBox(height: YsSpace.xs),
            Text(
              provider.supportsDeviceLogin && canStartOAuth
                  ? provider.connected
                        ? 'Connected through Hermes.'
                        : 'Sign-in is handled by Hermes.'
                  : provider.supportsDeviceLogin
                  ? 'This sign-in needs a Hermes session token; use the Dashboard. An API key will not be requested.'
                  : provider.disconnectHint ?? 'This sign-in flow is not supported in the app. Use the Hermes Dashboard; an API key will not be requested.',
              style: YsType.caption.flutter.copyWith(
                color: palette.contentMutedColor,
              ),
            ),
            const SizedBox(height: YsSpace.sm),
            Wrap(
              spacing: YsSpace.sm,
              children: [
                YsButton.neutral(
                  label: provider.supportsDeviceLogin && canStartOAuth
                      ? provider.connected
                            ? 'Reconnect'
                            : 'Connect'
                      : 'Open Hermes Dashboard',
                  onPressed: _busy
                      ? null
                      : provider.supportsDeviceLogin && canStartOAuth
                      ? () => _startOAuth(provider.id)
                      : () => _openDashboard(instance, configuredUrl),
                ),
                if (provider.connected &&
                    provider.disconnectable &&
                    ref
                        .read(
                          providerSettingsProvider(
                            widget.instanceId,
                            profile: widget.profile,
                          ).notifier,
                        )
                        .canDisconnectOAuth)
                  YsButton.neutral(
                    label: 'Disconnect',
                    onPressed: _busy
                        ? null
                        : () => _disconnectOAuth(provider.id),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _section(YsPalette palette, String title, Widget child) =>
      DecoratedBox(
        decoration: BoxDecoration(
          color: palette.paperColor,
          borderRadius: BorderRadius.circular(YsRadius.bubble),
        ),
        child: Padding(
          padding: const EdgeInsets.all(YsSpace.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: YsType.title.flutter),
              const SizedBox(height: YsSpace.md),
              child,
            ],
          ),
        ),
      );
}

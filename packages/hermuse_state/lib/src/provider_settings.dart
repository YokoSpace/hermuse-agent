import 'package:hermes_client/hermes_client.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'connections.dart';
import 'model_selection.dart';
import 'onboarding.dart' show ExpensiveModelConfirmation, restClientProvider;
import 'providers.dart' show hermuseDatabaseProvider;

part 'provider_settings.g.dart';

final class ProviderCredential {
  const ProviderCredential({
    required this.key,
    required this.isSet,
    required this.isPassword,
    required this.provider,
    required this.providerLabel,
    required this.description,
    required this.url,
    required this.channelManaged,
    required this.custom,
  });

  final String key;
  final bool isSet;
  final bool isPassword;
  final String provider;
  final String providerLabel;
  final String description;
  final String? url;
  final bool channelManaged;
  final bool custom;

  factory ProviderCredential.fromJson(String key, Map<String, Object?> json) =>
      ProviderCredential(
        key: key,
        isSet: json['is_set'] == true,
        isPassword: json['is_password'] == true,
        provider: json['provider'] as String? ?? '',
        providerLabel: json['provider_label'] as String? ?? '',
        description: json['description'] as String? ?? '',
        url: json['url'] as String?,
        channelManaged: json['channel_managed'] == true,
        custom: json['custom'] == true,
      );
}

final class ProviderModelOption {
  const ProviderModelOption({
    required this.slug,
    required this.name,
    required this.models,
    required this.keyEnv,
    required this.authType,
    required this.authenticated,
    required this.warning,
  });

  final String slug;
  final String name;
  final List<String> models;
  final String? keyEnv;
  final String? authType;
  final bool? authenticated;
  final String? warning;

  factory ProviderModelOption.fromJson(ModelOptionProvider option) =>
      ProviderModelOption(
        slug: option.slug,
        name: option.name,
        models: option.models ?? const [],
        keyEnv: option.keyEnv,
        authType: option.authType,
        authenticated: option.authenticated,
        warning: option.warning,
      );
}

final class OAuthProviderOption {
  const OAuthProviderOption({
    required this.id,
    required this.name,
    required this.flow,
    required this.disconnectable,
    required this.disconnectHint,
    required this.connected,
  });

  final String id;
  final String name;
  final String flow;
  final bool disconnectable;
  final String? disconnectHint;
  final bool connected;

  bool get supportsDeviceLogin => flow == 'device_code';

  factory OAuthProviderOption.fromJson(Map<String, Object?> json) =>
      OAuthProviderOption(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        flow: json['flow'] as String? ?? '',
        disconnectable: json['disconnectable'] == true,
        disconnectHint: json['disconnect_hint'] as String?,
        connected: switch (json['status']) {
          final Map<String, Object?> status =>
            status['connected'] == true ||
                status['authenticated'] == true ||
                status['logged_in'] == true ||
                status['status'] == 'connected',
          _ => false,
        },
      );
}

final class ProviderSettingsData {
  const ProviderSettingsData({
    required this.providers,
    required this.credentials,
    required this.oauthProviders,
    required this.defaultProvider,
    required this.defaultModel,
  });

  final List<ProviderModelOption> providers;
  final List<ProviderCredential> credentials;
  final List<OAuthProviderOption> oauthProviders;
  final String defaultProvider;
  final String defaultModel;

  ProviderCredential? credentialFor(String? key) {
    if (key == null) return null;
    for (final credential in credentials) {
      if (credential.key == key) return credential;
    }
    return null;
  }

  ProviderCredential? credentialForProvider(String provider) => credentials
      .where((credential) => credential.provider == provider)
      .firstOrNull;

  String? keyEnvForProvider(String provider) {
    final option = providers.where((p) => p.slug == provider).firstOrNull;
    return option?.keyEnv ?? credentialForProvider(provider)?.key;
  }

  OAuthProviderOption? oauthFor(String provider) {
    for (final oauth in oauthProviders) {
      if (oauth.id == provider) return oauth;
    }
    return null;
  }
}

@Riverpod(keepAlive: true)
class ProviderSettings extends _$ProviderSettings {
  late HermesRestClient _rest;
  late String _profile;

  @override
  Future<ProviderSettingsData> build(
    String instanceId, {
    String? profile,
  }) async {
    _profile = profile ?? 'default';
    _rest = await ref.watch(
      restClientProvider(instanceId, profile: _profile).future,
    );
    return _load();
  }

  Future<void> refresh() => _mutate(() => _loadAndInvalidateModels());

  Future<void> saveCredential(String provider, String value) async {
    final current = state.value;
    final option = current?.providers
        .where((p) => p.slug == provider)
        .firstOrNull;
    final key = option?.keyEnv ?? current?.credentialForProvider(provider)?.key;
    final field = current?.credentialFor(key);
    final acceptsCredential =
        option?.authType == 'api_key' ||
        (option?.authType == null && field?.isPassword == true);
    if (!acceptsCredential ||
        key == null ||
        field == null ||
        !field.isPassword ||
        field.channelManaged ||
        field.custom) {
      throw StateError('This provider does not accept credentials here.');
    }
    if (value.trim().isEmpty) throw ArgumentError('Credential is empty.');
    await _mutate(() async {
      await _rest.setEnvVar(key, value);
      return _loadAndInvalidateModels();
    });
  }

  Future<void> deleteCredential(String key) async {
    final field = state.value?.credentialFor(key);
    if (field == null ||
        !field.isPassword ||
        field.channelManaged ||
        field.custom) {
      throw StateError('This provider credential cannot be removed here.');
    }
    await _mutate(() async {
      await _rest.deleteEnvVar(key);
      return _loadAndInvalidateModels();
    });
  }

  Future<void> setDefaultModel(String provider, String model) async {
    if (!(state.value?.providers.any((p) => p.slug == provider) ?? false)) {
      throw StateError('Unknown provider.');
    }
    final result = await _rest.setModel({
      'scope': 'main',
      'provider': provider,
      'model': model,
    });
    if (result['confirm_required'] == true) {
      throw ExpensiveModelConfirmation(
        message:
            result['confirm_message'] as String? ??
            'This model requires confirmation.',
      );
    }
    if (result['ok'] == false) {
      throw StateError('Hermes rejected the default model selection.');
    }
    await _mutate(() => _loadAndInvalidateModels(refreshModels: true));
  }

  bool get canStartOAuth => _rest.sessionToken != null;

  Future<Map<String, Object?>> startOAuth(String provider) async {
    if (!canStartOAuth) {
      throw StateError(
        'Open the Hermes Dashboard to sign in to this provider.',
      );
    }
    return _rest.startOAuth(provider);
  }

  bool get canDisconnectOAuth => _rest.sessionToken != null;

  Future<Map<String, Object?>> pollOAuth(
    String provider,
    String sessionId,
  ) async {
    final result = await _rest.pollOAuth(provider, sessionId);
    if (result['status'] == 'approved') await refresh();
    return result;
  }

  Future<void> disconnectOAuth(String provider) async {
    if (_rest.sessionToken == null) {
      throw StateError('Open the Hermes Dashboard to disconnect this login.');
    }
    await _mutate(() async {
      await _rest.disconnectOAuthProvider(provider);
      return _loadAndInvalidateModels();
    });
  }

  Future<void> _mutate(Future<ProviderSettingsData> Function() action) async {
    state = const AsyncLoading<ProviderSettingsData>();
    try {
      state = AsyncData(await action());
    } catch (error, stackTrace) {
      state = AsyncError<ProviderSettingsData>(error, stackTrace);
      rethrow;
    }
  }

  Future<ProviderSettingsData> _loadAndInvalidateModels({
    bool refreshModels = true,
  }) async {
    final data = await _load(refreshModels: refreshModels);
    ref.invalidate(connectionCardsProvider(instanceId));
    for (final provider in data.providers) {
      ref.invalidate(
        modelSelectionProvider(instanceId, provider.slug, profile: _profile),
      );
    }
    return data;
  }

  Future<ProviderSettingsData> _load({bool refreshModels = false}) async {
    final values = await Future.wait<Map<String, Object?>>([
      _rest.getModelOptions(includeUnconfigured: true, refresh: refreshModels),
      _rest.getEnvVars(),
      _rest.getProviders(),
    ]);
    final options = ModelOptionsResult.fromJson(values[0]);
    final rawEnv = values[1];
    final rawOauth = values[2]['providers'];
    return ProviderSettingsData(
      providers: [
        for (final provider in options.providers)
          ProviderModelOption.fromJson(provider),
      ],
      credentials: [
        for (final entry in rawEnv.entries)
          if (entry.value is Map<String, Object?>)
            ProviderCredential.fromJson(
              entry.key,
              entry.value as Map<String, Object?>,
            ),
      ],
      oauthProviders: [
        if (rawOauth is List)
          for (final provider in rawOauth)
            if (provider is Map<String, Object?>)
              OAuthProviderOption.fromJson(provider),
      ],
      defaultProvider: options.provider,
      defaultModel: options.model,
    );
  }
}

String _dashboardUrlKey(String instanceId) => 'dashboard_url:$instanceId';

@Riverpod(keepAlive: true)
class DashboardAccessUrl extends _$DashboardAccessUrl {
  late String _instanceId;

  @override
  Future<String?> build(String instanceId) async {
    _instanceId = instanceId;
    return ref
        .watch(hermuseDatabaseProvider)
        .readSetting(_dashboardUrlKey(instanceId));
  }

  Future<void> save(String value) async {
    final normalized = normalizeDashboardOrigin(value);
    await ref
        .read(hermuseDatabaseProvider)
        .writeSetting(_dashboardUrlKey(_instanceId), normalized);
    state = AsyncData(normalized);
  }

  Future<void> clear() async {
    await ref
        .read(hermuseDatabaseProvider)
        .writeSetting(_dashboardUrlKey(_instanceId), '');
    state = const AsyncData(null);
  }
}

String normalizeDashboardOrigin(String value) {
  final uri = Uri.tryParse(value.trim());
  if (uri == null ||
      !const {'http', 'https'}.contains(uri.scheme.toLowerCase()) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      (uri.path.isNotEmpty && uri.path != '/')) {
    throw const FormatException(
      'Enter an HTTP(S) Dashboard origin without a path or credentials.',
    );
  }
  final loopback = const {
    'localhost',
    '127.0.0.1',
    '::1',
  }.contains(uri.host.toLowerCase());
  if (uri.scheme.toLowerCase() != 'https' && !loopback) {
    throw const FormatException(
      'Use HTTPS for a Dashboard URL outside this device.',
    );
  }
  return Uri(
    scheme: uri.scheme.toLowerCase(),
    host: uri.host.toLowerCase(),
    port: uri.hasPort ? uri.port : null,
  ).origin;
}

String? relayUpstreamId(Uri baseUrl) {
  final segments = baseUrl.pathSegments;
  for (var i = 0; i + 1 < segments.length; i++) {
    if (segments[i] == 'hermes' &&
        RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(segments[i + 1])) {
      return segments[i + 1];
    }
  }
  return null;
}

Uri? dashboardLaunchUri(HermesInstance instance, String? configuredOrigin) {
  final origin = configuredOrigin?.trim();
  if (origin == null || origin.isEmpty) {
    if (relayUpstreamId(instance.baseUrl) != null) return null;
    return instance.baseUrl;
  }
  final uri = Uri.parse(normalizeDashboardOrigin(origin));
  final upstreamId = relayUpstreamId(instance.baseUrl);
  if (upstreamId == null) return uri;
  return uri.replace(queryParameters: {'instance': upstreamId});
}

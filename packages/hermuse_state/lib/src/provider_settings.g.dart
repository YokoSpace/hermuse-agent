// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'provider_settings.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(ProviderSettings)
final providerSettingsProvider = ProviderSettingsFamily._();

final class ProviderSettingsProvider
    extends $AsyncNotifierProvider<ProviderSettings, ProviderSettingsData> {
  ProviderSettingsProvider._({
    required ProviderSettingsFamily super.from,
    required (String, {String? profile}) super.argument,
  }) : super(
         retry: null,
         name: r'providerSettingsProvider',
         isAutoDispose: false,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$providerSettingsHash();

  @override
  String toString() {
    return r'providerSettingsProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  ProviderSettings create() => ProviderSettings();

  @override
  bool operator ==(Object other) {
    return other is ProviderSettingsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$providerSettingsHash() => r'44d36b73eece4373d2e89bceddf605be4cfe0bfe';

final class ProviderSettingsFamily extends $Family
    with
        $ClassFamilyOverride<
          ProviderSettings,
          AsyncValue<ProviderSettingsData>,
          ProviderSettingsData,
          FutureOr<ProviderSettingsData>,
          (String, {String? profile})
        > {
  ProviderSettingsFamily._()
    : super(
        retry: null,
        name: r'providerSettingsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: false,
      );

  ProviderSettingsProvider call(String instanceId, {String? profile}) =>
      ProviderSettingsProvider._(
        argument: (instanceId, profile: profile),
        from: this,
      );

  @override
  String toString() => r'providerSettingsProvider';
}

abstract class _$ProviderSettings extends $AsyncNotifier<ProviderSettingsData> {
  late final _$args = ref.$arg as (String, {String? profile});
  String get instanceId => _$args.$1;
  String? get profile => _$args.profile;

  FutureOr<ProviderSettingsData> build(String instanceId, {String? profile});
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref
            as $Ref<AsyncValue<ProviderSettingsData>, ProviderSettingsData>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<
                AsyncValue<ProviderSettingsData>,
                ProviderSettingsData
              >,
              AsyncValue<ProviderSettingsData>,
              Object?,
              Object?
            >;
    return element.handleCreate(
      ref,
      () => build(_$args.$1, profile: _$args.profile),
    );
  }
}

@ProviderFor(DashboardAccessUrl)
final dashboardAccessUrlProvider = DashboardAccessUrlFamily._();

final class DashboardAccessUrlProvider
    extends $AsyncNotifierProvider<DashboardAccessUrl, String?> {
  DashboardAccessUrlProvider._({
    required DashboardAccessUrlFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'dashboardAccessUrlProvider',
         isAutoDispose: false,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$dashboardAccessUrlHash();

  @override
  String toString() {
    return r'dashboardAccessUrlProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  DashboardAccessUrl create() => DashboardAccessUrl();

  @override
  bool operator ==(Object other) {
    return other is DashboardAccessUrlProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$dashboardAccessUrlHash() =>
    r'31b3da7e4d080cfd9f1d4eb4bda6996003db574e';

final class DashboardAccessUrlFamily extends $Family
    with
        $ClassFamilyOverride<
          DashboardAccessUrl,
          AsyncValue<String?>,
          String?,
          FutureOr<String?>,
          String
        > {
  DashboardAccessUrlFamily._()
    : super(
        retry: null,
        name: r'dashboardAccessUrlProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: false,
      );

  DashboardAccessUrlProvider call(String instanceId) =>
      DashboardAccessUrlProvider._(argument: instanceId, from: this);

  @override
  String toString() => r'dashboardAccessUrlProvider';
}

abstract class _$DashboardAccessUrl extends $AsyncNotifier<String?> {
  late final _$args = ref.$arg as String;
  String get instanceId => _$args;

  FutureOr<String?> build(String instanceId);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<String?>, String?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<String?>, String?>,
              AsyncValue<String?>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args));
  }
}

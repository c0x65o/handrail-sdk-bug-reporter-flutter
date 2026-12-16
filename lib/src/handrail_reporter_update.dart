import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'handrail_bug_reporter_config.dart';
import 'handrail_bug_reporter_submission.dart';

/// A store offer for this installation. Never supply a CI head or group-wide
/// build here. A custom distributor must check this tester's entitlement.
class HandrailReporterUpdate {
  const HandrailReporterUpdate({
    required this.version,
    required this.build,
    required this.openStore,
  });
  final String version;
  final String build;
  final Future<bool> Function() openStore;

  static const _channel = MethodChannel('dev.handrail/bug_reporter/update');

  static Future<HandrailReporterUpdate?> check(
    HandrailBugReporterConfig config,
    PackageInfo installed,
  ) async {
    try {
      final offer =
          await (config.updateProvider?.call() ?? _lookup(config, installed))
              .timeout(const Duration(seconds: 2));
      if (offer == null ||
          !RegExp(r'^\d{1,20}$').hasMatch(installed.buildNumber) ||
          !RegExp(r'^\d{1,20}$').hasMatch(offer.build) ||
          BigInt.parse(offer.build) <= BigInt.parse(installed.buildNumber) ||
          !RegExp(r'^\d+(\.\d+){0,3}([-+][\w.-]+)?$').hasMatch(offer.version) ||
          installed.version.trim().isEmpty) return null;
      return offer;
    } catch (_) {
      return null;
    }
  }

  static Future<HandrailReporterUpdate?> _lookup(
    HandrailBugReporterConfig config,
    PackageInfo installed,
  ) async {
    if (kIsWeb ||
        config.projectId.isEmpty ||
        installed.packageName.isEmpty ||
        ![
          TargetPlatform.iOS,
          TargetPlatform.android,
        ].contains(defaultTargetPlatform)) return null;
    final store = await _channel.invokeMapMethod<String, String>('available');
    if (store == null) return null;
    final android = defaultTargetPlatform == TargetPlatform.android;
    final client = HandrailBugReportClient(
      apiBaseUrl: config.apiBaseUrl,
      reportToken: config.reportToken,
      endpointPath: config.endpointPath,
    );
    try {
      final result = await client.lookupUpdate({
        'project_id': config.projectId,
        'environment': config.environment,
        'app_flavor': config.appFlavor ?? config.environment,
        'app_identifier': installed.packageName,
        'platform': android ? 'android' : 'ios',
        'app_version': installed.version,
        'build_number': installed.buildNumber,
        if (android) 'available_build': store['build']!,
        if (!android) 'available_version': store['version']!,
      });
      if (result == null ||
          (android
              ? result['build'] != store['build']
              : result['version'] != store['version'])) return null;
      return HandrailReporterUpdate(
        version: result['version'] as String,
        build: result['build'] as String,
        openStore: () async =>
            await _channel.invokeMethod<bool>('open', store) ?? false,
      );
    } finally {
      client.close();
    }
  }
}

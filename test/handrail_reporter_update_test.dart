import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:handrail_bug_reporter/handrail_bug_reporter.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';

class _Android extends HandrailDeviceMetadataProvider {
  @override
  Future<HandrailDeviceMetadata> read() async =>
      const HandrailDeviceMetadata(platform: 'android');
}

void main() {
  for (final scenario in [
    'newer',
    'same version',
    'current',
    'older',
    'failed',
    'timeout',
    'unavailable'
  ]) {
    testWidgets('store offer $scenario', (tester) async {
      PackageInfo.setMockInitialValues(
          appName: 'Diner',
          packageName: 'test.diner',
          version: '1.0.12',
          buildNumber: '42',
          buildSignature: '');
      final posts = <http.Request>[];
      var opened = false;
      await tester.pumpWidget(MaterialApp(
          home: HandrailBugReporter(
        config: HandrailBugReporterConfig(
            projectId: 'test',
            environment: 'staging',
            appVersion: '1',
            buildNumber: '1',
            reportToken: 'fixture',
            updateProvider: () async {
              if (scenario == 'failed') throw Exception();
              if (scenario == 'timeout')
                return Completer<HandrailReporterUpdate?>().future;
              if (scenario == 'unavailable') return null;
              return HandrailReporterUpdate(
                  version: scenario == 'same version' ? '1.0.12' : '1.0.14',
                  build: scenario == 'current'
                      ? '42'
                      : scenario == 'older'
                          ? '41'
                          : '44',
                  openStore: () async {
                    opened = true;
                    return false;
                  });
            }),
        metadataProvider: _Android(),
        clientFactory: (c) => HandrailBugReportClient(
            apiBaseUrl: c.apiBaseUrl,
            reportToken: c.reportToken,
            httpClient: MockClient((r) async {
              if (r.method == 'POST') posts.add(r);
              return http.Response('{}', 200);
            })),
        child: Builder(
            builder: (context) => Scaffold(
                body: TextButton(
                    onPressed: () => HandrailBugReporter.open(context),
                    child: const Text('Open')))),
      )));
      await tester.tap(find.text('Open'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      final warning = scenario == 'newer' || scenario == 'same version';
      if (warning) {
        expect(find.text("You're using an older version."), findsOneWidget);
        expect(
            find.textContaining(
                scenario == 'newer' ? 'version is 1.0.14.' : '1.0.12 (44)'),
            findsOneWidget);
        await tester.tap(find.text('Update App'));
        await tester.pumpAndSettle();
        expect(opened, isTrue);
      }
      expect(posts, isEmpty);
      await tester.tap(find.text(warning ? 'Submit Bug Anyway' : 'Report bug'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), 'Something broke');
      await tester.pumpAndSettle();
      final send = find.widgetWithText(FilledButton, 'Send');
      await tester.ensureVisible(send);
      await tester.pumpAndSettle();
      await tester.tap(send);
      await tester.pumpAndSettle();
      final body = jsonDecode(posts.single.body);
      expect(body['metadata']?['available_build_at_submission'],
          warning ? '44' : null);
      expect(body['build_number'], '42');
    });
  }
}

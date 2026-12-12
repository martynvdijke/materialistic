import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:materialistic/widgets/version_label.dart';
import 'package:package_info_plus/package_info_plus.dart';

void main() {
  testWidgets('shows the installed version and build number', (tester) async {
    PackageInfo.setMockInitialValues(
      appName: 'Materialistic',
      packageName: 'xyz.vandijke.materialistic',
      version: '3.9.0',
      buildNumber: '3009000',
      buildSignature: '',
    );

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: VersionLabel())),
    );
    await tester.pumpAndSettle();

    expect(find.text('Version 3.9.0 (3009000)'), findsOneWidget);
  });
}

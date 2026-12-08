import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:print_service_app/screens/otp_verification_screen.dart';

void main() {
  testWidgets('a rejected code is cleared, so retyping submits only once', (tester) async {
    final submitted = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: OtpVerificationScreen(
        title: 'Verify',
        subtitle: 'Enter the code',
        onVerify: (code) async {
          submitted.add(code);
          return 'Invalid verification code';
        },
      ),
    ));
    await tester.pump(const Duration(seconds: 1));

    Future<void> type(String code) async {
      for (var i = 0; i < code.length; i++) {
        await tester.enterText(find.byType(TextField).at(i), code[i]);
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pump(const Duration(milliseconds: 500));
    }

    await type('1111');
    await type('2345');
    expect(submitted, ['1111', '2345']);

    await tester.pumpWidget(const SizedBox()); // dispose the resend timer
  });
}

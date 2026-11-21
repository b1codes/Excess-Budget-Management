import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/features/auth/presentation/screens/profile_screen.dart';
import 'package:frontend/features/income/presentation/screens/overtime_screen.dart';

import '../support/e2e.dart';
import '../support/flows.dart';

void settingsJourneys() {
  group('Settings', () {
    e2eTest('profile name and savings split are saved', (tester) async {
      final email = uniqueEmail('profile');
      final api = await BackendProbe.signUp(email, kPassword);
      final app = await E2eApp.launch(tester);
      await submitLogin(tester, email, kPassword);

      await tester.tapOn(find.byTooltip('Profile Settings'));
      await tester.waitFor(find.byType(ProfileScreen));
      // The profile loads (it couldn't while /auth/me was sent without a
      // token).
      await tester.waitFor(find.text(email));
      expect(find.textContaining('Error loading profile'), findsNothing);

      await tester.fillField('Full Name', 'Ada Lovelace');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.waitFor(find.text('Profile updated'));

      // Drag the split all the way to savings.
      final slider = find.byType(Slider);
      await tester.ensureVisible(slider);
      await tester.drag(slider, const Offset(2000, 0));
      await tester.waitFor(find.text('Settings saved'));

      final me = await eventually(
        tester,
        () => api.get('/auth/me'),
        (me) => me['full_name'] == 'Ada Lovelace',
      );
      expect(me['default_savings_ratio'], 1.0);

      // Both survive an app restart.
      await app.close();
      await E2eApp.launch(tester, tokenStore: app.tokenStore);
      await tester.tapOn(find.byTooltip('Profile Settings'));
      await tester.waitFor(find.text('Ada Lovelace'));
      expect(find.text('0% Purchases / 100% Savings'), findsOneWidget);
    });

    e2eTest('overtime settings drive the projection and are saved', (
      tester,
    ) async {
      final email = uniqueEmail('overtime');
      final api = await BackendProbe.signUp(email, kPassword);
      await api.post('/goals', {
        'name': 'Vacation',
        'target_amount': '3000.00',
        'type': 'short_term',
      });
      await E2eApp.launch(tester);
      await submitLogin(tester, email, kPassword);

      await openTab(tester, 'Goals');
      await tester.tapOn(find.text('Overtime Accelerator'));
      await tester.waitFor(find.byType(OvertimeScreen));
      await tester.waitFor(find.text('Net Overtime Hourly Rate'));

      await tester.fillField('Base Hourly Rate', '40');
      await tester.fillField('Multiplier', '1.5');
      await tester.fillField(
        'Estimated Marginal Tax Rate (0.00 to 1.00)',
        '0.25',
      );
      // 40 × 1.5 × (1 − 0.25), before saving: the projection previews the
      // figures being edited.
      await tester.waitFor(find.text('\$45.00 / hr'));

      await tester.tapOn(find.text('Save Settings'));
      await tester.waitFor(find.text('Settings saved successfully.'));
      final settings = await api.get('/income/overtime/settings');
      expect(settings['hourly_base_rate'], '40.00');
      expect(settings['overtime_multiplier'], '1.50');
      expect(settings['estimated_tax_rate'], '0.25');
      expect(find.text('\$45.00 / hr'), findsOneWidget);
    });
  });
}

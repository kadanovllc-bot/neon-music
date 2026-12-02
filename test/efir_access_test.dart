import 'package:flutter_test/flutter_test.dart';
import 'package:neon_music/core/access/efir_access.dart';

void main() {
  group('EfirAccessPolicy', () {
    test('guest has no privileged permissions', () {
      expect(EfirAccessPolicy.permissionsFor(EfirRole.guest), isEmpty);
      expect(
        EfirAccessPolicy.canOpenCreatorCenter(EfirRole.guest),
        isFalse,
      );
    });

    test('creator can publish own content but cannot manage the platform', () {
      expect(
        EfirAccessPolicy.allows(EfirRole.creator, EfirPermission.publishContent),
        isTrue,
      );
      expect(
        EfirAccessPolicy.allows(
          EfirRole.creator,
          EfirPermission.managePlatformSettings,
        ),
        isFalse,
      );
      expect(
        EfirAccessPolicy.canOpenCreatorCenter(EfirRole.creator),
        isFalse,
      );
    });

    test('company receives business workspace access only', () {
      expect(
        EfirAccessPolicy.allows(
          EfirRole.company,
          EfirPermission.manageBusinessWorkspace,
        ),
        isTrue,
      );
      expect(
        EfirAccessPolicy.allows(
          EfirRole.company,
          EfirPermission.manageUsers,
        ),
        isFalse,
      );
      expect(
        EfirAccessPolicy.allows(
          EfirRole.company,
          EfirPermission.viewFinancialReports,
        ),
        isFalse,
      );
    });

    test('finance manager cannot administer users or platform settings', () {
      expect(
        EfirAccessPolicy.allows(
          EfirRole.financeManager,
          EfirPermission.viewFinancialReports,
        ),
        isTrue,
      );
      expect(
        EfirAccessPolicy.allows(
          EfirRole.financeManager,
          EfirPermission.manageUsers,
        ),
        isFalse,
      );
      expect(
        EfirAccessPolicy.allows(
          EfirRole.financeManager,
          EfirPermission.managePlatformSettings,
        ),
        isFalse,
      );
    });

    test('system administrator cannot access financial controls', () {
      expect(
        EfirAccessPolicy.canOpenCreatorCenter(EfirRole.systemAdmin),
        isTrue,
      );
      expect(
        EfirAccessPolicy.allows(
          EfirRole.systemAdmin,
          EfirPermission.manageUsers,
        ),
        isTrue,
      );
      expect(
        EfirAccessPolicy.allows(
          EfirRole.systemAdmin,
          EfirPermission.managePayouts,
        ),
        isFalse,
      );
    });

    test('founder has platform-wide UI permissions', () {
      expect(
        EfirAccessPolicy.canOpenCreatorCenter(EfirRole.founder),
        isTrue,
      );
      for (final permission in EfirPermission.values) {
        expect(
          EfirAccessPolicy.allows(EfirRole.founder, permission),
          isTrue,
          reason: 'Founder should have $permission in the client policy.',
        );
      }
    });

    test('returned permissions cannot mutate the policy', () {
      final permissions = EfirAccessPolicy.permissionsFor(EfirRole.user);
      expect(
        () => permissions.add(EfirPermission.manageUsers),
        throwsUnsupportedError,
      );
      expect(
        EfirAccessPolicy.allows(EfirRole.user, EfirPermission.manageUsers),
        isFalse,
      );
    });
  });
}

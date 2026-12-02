/// Client-side access model for Efir navigation and feature visibility.
///
/// IMPORTANT: this policy is only a UI convenience. It is not an authorization
/// boundary. Every privileged API operation must independently verify the
/// authenticated user's role and permissions on the server. The founder role
/// must only be provisioned through a trusted server-side process.
enum EfirRole {
  guest,
  user,
  creator,
  company,
  moderator,
  financeManager,
  systemAdmin,
  founder,
}

enum EfirPermission {
  viewCreatorCenter,
  managePlatformSettings,
  manageUsers,
  moderateContent,
  viewFinancialReports,
  managePayouts,
  manageBusinessWorkspace,
  publishContent,
  manageOwnContent,
  manageOwnAccount,
}

/// Least-privilege defaults for client-side navigation.
///
/// Do not use this map to authorize network requests or financial operations.
abstract final class EfirAccessPolicy {
  static const Map<EfirRole, Set<EfirPermission>> _permissions = {
    EfirRole.guest: {},
    EfirRole.user: {
      EfirPermission.manageOwnAccount,
    },
    EfirRole.creator: {
      EfirPermission.manageOwnAccount,
      EfirPermission.manageOwnContent,
      EfirPermission.publishContent,
    },
    EfirRole.company: {
      EfirPermission.manageOwnAccount,
      EfirPermission.manageOwnContent,
      EfirPermission.publishContent,
      EfirPermission.manageBusinessWorkspace,
    },
    EfirRole.moderator: {
      EfirPermission.manageOwnAccount,
      EfirPermission.moderateContent,
    },
    EfirRole.financeManager: {
      EfirPermission.manageOwnAccount,
      EfirPermission.viewFinancialReports,
      EfirPermission.managePayouts,
    },
    EfirRole.systemAdmin: {
      EfirPermission.manageOwnAccount,
      EfirPermission.viewCreatorCenter,
      EfirPermission.manageUsers,
      EfirPermission.moderateContent,
      EfirPermission.managePlatformSettings,
    },
    EfirRole.founder: {
      EfirPermission.manageOwnAccount,
      EfirPermission.viewCreatorCenter,
      EfirPermission.managePlatformSettings,
      EfirPermission.manageUsers,
      EfirPermission.moderateContent,
      EfirPermission.viewFinancialReports,
      EfirPermission.managePayouts,
      EfirPermission.manageBusinessWorkspace,
      EfirPermission.publishContent,
      EfirPermission.manageOwnContent,
    },
  };

  static Set<EfirPermission> permissionsFor(EfirRole role) =>
      Set.unmodifiable(_permissions[role] ?? const <EfirPermission>{});

  static bool allows(EfirRole role, EfirPermission permission) =>
      _permissions[role]?.contains(permission) ?? false;

  static bool canOpenCreatorCenter(EfirRole role) =>
      allows(role, EfirPermission.viewCreatorCenter);
}

package main

import (
	"context"
	"net/http"
)

// EfirRole is a server-side authorization role. Values must come from a
// verified identity/session, never directly from request headers or client JSON.
type EfirRole string

const (
	RoleGuest          EfirRole = "guest"
	RoleUser           EfirRole = "user"
	RoleCreator        EfirRole = "creator"
	RoleCompany        EfirRole = "company"
	RoleModerator      EfirRole = "moderator"
	RoleFinanceManager EfirRole = "finance_manager"
	RoleSystemAdmin    EfirRole = "system_admin"
	RoleFounder        EfirRole = "founder"
)

type EfirPermission string

const (
	PermissionViewCreatorCenter       EfirPermission = "creator_center.view"
	PermissionManagePlatformSettings  EfirPermission = "platform.settings.manage"
	PermissionManageUsers             EfirPermission = "users.manage"
	PermissionModerateContent         EfirPermission = "content.moderate"
	PermissionViewFinancialReports    EfirPermission = "finance.reports.view"
	PermissionManagePayouts           EfirPermission = "finance.payouts.manage"
	PermissionManageBusinessWorkspace EfirPermission = "business.workspace.manage"
	PermissionPublishContent          EfirPermission = "content.publish"
	PermissionManageOwnContent        EfirPermission = "content.own.manage"
	PermissionManageOwnAccount        EfirPermission = "account.own.manage"
)

// Principal is populated only after successful server-side authentication.
type Principal struct {
	Subject string
	Role    EfirRole
}

type principalContextKey struct{}

func withPrincipal(ctx context.Context, principal Principal) context.Context {
	return context.WithValue(ctx, principalContextKey{}, principal)
}

func principalFromContext(ctx context.Context) (Principal, bool) {
	principal, ok := ctx.Value(principalContextKey{}).(Principal)
	return principal, ok && principal.Subject != ""
}

var rolePermissions = map[EfirRole]map[EfirPermission]struct{}{
	RoleGuest: {},
	RoleUser: {
		PermissionManageOwnAccount: {},
	},
	RoleCreator: {
		PermissionManageOwnAccount: {},
		PermissionManageOwnContent: {},
		PermissionPublishContent:   {},
	},
	RoleCompany: {
		PermissionManageOwnAccount:        {},
		PermissionManageOwnContent:        {},
		PermissionPublishContent:          {},
		PermissionManageBusinessWorkspace: {},
	},
	RoleModerator: {
		PermissionManageOwnAccount: {},
		PermissionModerateContent:  {},
	},
	RoleFinanceManager: {
		PermissionManageOwnAccount:     {},
		PermissionViewFinancialReports: {},
		PermissionManagePayouts:        {},
	},
	RoleSystemAdmin: {
		PermissionManageOwnAccount:       {},
		PermissionViewCreatorCenter:      {},
		PermissionManageUsers:            {},
		PermissionModerateContent:        {},
		PermissionManagePlatformSettings: {},
	},
	RoleFounder: {
		PermissionManageOwnAccount:        {},
		PermissionViewCreatorCenter:       {},
		PermissionManagePlatformSettings:  {},
		PermissionManageUsers:             {},
		PermissionModerateContent:         {},
		PermissionViewFinancialReports:    {},
		PermissionManagePayouts:           {},
		PermissionManageBusinessWorkspace: {},
		PermissionPublishContent:          {},
		PermissionManageOwnContent:        {},
	},
}

func roleAllows(role EfirRole, permission EfirPermission) bool {
	_, ok := rolePermissions[role][permission]
	return ok
}

// requirePermission is intended to wrap protected API handlers after a
// verified authentication middleware has attached a Principal to the context.
// It deliberately does not infer identity or role from client-controlled headers.
func requirePermission(permission EfirPermission, next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		principal, authenticated := principalFromContext(r.Context())
		if !authenticated {
			writeJSON(w, http.StatusUnauthorized, errorResponse{
				Error: "authentication required", RequestID: requestIDFromContext(r.Context()),
			})
			return
		}
		if !roleAllows(principal.Role, permission) {
			writeJSON(w, http.StatusForbidden, errorResponse{
				Error: "permission denied", RequestID: requestIDFromContext(r.Context()),
			})
			return
		}
		next.ServeHTTP(w, r)
	})
}

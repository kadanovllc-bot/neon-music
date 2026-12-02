package main

import (
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestRolePermissionBoundaries(t *testing.T) {
	tests := []struct {
		name       string
		role       EfirRole
		permission EfirPermission
		want       bool
	}{
		{"guest cannot administer", RoleGuest, PermissionManageUsers, false},
		{"creator can publish", RoleCreator, PermissionPublishContent, true},
		{"creator cannot manage platform", RoleCreator, PermissionManagePlatformSettings, false},
		{"company can manage workspace", RoleCompany, PermissionManageBusinessWorkspace, true},
		{"company cannot manage users", RoleCompany, PermissionManageUsers, false},
		{"finance can view reports", RoleFinanceManager, PermissionViewFinancialReports, true},
		{"finance cannot manage users", RoleFinanceManager, PermissionManageUsers, false},
		{"admin cannot manage payouts", RoleSystemAdmin, PermissionManagePayouts, false},
		{"founder can manage payouts", RoleFounder, PermissionManagePayouts, true},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			if got := roleAllows(test.role, test.permission); got != test.want {
				t.Fatalf("roleAllows(%q, %q) = %v, want %v", test.role, test.permission, got, test.want)
			}
		})
	}
}

func TestRequirePermissionRejectsAnonymousRequest(t *testing.T) {
	called := false
	handler := requirePermission(PermissionManageUsers, http.HandlerFunc(func(http.ResponseWriter, *http.Request) {
		called = true
	}))
	request := httptest.NewRequest(http.MethodGet, "/protected", nil)
	response := httptest.NewRecorder()
	handler.ServeHTTP(response, request)

	if response.Code != http.StatusUnauthorized {
		t.Fatalf("status = %d, want %d", response.Code, http.StatusUnauthorized)
	}
	if called {
		t.Fatal("protected handler must not run for anonymous requests")
	}
}

func TestRequirePermissionRejectsInsufficientRole(t *testing.T) {
	called := false
	handler := requirePermission(PermissionManageUsers, http.HandlerFunc(func(http.ResponseWriter, *http.Request) {
		called = true
	}))
	request := httptest.NewRequest(http.MethodGet, "/protected", nil)
	request = request.WithContext(withPrincipal(request.Context(), Principal{
		Subject: "account-123",
		Role:    RoleCreator,
	}))
	response := httptest.NewRecorder()
	handler.ServeHTTP(response, request)

	if response.Code != http.StatusForbidden {
		t.Fatalf("status = %d, want %d", response.Code, http.StatusForbidden)
	}
	if called {
		t.Fatal("protected handler must not run without permission")
	}
}

func TestRequirePermissionAllowsAuthorizedPrincipal(t *testing.T) {
	called := false
	handler := requirePermission(PermissionManageUsers, http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		called = true
		w.WriteHeader(http.StatusNoContent)
	}))
	request := httptest.NewRequest(http.MethodGet, "/protected", nil)
	request = request.WithContext(withPrincipal(request.Context(), Principal{
		Subject: "trusted-founder-subject",
		Role:    RoleFounder,
	}))
	response := httptest.NewRecorder()
	handler.ServeHTTP(response, request)

	if response.Code != http.StatusNoContent || !called {
		t.Fatalf("authorized request status = %d, handler called = %v", response.Code, called)
	}
}

func TestPrincipalRequiresNonEmptySubject(t *testing.T) {
	_, ok := principalFromContext(withPrincipal(t.Context(), Principal{Role: RoleFounder}))
	if ok {
		t.Fatal("principal without a subject must not be treated as authenticated")
	}
}

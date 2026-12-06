# Efir authentication API contract

Status: implementation contract only. These endpoints are not yet exposed by the HTTP server and do not provide live authentication. The PostgreSQL registration repository and session primitives are implemented but are not yet wired to routes.

## Baseline rules

- HTTPS only in production.
- JSON UTF-8; responses use Cache-Control: no-store.
- Every request receives an X-Request-ID.
- Limit request body size and rate-limit registration, login, and token refresh.
- Do not reveal whether an email or phone number exists. Use the same public error for an unknown account and an incorrect password.
- Hash passwords with Argon2id using parameters benchmarked on the target server. Existing bcrypt hashes may be supported during migration; record the algorithm in auth_identities.password_hash_algorithm.
- Never log passwords, access tokens, refresh tokens, or push tokens.

## Planned endpoints

| Method | Path | Purpose |
|---|---|---|
| POST | /v1/auth/register | Create account and profile in one transaction |
| POST | /v1/auth/login | Verify password and issue token pair |
| POST | /v1/auth/refresh | Rotate refresh token exactly once |
| POST | /v1/auth/logout | Revoke current session |
| POST | /v1/auth/logout-all | Revoke all active user sessions |
| GET | /v1/me | Return current user's profile |
| PATCH | /v1/me/profile | Update current user's profile |
| GET | /v1/me/sessions | List active sessions |
| DELETE | /v1/me/sessions/{id} | Revoke selected session |

## Registration

Example request:

    {
      "email": "user@example.com",
      "password": "long-user-chosen-password",
      "username": "listener",
      "display_name": "Listener"
    }

The server normalizes email and username, validates lengths and allowed characters, checks uniqueness, then creates all records in one transaction:

1. users row;
2. auth_identities row with provider=password and a strong password hash;
3. user_profiles row;
4. initial privacy, notification, and user-preference rows;
5. first session and hashed refresh token.

A uniqueness conflict rolls back the complete transaction. Repeating a request with the same client request identifier must not create duplicates.

## Sessions and refresh-token security

- Generate refresh tokens with a cryptographically secure random generator; store only a cryptographic hash.
- Each rotation creates a new user_sessions row in the same family_id. Atomically revoke the old token with reason=rotated and set replaced_by_session_id.
- Reuse of an already rotated refresh token is a possible theft signal: revoke the entire session family with reason=reuse_detected and require login again.
- Logout revokes one session; logout-all revokes every active session for the user.
- Access tokens are short-lived. Refresh tokens have a bounded lifetime and are associated with a device.
- Validate token and authorization on every protected request.

## Error format

    {
      "error": "invalid_credentials",
      "request_id": "request-id"
    }

Expected status codes: 400 invalid request; 401 missing or invalid authentication; 403 insufficient permissions; 409 uniqueness conflict; 429 rate limit exceeded; 500 internal error without technical details.

## Readiness boundary

This document defines the API contract and readiness boundary. The transactional PostgreSQL registration repository has been implemented, but it has not yet been exercised against a live database in CI. HTTP route wiring, authentication middleware, rate limiting, email or phone verification, and the Flutter client remain incomplete. Accounts must not be described as operational until end-to-end integration tests pass.


## Implemented foundation (not yet live authentication)

The Go API now contains an Argon2id password-hash helper, a PostgreSQL login repository that verifies active password identities and creates a separate device session, signed short-lived access-token primitives (HS256), and opaque refresh-token generation with SHA-256 digest verification. Access-token signing requires a runtime secret of at least 32 bytes; no secret is stored in the repository. The PostgreSQL session store now implements transactional session creation, refresh rotation, expiry handling, single-session revocation, and family-wide revocation when a previously rotated refresh token is reused. Unit tests cover token validation and refresh-token hashing. The current policy uses a 16-byte random salt, 64 MiB memory, 3 iterations, parallelism 2, and a 32-byte derived key. Encoded hashes carry their algorithm parameters. Verification rejects malformed hashes and parameters outside the configured policy before allocating Argon2 memory.

These primitives and repository methods are not yet wired to registration, login, refresh, or logout routes. No authentication endpoint is exposed and no access-token signing key is configured. The PostgreSQL session adapter has not yet been exercised against a live database in CI. Do not treat the API as an account service until the routes, middleware, rate limiting, and end-to-end integration tests are complete.


The current registration repository validates and normalizes email, username, display name, password length, and device label. It hashes the password with the configured Argon2id helper, then creates the user, password identity, profile, default privacy settings, default notification settings, preference document, and initial refresh session in one PostgreSQL transaction. Only the refresh-token digest is persisted. Unique-constraint conflicts are mapped to a generic account-conflict result. The repository is not mounted as an HTTP endpoint; database-backed integration coverage is still required.


The PostgreSQL account repository now supports password login: it normalizes the email, accepts only active users with an Argon2id password identity, compares the submitted password using the bounded verifier, and returns a generic invalid-credentials error for unknown accounts, blocked accounts, unsupported hash algorithms, and incorrect passwords. Successful login creates a new device session and returns the raw refresh token once. This repository method is covered by the PostgreSQL integration test but is not exposed as an HTTP route yet.

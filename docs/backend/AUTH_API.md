# Efir authentication API contract

Status: implementation contract only. These endpoints are not yet connected to PostgreSQL and do not provide live authentication.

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

This document and migration define the contract and data model only. Registration, login, email or phone verification, token signing, rate limiting, PostgreSQL integration, and the Flutter client must be implemented and tested separately before accounts can be described as operational.


## Implemented foundation (not yet live authentication)

The Go API now contains an Argon2id password-hash helper and verification tests. The current policy uses a 16-byte random salt, 64 MiB memory, 3 iterations, parallelism 2, and a 32-byte derived key. Encoded hashes carry their algorithm parameters. Verification rejects malformed hashes and parameters outside the configured policy before allocating Argon2 memory.

This helper is not yet called by registration or login routes. No authentication endpoint is exposed, no access-token signing key is configured, and no refresh-token lifecycle is active. The next implementation step is a transactional PostgreSQL account/session repository plus signed short-lived access tokens and one-time refresh rotation. Do not treat the API as an account service until those routes and integration tests are complete.

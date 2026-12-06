# Efir authentication API contract

Status: initial HTTP authentication routes, PostgreSQL repositories, per-process request throttling, and device-session management are implemented. Production readiness still requires distributed rate limiting, deployment secrets, complete live PostgreSQL CI coverage, and end-to-end Flutter integration.

## Baseline rules

- HTTPS only in production.
- JSON UTF-8; responses use Cache-Control: no-store.
- Every request receives an X-Request-ID.
- Limit request body size and rate-limit registration, login, and token refresh.
- Do not reveal whether an email or phone number exists. Use the same public error for an unknown account and an incorrect password.
- Hash passwords with Argon2id using parameters benchmarked on the target server. Existing bcrypt hashes may be supported during migration; record the algorithm in auth_identities.password_hash_algorithm.
- Never log passwords, access tokens, refresh tokens, or push tokens.

## Endpoint contract

| Method | Path | Purpose |
|---|---|---|
| POST | /v1/auth/register | Create account and profile in one transaction |
| POST | /v1/auth/login | Verify password and issue token pair |
| POST | /v1/auth/refresh | Rotate refresh token exactly once |
| POST | /v1/auth/logout | Revoke current session |
| POST | /v1/auth/logout-all | Revoke every active session |
| GET | /v1/me/sessions | List active device sessions |
| DELETE | /v1/me/sessions/{id} | Revoke selected device session |
| GET | /v1/me | Return current user's profile |
| PATCH | /v1/me/profile | Update current user's profile |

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

Registration, login, refresh, and logout HTTP routes are now mounted when PostgreSQL and ACCESS_TOKEN_SECRET are configured. The bearer middleware verifies the HS256 token and checks the corresponding PostgreSQL session is still active and unexpired. Preference routes use the same middleware. The main process deliberately leaves authentication routes disabled when ACCESS_TOKEN_SECRET is absent; configured secrets shorter than 32 bytes stop startup. The API is not yet production-ready: rate limiting, email verification, account recovery, full live-PostgreSQL HTTP integration tests, and Flutter client integration remain outstanding.


The current registration repository validates and normalizes email, username, display name, password length, and device label. It hashes the password with the configured Argon2id helper, then creates the user, password identity, profile, default privacy settings, default notification settings, preference document, and initial refresh session in one PostgreSQL transaction. Only the refresh-token digest is persisted. Unique-constraint conflicts are mapped to a generic account-conflict result. The repository is not mounted as an HTTP endpoint; database-backed integration coverage is still required.


The PostgreSQL account repository supports password login: it normalizes email, accepts only active users with an Argon2id password identity, and returns a generic invalid-credentials result for unknown, blocked, or incorrectly authenticated accounts. Successful login creates a new device session.


## HTTP route implementation

- POST /v1/auth/register: accepts email, username, display_name, password, and optional device_label; returns a token pair and user ID.
- POST /v1/auth/login: accepts email, password, and optional device_label; returns a token pair.
- POST /v1/auth/refresh: accepts refresh_token and optional device_label; rotates the refresh token and returns a new pair. Reuse detection revokes the token family.
- POST /v1/auth/logout: requires a bearer access token and revokes that token's session.
- Protected preference routes now use the same bearer authentication middleware.

Configure DATABASE_URL and ACCESS_TOKEN_SECRET in the deployment environment. ACCESS_TOKEN_SECRET must be a cryptographically random secret of at least 32 bytes. Never commit it, return it to clients, or reuse a database password as the signing key. Without it, the service stays in health-only/auth-disabled mode. Access tokens live 15 minutes; refresh tokens live 30 days and are stored only as SHA-256 digests. The current HTTP handlers enforce bounded JSON bodies and reject unknown/trailing JSON fields. The current per-process rate limiter is a baseline; distributed rate limiting and abuse controls are required before public production exposure.


## Device sessions and request throttling

Authenticated users can list up to 100 active sessions, including device label, creation time, last activity, expiry, and an indicator for the current session. A user can revoke another session by ID; the current session cannot be deleted through that endpoint. POST /v1/auth/logout-all revokes all active sessions, including the current one, with the security_reset reason.

The HTTP server applies per-process fixed-window limits using the remote peer IP (not untrusted X-Forwarded-For): registration 3 requests/hour, login 5 requests/minute, refresh 30 requests/minute, device registration 20 requests/hour, device revocation 30 requests/minute, direct-chat creation 20 requests/minute, and message sending 60 requests/minute. Rejected requests receive HTTP 429 and Retry-After. This is a protective baseline, not a distributed limiter: before horizontally scaling or public launch, move counters to shared Redis or an equivalent atomic store and configure trusted-proxy IP handling.


## Messenger API

Authenticated chat endpoints:

- `POST /v1/chats/direct` with `{ "recipient": "username-or-user-uuid" }` opens or reuses a direct conversation. Username lookup is limited to public, searchable profiles; recipient message privacy and user blocks are enforced.
- `POST /v1/chats/groups` with `{ "title": "Group name", "members": ["username-or-user-uuid"] }` creates a group with 1–99 invited members plus the creator. Members must be active, publicly searchable when addressed by username, and not blocked by or blocking the creator. Creation is transactional.
- `GET /v1/chats` returns the signed-in user's inbox, last message and unread count.
- `GET /v1/chats/{id}/messages?limit=50&before=<RFC3339 timestamp>` returns cursor-bounded history; the caller must be a conversation member.
- `POST /v1/chats/{id}/messages` accepts `client_message_id` and `body`. Repeated identical submissions are idempotent; reusing the ID with a different body returns `409`.
- `POST /v1/chats/{id}/read` updates the read receipts for incoming messages.

This delivery slice supports text in direct conversations. Group creation, attachments/media uploads, WebSocket live delivery, and typing/presence remain separate implementation steps. The durable notification outbox and provider-aware dispatch worker are implemented. The worker groups a user’s active device tokens by provider and routes them through HMS, FCM HTTP v1 and APNs adapters. Actual delivery requires server credentials and native token registration for each platform.


## Device registration

- `POST /v1/me/devices` registers an Android/iOS/web/desktop device and may attach a provider token (`hms`, `fcm`, `apns` or `webpush`).
- `GET /v1/me/devices` lists active devices without exposing push tokens.
- `DELETE /v1/me/devices/{id}` revokes the caller's device and clears its stored push token.

Token storage, platform/provider validation, device revocation, and automatic invalid-token cleanup are implemented. The provider worker remains disabled until at least one provider has valid server credentials and a device has registered a token for that provider.


## Durable background notification queue

Accepted direct messages now enqueue one `notification_outbox` event per eligible recipient in the same PostgreSQL transaction as the message and delivery receipt. Muted chats and users with messages disabled are excluded. The outbox is durable and idempotent; a provider worker must still claim, deliver, retry and mark events after HMS Push Kit credentials are configured.


### Huawei delivery worker configuration

The API process starts its background outbox worker when at least one provider is configured. The worker fetches active tokens grouped by provider, sends a privacy-preserving generic notification, revokes expired FCM/APNs registrations, and retries transient failures with bounded exponential backoff. Without provider credentials it remains disabled; queued events remain durable. Credentials must be configured in the backend secret manager, never in the mobile app.


## Cross-platform push routing status

The device API accepts only valid platform/provider pairs:
- Android + Google services: `fcm`
- Android without Google services: `hms`
- iOS: `apns`
- Web: `webpush`

The database enforces the same matrix. Device tokens are grouped by provider during delivery, and a user may have several active devices across platforms. The Flutter auth client now records the actual native platform instead of labelling every installation as Android.

Current implementation boundary: the provider registry, grouped token routing, HMS sender, FCM HTTP v1 sender, and APNs JWT sender are implemented. Expired FCM/APNs tokens are detected and revoked from the active device registry. Native HMS/FCM/APNs token acquisition, platform entitlements/config files, and server credentials still need to be integrated and tested on physical devices before push delivery is considered complete.


### Provider credentials

- HMS: `EFIR_HMS_APP_ID`, `EFIR_HMS_CLIENT_ID`, `EFIR_HMS_CLIENT_SECRET`.
- FCM: `EFIR_FCM_SERVICE_ACCOUNT_JSON` containing the Firebase service-account JSON. The service account needs permission to send FCM messages for the target Firebase project.
- APNs: `EFIR_APNS_TEAM_ID`, `EFIR_APNS_KEY_ID`, `EFIR_APNS_BUNDLE_ID`, `EFIR_APNS_PRIVATE_KEY` (PEM), optional `EFIR_APNS_USE_SANDBOX=true` for development.

All credentials are backend-only secrets. Never add them to Flutter build arguments, app resources, or the public repository. FCM uses a short-lived OAuth 2.0 access token from the service account. APNs uses ES256 provider JWT authentication; tokens are refreshed before the one-hour validity boundary.


The Flutter chat client persists failed outbound messages in a local outbox and retries them after session/network recovery. Client-generated idempotency IDs are retained across retries. The inbox refresh prevents overlapping requests and pauses while the app is not resumed.

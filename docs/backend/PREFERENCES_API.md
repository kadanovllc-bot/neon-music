# Efir preferences API

Status: handler contract and PostgreSQL store implementation are present. The production executable still does not wire a database connection or real authentication middleware, so these routes remain disabled.

## Protected routes

| Method | Path | Purpose |
|---|---|---|
| GET | /v1/me/preferences/{group} | Read one settings group and its revision |
| PUT | /v1/me/preferences/{group} | Replace one settings group using optimistic concurrency |

Allowed groups: `music`, `podcasts`, `shorts`, `chats`, `appearance`, `accessibility`.

The route is mounted only when the server is constructed with both a persistent `preferenceStore` and the real authentication middleware. The default executable currently supplies neither, so these routes are intentionally not exposed in production yet.

## Read response

```json
{
  "revision": 7,
  "values": { "quality": "high" }
}
```

The response includes an ETag containing the revision.

## Update request

```json
{
  "expected_revision": 7,
  "values": { "quality": "lossless" }
}
```

A successful update returns the new revision. If another device has already changed the group, the API returns `409 revision_conflict`; the client must fetch the latest document and resolve the conflict rather than silently overwriting newer settings.

## Security and implementation requirements

- The authenticated user ID comes only from trusted authentication middleware context; it is never accepted from the request body or URL.
- The store must scope every query by the authenticated user ID.
- The store must atomically write the JSON document and increment its group revision in one PostgreSQL transaction.
- Unknown groups, unknown JSON fields, non-object values, negative revisions, trailing JSON values, and bodies over 64 KiB are rejected.
- Database errors are returned as generic internal errors and must not expose SQL details.
- `postgresPreferenceStore` stores allowlisted JSONB groups and increments the group revision in one transaction. The revision upsert supports both first writes (expected revision `0`) and subsequent writes (matching current revision), serializes concurrent writers, and returns a conflict for stale revisions.
- PostgreSQL integration checks exercise initial revision creation, stale-write rejection, matching revision increments, and cross-account device cursor rejection in CI.
- The default executable still does not configure a PostgreSQL driver/connection or real token/session authentication; routes therefore remain disabled.
- Device cursor acknowledgement endpoints, rate limiting, and end-to-end multi-device sync remain future work. Do not treat this as live cross-device synchronization.


## PostgreSQL runtime connection

The API now registers the pgx v5.8.0 PostgreSQL driver and reads the connection string only from the `DATABASE_URL` environment variable. When configured, startup opens a bounded `database/sql` pool (20 maximum open connections, 5 maximum idle connections, 30-minute maximum lifetime, 5-minute maximum idle time) and verifies connectivity with an 8-second startup deadline. If the configured database cannot be reached, the process exits instead of silently running with a broken persistence layer. The pool is closed when the HTTP server exits.

When `DATABASE_URL` is absent, the process explicitly runs in health-only mode. Even when PostgreSQL is connected, preference routes remain disabled until a trusted production authentication middleware is wired; a database connection alone never grants access to account data. No database credentials are stored in the repository. The deployment must provide `DATABASE_URL` through its secret manager.

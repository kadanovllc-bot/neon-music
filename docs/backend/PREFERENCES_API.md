# Efir preferences API

Status: handler and route contract implemented; production persistence and authentication are not connected yet.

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
- A PostgreSQL-backed store, real token/session authentication, rate limiting, and device cursor updates remain future work. Do not treat this handler contract as live cross-device synchronization.

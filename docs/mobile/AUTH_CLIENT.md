# Flutter authentication client

The Flutter client in `lib/auth_service.dart` talks to the Go API authentication routes.

## Configure the API endpoint

Set the repository Actions variable `EFIR_API_BASE_URL` to the HTTPS origin of the deployed API, for example `https://api.example.invalid` (replace this example with the real deployment host). The APK and Frozen UI workflows pass this value using Flutter's `--dart-define`.

For local builds:

```sh
flutter build apk --release --dart-define=EFIR_API_BASE_URL=https://YOUR-API-HOST
```

Do not put database credentials, token-signing secrets, or other server secrets in this variable or in the APK. The app only needs the public HTTPS API origin. The server must separately be configured with `DATABASE_URL` and `ACCESS_TOKEN_SECRET`.

If the variable is unset, the account screen remains available but network sign-in controls are disabled. This avoids shipping a made-up or insecure endpoint.

## Client behavior

- Access and refresh tokens are stored with Android encrypted secure storage, not SharedPreferences.
- On opening the account screen, the client attempts to rotate the stored refresh token and restore the session.
- A 401 from a protected endpoint triggers one refresh attempt and one retry.
- Temporary network failures do not erase stored credentials.
- Users can list active devices, revoke another device, log out, or revoke all sessions.
- The API currently supports email/password registration and login. Email verification, password recovery, and phone-number login are not yet implemented.


## Profile data

When signed in, the account settings screen loads the server profile and saves username, display name and biography through `/v1/me/profile`. If the server is unavailable, the current values remain saved locally and the UI reports that server synchronization did not complete.


## Messenger synchronization

The chat screen restores the signed-in account, fetches the server inbox, loads message history when a direct chat is opened, sends text messages with client-generated idempotency IDs, and marks incoming messages as read. Inbox refresh is single-flight and lifecycle-aware. If sending fails, the message is persisted in a local outbox and retried after the connection/session is restored; the same idempotency ID is reused so a timed-out request does not create duplicates. The open conversation refreshes its history every five seconds while the app is in the foreground and stops polling when the conversation is closed. History fetch records incoming messages as delivered; the read endpoint records delivery and read timestamps in `message_receipts`. For outgoing messages, the client displays a single check for sent, double checks for delivered, and a read label when the server returns `read_at`. These receipt labels are refreshed with the conversation history. The API exposes an authenticated Server-Sent Events stream at `/v1/events` and broadcasts new messages, edits, deletions, reactions and read receipts to conversation members. The Flutter client maintains a stream subscription for the signed-in inbox and refreshes the conversation list when a chat event arrives. An open conversation also listens for events matching its conversation ID and reloads canonical message history. Streams reconnect with exponential backoff after transport failures and dispatch a final complete SSE data event when the server closes a stream without a trailing blank line; the five-second foreground history refresh remains enabled as a fallback. The inbox and open conversation currently create separate subscriptions, so consolidating them into one shared connection remains a client optimization. SSE is a foreground/active-connection synchronization channel, not a guarantee of background delivery: Android and iOS may suspend the app and its network stream. Reliable background alerts require native push-token acquisition and registration, plus configured FCM, HMS or APNs credentials on the server. The authenticated registration endpoint is `POST /v1/me/devices`; the Flutter auth service now exposes `registerPushToken(token, provider)` and validates provider/platform combinations (`fcm` or `hms` on Android, `apns` on iOS). Native SDK token acquisition and refresh callbacks are still a separate integration step and are not yet wired to this method. The event hub is currently process-local; multi-instance fan-out requires a shared broker before horizontal scaling.


## Device registration

The client automatically registers device metadata after login/session restoration and exposes methods to list and revoke devices. It records Android, iOS or desktop correctly. Native push-token acquisition and refresh callbacks are still pending; the auth service provides the authenticated registration call once a platform SDK supplies a token. Actual notifications also require server credentials for the selected provider.

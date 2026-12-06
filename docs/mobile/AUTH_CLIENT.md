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

The chat screen now restores the signed-in account, fetches the server inbox, loads message history when a direct chat is opened, sends text messages with client-generated idempotency IDs, and marks incoming messages as read. Local drafts and local history remain available as a fallback. Live WebSocket updates and push notifications are not yet enabled, so remote messages appear on the next inbox/history refresh rather than instantly while the chat is closed.


## Device registration

After successful login or registration, the client registers the Android device with the API. The current build does not yet obtain an HMS Push Kit token, so this creates a device record without enabling push notifications. The device API can later attach a provider token without changing the account model.

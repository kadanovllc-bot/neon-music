# Huawei Push Kit setup for Эфир

## Cross-platform push strategy

Эфир is intended for users on Android devices from all manufacturers and on iPhone/iPad. Huawei is one supported Android path, not the only target. Select the provider at runtime according to platform and available services:

- Android with Google Mobile Services: Firebase Cloud Messaging (FCM).
- Huawei Android devices without GMS: Huawei Push Kit (HMS).
- iPhone/iPad: Apple Push Notification service (APNs).

Do not make the Huawei integration a hard dependency for other Android devices. The app should register the token with its matching provider and refresh/revoke it as the OS provider lifecycle changes.

## Required AppGallery Connect setup

Before adding the plugin to the release APK, the app owner must:

1. Create/select the Эфир Android app in AppGallery Connect.
2. Confirm the final Android application ID/package name used by the APK.
3. Enable Push Kit for that app.
4. Register the signing certificate fingerprint used for the APK (debug and release certificates are different).
5. Download the matching `agconnect-services.json` file from Project settings → General information.
6. Keep the release keystore and its passwords outside the public repository.

The Huawei Flutter integration guide requires `agconnect-services.json` under `android/app/`, Huawei Maven repositories and the AGConnect Gradle plugin. Our Android workflows regenerate the Android project from the Flutter source archive, so these changes must be applied by the workflow patch step rather than relying on a manually edited generated directory.

## Secure CI configuration

Do not commit the AppGallery Connect file or signing keystore to this public repository. Once supplied, store the config as a protected GitHub Actions secret (for example, base64-encoded `AGCONNECT_SERVICES_JSON_BASE64`) and decode it into `android/app/agconnect-services.json` during the build. Store the keystore and signing values as separate Actions secrets.

## Already implemented server side

The Go API now supports authenticated device registration, token upsert, listing devices without exposing tokens, and device revocation. Supported mobile provider labels include `hms`, `fcm` and `apns`. Web Push is not accepted until a server sender and browser token lifecycle are implemented. The app client exposes methods to register and revoke devices.

## Chat notification deep-link contract

The Flutter app now handles both cold-start and warm app links using this URI format:

`efir://chat/{conversation_id}`

The Android APK workflow registers the `efir` scheme and `chat` host in the generated activity manifest. On receipt, the app queues the conversation ID, switches to the Chats tab, waits for the remote inbox to load, and opens the matching conversation. Unknown IDs are not routed to a different chat.

This is the navigation endpoint only; it does not claim that an HMS notification has been received or opened yet. A device-side HMS notification callback must forward the notification's conversation ID using the same URI contract.

## Remaining integration

After the owner supplies the matching AppGallery Connect config and confirms the package ID/signing fingerprint, integrate `huawei_push`, obtain the HMS token, register it through `POST /v1/me/devices`, and handle foreground/background messages. Configure notification tap actions to open `efir://chat/{conversation_id}`. Then configure a server-side Huawei OAuth client and Push Kit sender worker; server credentials must remain in secret storage and must never be embedded in the APK.

Official references:
- Huawei Flutter Push Kit integration guide: https://developer.huawei.com/consumer/en/doc/HMS-Plugin-Guides-V1/integrate-plugin-0000001050418527-V1/
- Huawei Push Kit Flutter package: https://pub.dev/packages/huawei_push
- Huawei Push Kit package example: https://pub.dev/packages/huawei_push/example


## Server-side delivery worker

The Go API starts a durable notification worker only when all three server environment variables are present:

- `EFIR_HMS_APP_ID` — App ID from AppGallery Connect, used in the Push Kit send endpoint.
- `EFIR_HMS_CLIENT_ID` — OAuth client ID.
- `EFIR_HMS_CLIENT_SECRET` — OAuth client secret.

The worker obtains and caches an OAuth access token, sends a generic “Эфир — Новое сообщение” notification to active HMS tokens, and marks the outbox event delivered. Provider/network failures use bounded exponential retry; expired worker leases are recovered. The message body is deliberately not copied into push notification payloads. If a recipient has no active HMS token, the queue event is marked delivered without sending.

Set these values only in the backend hosting platform's secret manager. Never place them in GitHub source files, Flutter `--dart-define` values, or the APK. The worker is disabled until all credentials are supplied.


## Cross-platform architecture

HMS is one Android delivery adapter, not the app-wide notification system. The API stores provider-labelled tokens per device and routes grouped deliveries through a provider registry:
- Android with Google Mobile Services: FCM
- Huawei Android without GMS: HMS Push Kit
- iPhone/iPad: APNs
- Web clients: planned separately; no Web Push sender is enabled yet.

The Flutter authentication client registers the native platform (Android, iOS, or desktop), including the same device label on login and registration. The backend rejects mismatched combinations such as an iOS device submitting an FCM token. A user can keep multiple active devices and tokens.

Implementation status must remain explicit: provider-aware storage and dispatch are in place; HMS, FCM HTTP v1 and APNs token-auth server senders are implemented. Native token acquisition callbacks and provider-specific app entitlements/configuration remain separate tasks; accepting a token in the database does not prove that the device can receive notifications.


## Provider readiness matrix

| Platform | Provider | Server sender | Native token acquisition in app | Status |
| --- | --- | --- | --- | --- |
| Android with Google services | FCM HTTP v1 | Implemented | Not yet integrated | Server ready; device integration pending |
| Huawei Android without Google services | HMS Push Kit | Implemented | Requires AppGallery Connect configuration and Flutter plugin | Credentials/configuration pending |
| iPhone / iPad | APNs token authentication | Implemented | Not yet integrated | Server ready; Apple signing/entitlements and device integration pending |
| Browser | Web Push | Not enabled | Not integrated | Future scope |

Do not enable a provider in production until its client can obtain, refresh, and revoke tokens and the matching server credentials are configured. The API intentionally rejects Web Push token registration for now so an unsupported provider cannot leave outbox events retrying indefinitely.

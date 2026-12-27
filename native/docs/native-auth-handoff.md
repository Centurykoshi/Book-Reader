# Native account sign-in · isolated engineering handoff

This is not a deployed or connected authentication flow. The previously delivered
native preview remains unchanged. The staged native authorization client is
`lib/platform/native_auth.dart`, and the two platform overlays are deliberately
separate. The app UI and sync queue should consume only `NativeAuthSession` and
`NativeAuthClient.request`; never pass credentials or OAuth codes into the EPUB
WebView, analytics, renderer, console, clipboard, or book files.

## Proposed backend contract
Fixed HTTPS origin: https://bookwarmlight.vercel.app. No redirects or cookies
in native HTTP transport. Browser approval stays on the existing website in
the user's system browser, using its normal Google login and browser session.

- POST /api/native-auth/start: platform, codeChallenge (SHA-256 base64url),
  codeChallengeMethod S256, 256-bit random state, redirectUri -> flowId,
  authorizeUrl (same origin exact /api/native-auth/authorize with exactly one matching flowId), expiresAt.
- Callback: the exact redirect receives code, state, flowId. One-use code;
  no access or refresh token in URL. Reject any unknown/repeated parameter,
  mismatched origin/path/flow/state, stale session or expired deadline.
- POST /api/native-auth/exchange: flowId, code, codeVerifier, redirectUri, state ->
  ownerId, sessionId, accessToken, refreshToken, accessExpiresAt,
  refreshExpiresAt, optional email/displayName (UTC timestamps).
- GET /api/native-auth/session: bearer -> same ownerId/sessionId, metadata.
- POST /api/native-auth/refresh: refreshToken -> rotated access and refresh
  tokens; same owner/session, old refresh immediately invalidated atomically.
- POST /api/native-auth/revoke: body refreshToken, server revokes the
  matching device's session; local sign-out clears credentials independently.
- /api/native-sync: pass scoped bearer only through NativeAuthClient.request;
  reject returned owner mismatch, required expectedOwnerId mismatch before sending, and all responses that arrived after logout
  or switch. Do not retry a mutating API after a stale auth response;
  persistent queue owns retry/idempotency.

## Windows
Default system browser via ShellExecuteW, exact app-owned HTTPS authorization
path checked again at the platform boundary. Temporary HttpServer binds
exclusive IPv4 127.0.0.1, port 0; registered callback:
`http://127.0.0.1:<ephemeral>/luma-native/callback`. No wildcard interfaces,
no fixed port, no web server hosting. Validate GET, loopback peer, Host,
exact callback path, flow/state/deadline. Close listener on success, cancellation
or timeout. Browser can show a static return-to-app notice; app receives account
automatically when one-time code exchange completes, even if Windows leaves
browser foreground.

OS secure storage: current Windows user's Credential Manager entry
`LumaBookReader.Native.Session.v1`, generic credential, persistence local
to the current user on this machine (not enterprise roaming). Bound storage to
2048 UTF-8 bytes. No plain-text config or book metadata. Revoke and delete on
logout. Windows same-user privileged malware remains outside security boundary.

Runner overlay sources at `platform/windows/auth/`. The isolated auth branch Windows build script now invokes this automatically after approved native runner generation (and verifies repeat builds). The standalone command is `python platform/windows/auth/install_auth_runner.py windows`.
This adds the dedicated method channel sources/link libraries and registration
only to recognized official Win32 runner files. Never apply to public web.

## Android
System default browser via ACTION_VIEW, same origin/path check. Staged test
callback `com.centurykoshi.lumareader:/oauth/callback`, registered to app
activity, validated exactly again in Dart. One-use code and PKCE prevent a
different handler from redeeming an intercepted code, but a malicious app can
capture a custom scheme or cause denial-of-service. An app killed by Android
between start and return discards pending state/verifier and must begin a new
sign-in rather than accept a stale callback. Production should instead verify
HTTPS Android App Links with assetlinks.json on the real owner domain and
stable release-signing certificate; current unsigned/debug preview cannot
guarantee an exclusive verified App Link. No genuine production server or
release-signed AppLink is configured.

Encrypted device credential under noBackupFilesDir; per-app AndroidKeyStore
AES-256 GCM key, distinct random 12-byte IV per write, authenticated cipher
text typed envelope, AtomicFile write. Deletion of its Keystore key on sign
out (then remove ciphertext) ensures erased session cannot be decrypted.
No storage permission; no backup of tokens. No raw Google tokens.

After generating and configuring the exact Android runner (existing SAF
picker must be preserved):
`python3 platform/android/auth/install_auth_runner.py android`.
The isolated auth branch Android build script now explicitly invokes the overlay after its existing SAF runner preparation. The previously delivered no-auth package and public website are unchanged.

## Offline behavior
Offline restore exposes only a remembered local identity with
verifiedOnline=false. Never display "synced" on this basis. When server
responds, validate same owner AND device session. Do not transfer an offline
profile's queue to another account; native library books remain local.
Logout clears the vault and local owner immediately; revocation is best effort
if network is down. This is not remote device revocation while offline; server
expiration still limits affected token lifetime.

## Verification to require
- Synthetic Dart callback tests: valid S256, wrong state/flow/expired callback,
  browser origin rejection, logout race, owner mismatch, rotated-refresh replay,
  offline remembered vs verified, no sync while signed out.
- Overlay source tests: targeted Win32 registration/CMake link; Android app
  callback, backup unchanged, preserved existing picker, idempotence.
- Actual Windows+Android build/runtime test, then an isolated backend test of
  one-use code, refresh replay/revocation, device/user binding, duplicate
  concurrent exchange, blocked redirect URI and bearer vs cookies. The
  platform overlay is not yet runtime tested. Do not claim sign-in implemented
  end-to-end until backend approval and actual authorized user login.

Standards/platform guidance: [RFC 8252](https://www.rfc-editor.org/rfc/rfc8252.html),
[Windows Credential Manager](https://learn.microsoft.com/en-us/windows/win32/api/wincred/ns-wincred-credentialw),
[Android Keystore](https://developer.android.com/privacy-and-security/keystore),
[Android App Links](https://developer.android.com/training/app-links).

# Luma with Better Auth

This preview adds account-based book backups to the existing reader.

## Run

Use Node 22.13 or later. Run npm install in the project root to resolve dependencies and refresh the lockfile, then npm run build. For an isolated test use npm run test:backup and npm run test:local. The latter starts a production preview on loopback and tests disposable PGlite data. No Neon credentials are needed for the local tests. For an optional Playwright test set LUMA_BROWSER to a Chromium executable and run npm run test:ui.

For a real deployment, set these server variables in .env.local and the hosting provider. Never put these values in VITE_ variables.

- DATABASE_URL is the rotated pooled Neon URL for sweet-pine-24805261 / production / neondb.
- BETTER_AUTH_URL is the exact site origin. Use http://localhost:4173 for npm run preview and the HTTPS site origin for deployment.
- BETTER_AUTH_SECRET is a private random secret. Generate it with node -e "console.log(require('node:crypto').randomBytes(48).toString('base64url'))". Keep it stable.
- GOOGLE_CLIENT_ID and GOOGLE_CLIENT_SECRET are optional. Configure the Google redirect to /api/auth/callback/google on that origin. Email/password works without Google.

The five tables and ownership foreign key already exist on the requested Neon branch. For a NEW empty database only, apply prisma/luma.sql followed by prisma/auth.sql once. Do not reset production.
Deploy the project root including api/ to a Node-capable host such as Vercel. A static dist/ upload alone cannot run the API. The Vite preview and local servers load API middleware. Host serverless functions with a pooled connection. Verify trusted client IP forwarding, rate limits, email verification, account recovery and storage quotas before opening public registration. Email verification and password reset delivery are not configured here.

## Reader behavior

Sign in from the library footer. New book files stay on the importing device regardless of cloud backup size. EPUB/PDF titles and reading position are synced using exact file identity; saved dictionary words and meanings sync independently across devices. On another device choose **Add file on this device** and select the matching original file, including a renamed copy. Existing cloud copies can still be restored or deleted. New full-file uploads are disabled. Notes, highlights, book files and original saved-meaning passage locations remain local. An additive `prisma/vocabulary.sql` creates the owner-scoped dictionary after `prisma/auth.sql`; apply it to an authorized database only.

Guest data remains in the original guest shelf. Signed-in books, notes and saved words use separate browser storage per account. Sign in again to regain access to the local shelf after logout. If the session cannot be verified at startup the app opens the guest shelf. A loaded reader can keep working offline. Notes and annotations do not sync. Browser storage is not encrypted or protected from a person with access to the browser profile.

## Verification scope

Local HTTP tests exercise the actual production preview, Better Auth, tRPC and Prisma with embedded PostgreSQL (PGlite) over a test-only loopback bridge. Neon checks used separate SQL calls and temporary data. Edge exited before the UI test started.


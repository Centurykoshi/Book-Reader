# Appearance preview

Open **Appearance → Custom appearance…**. The editor previews paper, text,
font and typography separately from the live page. Saving applies a named
copy; built-in presets never change. Custom typography affects reflowable
content, not the typesetting baked into a fixed-layout scan.

Guest settings are stored in the browser. A signed-in account has a separate
browser cache and syncs to `/api/appearance`. The server gets the owner from
the current Better Auth session; callers cannot choose the database owner.
When the service is unavailable the device keeps the latest local edits.

This branch does not provision or change a production database. For an
authorized test database, apply `prisma/auth.sql` then `prisma/appearance.sql`
after the existing library schema. Run the isolated browser check without
deploying or using real credentials:

    npm run build
    LUMA_BROWSER=/path/to/chromium node tests/appearance-run.mjs

The test uses an in-memory PostgreSQL database and accounts with
`example.invalid` addresses. If preview auth is not configured, the guest
feature still works; cross-device account sync requires a configured
test database and its migration.

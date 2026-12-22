# Saved meanings sync

Dictionary packs and guest meanings stay in browser storage. Authenticated saved meanings are private to the current Better Auth account. They sync only when explicitly saved. Opening Saved meanings imports eligible existing local entries from that same account; guests and other accounts are never imported. Deletes leave a thin safety marker so an offline browser’s old local imports cannot bring an entry back. An offline account shows its last synced list, and changes need a connection.

Apply `prisma/saved-meanings.sql` to a **dedicated preview database** after its base `luma.sql` and `auth.sql` schema; the Vercel preview also needs its own `DATABASE_URL` and `BETTER_AUTH_SECRET`. Do not point preview at production. Run `npm run build && node tests/saved-meanings.mjs` to verify synthetic accounts and a disposable PGlite database without production credentials. Production migration and deploy are separate actions.

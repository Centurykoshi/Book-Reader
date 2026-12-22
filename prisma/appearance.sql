-- Apply only to an explicitly authorized database/branch after auth.sql.
CREATE TABLE IF NOT EXISTS luma_appearance (
  "owner" text PRIMARY KEY REFERENCES "luma_users" ("id") ON DELETE CASCADE,
  "settings" jsonb NOT NULL,
  "updatedAt" timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT "luma_appearance_is_object" CHECK (jsonb_typeof("settings") = 'object')
);

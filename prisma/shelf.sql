-- Additive migration. Apply to an authorized database after auth.sql.
CREATE TABLE IF NOT EXISTS luma_shelf (
  owner text NOT NULL REFERENCES luma_users(id) ON DELETE CASCADE,
  key text NOT NULL CHECK (key ~ '^(file|pdf):[0-9a-f]{64}$'),
  name text NOT NULL CHECK (length(name) BETWEEN 1 AND 200),
  ext text NOT NULL CHECK (ext IN ('epub','pdf')),
  size integer NOT NULL CHECK (size BETWEEN 1 AND 157286400),
  progress jsonb,
  progress_at bigint NOT NULL DEFAULT 0 CHECK (progress_at >= 0),
  PRIMARY KEY (owner,key),
  CHECK ((ext='epub' AND key LIKE 'file:%') OR (ext='pdf' AND key LIKE 'pdf:%')),
  CHECK (progress IS NULL OR jsonb_typeof(progress)='object')
);

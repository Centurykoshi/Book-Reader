-- Additive, owner-scoped saved dictionary. No book bytes, locations or passages.
CREATE TABLE IF NOT EXISTS public.luma_vocabulary (
  owner text NOT NULL REFERENCES public.luma_users(id) ON DELETE CASCADE,
  key text NOT NULL CHECK (key ~ '^[0-9a-f]{64}$'),
  at bigint NOT NULL CHECK (at > 0),
  deleted boolean NOT NULL DEFAULT false,
  payload jsonb,
  PRIMARY KEY (owner,key),
  CHECK ((deleted AND payload IS NULL) OR (NOT deleted AND payload IS NOT NULL AND jsonb_typeof(payload)='object'))
);

-- Proposed additive native authorization migration. Never apply automatically.
-- Existing web auth, books, shelf, appearance and vocabulary tables untouched.
-- Fail closed if either new table/index already exists: review catalog before any retry.
-- Invoke only through guarded migration script; it owns the transaction.
CREATE TABLE public.luma_native_auth_flow (
  id text PRIMARY KEY CHECK(id ~ '^[A-Za-z0-9_-]{43}$'),
  platform text NOT NULL CHECK(platform IN ('windows','android')),
  redirect_uri text NOT NULL CHECK(length(redirect_uri) BETWEEN 10 AND 160),
  client_key text NOT NULL CHECK(client_key ~ '^[0-9a-f]{64}$'),
  challenge text NOT NULL CHECK(challenge ~ '^[A-Za-z0-9_-]{43}$'),
  state text NOT NULL CHECK(state ~ '^[A-Za-z0-9_-]{43}$'),
  created_at bigint NOT NULL CHECK(created_at>0),
  expires_at bigint NOT NULL CHECK(expires_at>created_at),
  owner text REFERENCES public.luma_users(id) ON DELETE CASCADE,
  approval_hash text CHECK(approval_hash ~ '^[0-9a-f]{64}$'),
  approval_expires_at bigint,
  approval_session_hash text CHECK(approval_session_hash ~ '^[0-9a-f]{64}$'),
  code_hash text CHECK(code_hash ~ '^[0-9a-f]{64}$'),
  code_expires_at bigint,
  consumed_at bigint,
  CHECK ((approval_hash IS NULL) = (approval_expires_at IS NULL)),
  CHECK ((approval_hash IS NULL) = (approval_session_hash IS NULL)),
  CHECK (approval_expires_at IS NULL OR approval_expires_at <= expires_at),
  CHECK (code_expires_at IS NULL OR code_expires_at <= expires_at),
  CHECK (consumed_at IS NULL OR (consumed_at >= created_at AND consumed_at < code_expires_at)),
  CHECK ((code_hash IS NULL) = (code_expires_at IS NULL)),
  CHECK (approval_hash IS NULL OR owner IS NOT NULL),
  CHECK (code_hash IS NULL OR owner IS NOT NULL),
  CHECK (consumed_at IS NULL OR code_hash IS NOT NULL)
);
CREATE INDEX luma_native_auth_flow_expires ON public.luma_native_auth_flow(expires_at);
CREATE INDEX luma_native_auth_flow_rate ON public.luma_native_auth_flow(client_key,created_at);
CREATE TABLE public.luma_native_auth_session (
  id text PRIMARY KEY CHECK(id ~ '^[A-Za-z0-9_-]{43}$'),
  owner text NOT NULL REFERENCES public.luma_users(id) ON DELETE CASCADE,
  access_hash text NOT NULL UNIQUE CHECK(access_hash ~ '^[0-9a-f]{64}$'),
  refresh_hash text NOT NULL UNIQUE CHECK(refresh_hash ~ '^[0-9a-f]{64}$'),
  previous_refresh_hash text UNIQUE CHECK(previous_refresh_hash ~ '^[0-9a-f]{64}$'),
  created_at bigint NOT NULL CHECK(created_at>0),
  access_expires_at bigint NOT NULL CHECK(access_expires_at>created_at),
  refresh_expires_at bigint NOT NULL CHECK(refresh_expires_at>=access_expires_at),
  revoked_at bigint CHECK(revoked_at>=created_at)
);
CREATE INDEX luma_native_auth_session_owner ON public.luma_native_auth_session(owner);
CREATE INDEX luma_native_auth_session_expiry ON public.luma_native_auth_session(refresh_expires_at);


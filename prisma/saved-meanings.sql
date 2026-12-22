-- Additive migration. Apply only to the dedicated preview database for preview testing.
CREATE TABLE IF NOT EXISTS luma_saved_meanings (
  owner text NOT NULL REFERENCES luma_users(id) ON DELETE CASCADE ON UPDATE CASCADE,
  key text NOT NULL,
  deleted boolean NOT NULL DEFAULT false,
  position timestamp(3) NOT NULL DEFAULT NOW(),
  payload jsonb,
  PRIMARY KEY (owner,key)
);
CREATE INDEX IF NOT EXISTS "luma_saved_meanings_owner_deleted_position_idx"
  ON luma_saved_meanings(owner,deleted,position);

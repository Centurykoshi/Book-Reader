CREATE TABLE IF NOT EXISTS "LumaPart" (
  owner text NOT NULL, digest text NOT NULL, part integer NOT NULL,
  name text NOT NULL, size integer NOT NULL, data bytea NOT NULL,
  PRIMARY KEY(owner,digest,part),
  CHECK (size BETWEEN 1 AND 10000000 AND part BETWEEN 0 AND 9
    AND part*1000000 < size AND octet_length(data) = least(1000000,size-part*1000000))
);


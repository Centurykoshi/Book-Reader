CREATE TABLE luma_users(id text PRIMARY KEY, name text NOT NULL, email text UNIQUE NOT NULL,"emailVerified" boolean NOT NULL DEFAULT false,image text,"createdAt" timestamp(3) DEFAULT now() NOT NULL,"updatedAt" timestamp(3) NOT NULL);
CREATE TABLE luma_accounts(id text PRIMARY KEY, "accountId" text NOT NULL,"providerId" text NOT NULL,"accessToken" text,"refreshToken" text,"idToken" text,"accessTokenExpiresAt" timestamp(3),"refreshTokenExpiresAt" timestamp(3),scope text,password text,"userId" text NOT NULL REFERENCES luma_users(id) ON DELETE CASCADE ON UPDATE CASCADE,"createdAt" timestamp(3) DEFAULT now() NOT NULL,"updatedAt" timestamp(3) NOT NULL, UNIQUE("accountId","providerId"));
CREATE TABLE luma_sessions(id text PRIMARY KEY, "expiresAt" timestamp(3) NOT NULL, token text UNIQUE NOT NULL,"ipAddress" text,"userAgent" text,"userId" text NOT NULL REFERENCES luma_users(id) ON DELETE CASCADE ON UPDATE CASCADE,"createdAt" timestamp(3) DEFAULT now() NOT NULL,"updatedAt" timestamp(3) NOT NULL);
CREATE TABLE luma_verifications(id text PRIMARY KEY, identifier text NOT NULL,value text NOT NULL,"expiresAt" timestamp(3) NOT NULL,"createdAt" timestamp(3) DEFAULT now() NOT NULL,"updatedAt" timestamp(3) NOT NULL, UNIQUE(identifier,value));
CREATE INDEX ON luma_accounts("userId");
CREATE INDEX ON luma_sessions("userId");
CREATE INDEX ON luma_sessions("expiresAt");
CREATE INDEX ON luma_verifications("expiresAt");
ALTER TABLE "LumaPart" ADD CONSTRAINT "LumaPart_owner_fkey" FOREIGN KEY(owner) REFERENCES luma_users(id) ON DELETE CASCADE ON UPDATE CASCADE;


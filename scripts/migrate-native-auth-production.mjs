// Deliberately not part of the normal package build or any HTTP route.
// Run only in a reviewed, explicitly authorized one-off Vercel production build.
import {createHash} from 'node:crypto';
import {readFileSync} from 'node:fs';
import {pathToFileURL} from 'node:url';
import {isDeepStrictEqual} from 'node:util';

export const APPROVAL_ARG='--apply-approved-native-auth-v1';
export const PROJECT_ID='prj_Tgh2iwvTIc684HHw9an2NwgTybmJ';
const PROJECT_NAME='book-reader';
const SQL_SHA256='ede421be6b139f46c0ba6bececf52a0259a021459241ce9b72fb004ec3eed08f';
const SAFE_CODES=new Set([
  'INVOCATION_REFUSED','MIGRATION_SQL_CHANGED','AUTH_SCHEMA_UNEXPECTED','NATIVE_SCHEMA_UNEXPECTED',
  'NATIVE_ROLE_UNEXPECTED','MIGRATION_BUSY','DATABASE_OPERATION_FAILED','DATABASE_ROLLBACK_FAILED','DATABASE_DISCONNECT_FAILED'
]);
class MigrationFailure extends Error{
  constructor(code){super(code);this.code=code}
}
const fail=code=>{throw new MigrationFailure(code)};
export const safeCode=error=>error instanceof MigrationFailure&&SAFE_CODES.has(error.code)?error.code:'DATABASE_OPERATION_FAILED';
const canonical='https://bookwarmlight.vercel.app';
function canonicalOrigin(env){
  try{const u=new URL(env.BETTER_AUTH_URL??canonical);return u.origin===canonical&&u.pathname==='/'&&!u.search&&!u.hash&&!u.username&&!u.password;}
  catch{return false;}
}
export function assertProductionInvocation(env,args){
  if(!canonicalOrigin(env)||args.length!==1||args[0]!==APPROVAL_ARG||
     env.VERCEL!=='1'||env.CI!=='1'||env.VERCEL_ENV!=='production'||env.VERCEL_TARGET_ENV!=='production'||
     env.VERCEL_PROJECT_ID!==PROJECT_ID||env.VERCEL_PROJECT_NAME!==PROJECT_NAME||
     typeof env.VERCEL_DEPLOYMENT_ID!=='string'||!/^dpl_[A-Za-z0-9]{12,80}$/.test(env.VERCEL_DEPLOYMENT_ID))
    fail('INVOCATION_REFUSED');
}
function ddl(){
  const sql=readFileSync(new URL('../prisma/native-auth.sql',import.meta.url),'utf8');
  if(createHash('sha256').update(sql).digest('hex')!==SQL_SHA256)fail('MIGRATION_SQL_CHANGED');
  return sql;
}
const query=async(client,sql,params=[]) => (await client.query(sql,params)).rows;
const relation=async(client,name)=>query(client,`
  SELECT c.relkind,c.relpersistence,c.relrowsecurity,c.relforcerowsecurity,c.relispartition,
         NOT EXISTS (SELECT 1 FROM pg_inherits i WHERE i.inhrelid=c.oid OR i.inhparent=c.oid) AS standalone
  FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
  WHERE n.nspname='public' AND c.relname=$1`,[name]);
function isOrdinary(row){
  return row&&row.relkind==='r'&&row.relpersistence==='p'&&!row.relrowsecurity&&!row.relforcerowsecurity&&!row.relispartition&&row.standalone===true;
}
const cols=async(client,name)=>query(client,`
  SELECT a.attname,format_type(a.atttypid,a.atttypmod) AS type,a.attnotnull,
    pg_get_expr(d.adbin,d.adrelid) AS "default",a.attidentity,a.attgenerated,
    a.attcollation=t.typcollation AS defaultcollation
  FROM pg_attribute a LEFT JOIN pg_attrdef d ON d.adrelid=a.attrelid AND d.adnum=a.attnum
  JOIN pg_type t ON t.oid=a.atttypid
  WHERE a.attrelid=to_regclass($1) AND a.attnum>0 AND NOT a.attisdropped
  ORDER BY a.attnum`,['public.'+name]);
const cons=async(client,name)=>query(client,`
  SELECT conname,contype,convalidated,pg_get_constraintdef(oid,false) AS def,
         condeferrable,condeferred,conislocal
  FROM pg_constraint
  WHERE conrelid=to_regclass($1) AND contype<>'n'
  ORDER BY contype,conname`,['public.'+name]);

const indexes=async(client,name)=>query(client, `
  SELECT pg_get_indexdef(indexrelid) AS def,indisunique,indisprimary,indisvalid,indisready,indislive,indimmediate
  FROM pg_index WHERE indrelid=to_regclass($1)
  ORDER BY pg_get_indexdef(indexrelid)`,['public.'+name]);
async function schemaMetadata(client,name){return {relation:await relation(client,name),columns:await cols(client,name),constraints:await cons(client,name),indexes:await indexes(client,name)};}

// Exact catalog from approved DDL in synthetic PostgreSQL (reviewed constraints, indexes and column metadata).
const expected={"flow":{"relation":[{"relkind":"r","relpersistence":"p","relrowsecurity":false,"relforcerowsecurity":false,"relispartition":false,"standalone":true}],"columns":[{"attname":"id","type":"text","attnotnull":true,"default":null,"attidentity":"","attgenerated":"","defaultcollation":true},{"attname":"platform","type":"text","attnotnull":true,"default":null,"attidentity":"","attgenerated":"","defaultcollation":true},{"attname":"redirect_uri","type":"text","attnotnull":true,"default":null,"attidentity":"","attgenerated":"","defaultcollation":true},{"attname":"client_key","type":"text","attnotnull":true,"default":null,"attidentity":"","attgenerated":"","defaultcollation":true},{"attname":"challenge","type":"text","attnotnull":true,"default":null,"attidentity":"","attgenerated":"","defaultcollation":true},{"attname":"state","type":"text","attnotnull":true,"default":null,"attidentity":"","attgenerated":"","defaultcollation":true},{"attname":"created_at","type":"bigint","attnotnull":true,"default":null,"attidentity":"","attgenerated":"","defaultcollation":true},{"attname":"expires_at","type":"bigint","attnotnull":true,"default":null,"attidentity":"","attgenerated":"","defaultcollation":true},{"attname":"owner","type":"text","attnotnull":false,"default":null,"attidentity":"","attgenerated":"","defaultcollation":true},{"attname":"approval_hash","type":"text","attnotnull":false,"default":null,"attidentity":"","attgenerated":"","defaultcollation":true},{"attname":"approval_expires_at","type":"bigint","attnotnull":false,"default":null,"attidentity":"","attgenerated":"","defaultcollation":true},{"attname":"approval_session_hash","type":"text","attnotnull":false,"default":null,"attidentity":"","attgenerated":"","defaultcollation":true},{"attname":"code_hash","type":"text","attnotnull":false,"default":null,"attidentity":"","attgenerated":"","defaultcollation":true},{"attname":"code_expires_at","type":"bigint","attnotnull":false,"default":null,"attidentity":"","attgenerated":"","defaultcollation":true},{"attname":"consumed_at","type":"bigint","attnotnull":false,"default":null,"attidentity":"","attgenerated":"","defaultcollation":true}],"constraints":[{"conname":"luma_native_auth_flow_approval_hash_check","contype":"c","convalidated":true,"def":"CHECK ((approval_hash ~ '^[0-9a-f]{64}$'::text))","condeferrable":false,"condeferred":false,"conislocal":true},{"conname":"luma_native_auth_flow_approval_session_hash_check","contype":"c","convalidated":true,"def":"CHECK ((approval_session_hash ~ '^[0-9a-f]{64}$'::text))","condeferrable":false,"condeferred":false,"conislocal":true},{"conname":"luma_native_auth_flow_challenge_check","contype":"c","convalidated":true,"def":"CHECK ((challenge ~ '^[A-Za-z0-9_-]{43}$'::text))","condeferrable":false,"condeferred":false,"conislocal":true},{"conname":"luma_native_auth_flow_check","contype":"c","convalidated":true,"def":"CHECK ((expires_at > created_at))","condeferrable":false,"condeferred":false,"conislocal":true},{"conname":"luma_native_auth_flow_check1","contype":"c","convalidated":true,"def":"CHECK (((approval_hash IS NULL) = (approval_expires_at IS NULL)))","condeferrable":false,"condeferred":false,"conislocal":true},{"conname":"luma_native_auth_flow_check2","contype":"c","convalidated":true,"def":"CHECK (((approval_hash IS NULL) = (approval_session_hash IS NULL)))","condeferrable":false,"condeferred":false,"conislocal":true},{"conname":"luma_native_auth_flow_check3","contype":"c","convalidated":true,"def":"CHECK (((approval_expires_at IS NULL) OR (approval_expires_at <= expires_at)))","condeferrable":false,"condeferred":false,"conislocal":true},{"conname":"luma_native_auth_flow_check4","contype":"c","convalidated":true,"def":"CHECK (((code_expires_at IS NULL) OR (code_expires_at <= expires_at)))","condeferrable":false,"condeferred":false,"conislocal":true},{"conname":"luma_native_auth_flow_check5","contype":"c","convalidated":true,"def":"CHECK (((consumed_at IS NULL) OR ((consumed_at >= created_at) AND (consumed_at < code_expires_at))))","condeferrable":false,"condeferred":false,"conislocal":true},{"conname":"luma_native_auth_flow_check6","contype":"c","convalidated":true,"def":"CHECK (((code_hash IS NULL) = (code_expires_at IS NULL)))","condeferrable":false,"condeferred":false,"conislocal":true},{"conname":"luma_native_auth_flow_check7","contype":"c","convalidated":true,"def":"CHECK (((approval_hash IS NULL) OR (owner IS NOT NULL)))","condeferrable":false,"condeferred":false,"conislocal":true},{"conname":"luma_native_auth_flow_check8","contype":"c","convalidated":true,"def":"CHECK (((code_hash IS NULL) OR (owner IS NOT NULL)))","condeferrable":false,"condeferred":false,"conislocal":true},{"conname":"luma_native_auth_flow_check9","contype":"c","convalidated":true,"def":"CHECK (((consumed_at IS NULL) OR (code_hash IS NOT NULL)))","condeferrable":false,"condeferred":false,"conislocal":true},{"conname":"luma_native_auth_flow_client_key_check","contype":"c","convalidated":true,"def":"CHECK ((client_key ~ '^[0-9a-f]{64}$'::text))","condeferrable":false,"condeferred":false,"conislocal":true},{"conname":"luma_native_auth_flow_code_hash_check","contype":"c","convalidated":true,"def":"CHECK ((code_hash ~ '^[0-9a-f]{64}$'::text))","condeferrable":false,"condeferred":false,"conislocal":true},{"conname":"luma_native_auth_flow_created_at_check","contype":"c","convalidated":true,"def":"CHECK ((created_at > 0))","condeferrable":false,"condeferred":false,"conislocal":true},{"conname":"luma_native_auth_flow_id_check","contype":"c","convalidated":true,"def":"CHECK ((id ~ '^[A-Za-z0-9_-]{43}$'::text))","condeferrable":false,"condeferred":false,"conislocal":true},{"conname":"luma_native_auth_flow_platform_check","contype":"c","convalidated":true,"def":"CHECK ((platform = ANY (ARRAY['windows'::text, 'android'::text])))","condeferrable":false,"condeferred":false,"conislocal":true},{"conname":"luma_native_auth_flow_redirect_uri_check","contype":"c","convalidated":true,"def":"CHECK (((length(redirect_uri) >= 10) AND (length(redirect_uri) <= 160)))","condeferrable":false,"condeferred":false,"conislocal":true},{"conname":"luma_native_auth_flow_state_check","contype":"c","convalidated":true,"def":"CHECK ((state ~ '^[A-Za-z0-9_-]{43}$'::text))","condeferrable":false,"condeferred":false,"conislocal":true},{"conname":"luma_native_auth_flow_owner_fkey","contype":"f","convalidated":true,"def":"FOREIGN KEY (owner) REFERENCES public.luma_users(id) ON DELETE CASCADE","condeferrable":false,"condeferred":false,"conislocal":true},{"conname":"luma_native_auth_flow_pkey","contype":"p","convalidated":true,"def":"PRIMARY KEY (id)","condeferrable":false,"condeferred":false,"conislocal":true}],"indexes":[{"def":"CREATE INDEX luma_native_auth_flow_expires ON public.luma_native_auth_flow USING btree (expires_at)","indisunique":false,"indisprimary":false,"indisvalid":true,"indisready":true,"indislive":true,"indimmediate":true},{"def":"CREATE INDEX luma_native_auth_flow_rate ON public.luma_native_auth_flow USING btree (client_key, created_at)","indisunique":false,"indisprimary":false,"indisvalid":true,"indisready":true,"indislive":true,"indimmediate":true},{"def":"CREATE UNIQUE INDEX luma_native_auth_flow_pkey ON public.luma_native_auth_flow USING btree (id)","indisunique":true,"indisprimary":true,"indisvalid":true,"indisready":true,"indislive":true,"indimmediate":true}]},"session":{"relation":[{"relkind":"r","relpersistence":"p","relrowsecurity":false,"relforcerowsecurity":false,"relispartition":false,"standalone":true}],"columns":[{"attname":"id","type":"text","attnotnull":true,"default":null,"attidentity":"","attgenerated":"","defaultcollation":true},{"attname":"owner","type":"text","attnotnull":true,"default":null,"attidentity":"","attgenerated":"","defaultcollation":true},{"attname":"access_hash","type":"text","attnotnull":true,"default":null,"attidentity":"","attgenerated":"","defaultcollation":true},{"attname":"refresh_hash","type":"text","attnotnull":true,"default":null,"attidentity":"","attgenerated":"","defaultcollation":true},{"attname":"previous_refresh_hash","type":"text","attnotnull":false,"default":null,"attidentity":"","attgenerated":"","defaultcollation":true},{"attname":"created_at","type":"bigint","attnotnull":true,"default":null,"attidentity":"","attgenerated":"","defaultcollation":true},{"attname":"access_expires_at","type":"bigint","attnotnull":true,"default":null,"attidentity":"","attgenerated":"","defaultcollation":true},{"attname":"refresh_expires_at","type":"bigint","attnotnull":true,"default":null,"attidentity":"","attgenerated":"","defaultcollation":true},{"attname":"revoked_at","type":"bigint","attnotnull":false,"default":null,"attidentity":"","attgenerated":"","defaultcollation":true}],"constraints":[{"conname":"luma_native_auth_session_access_hash_check","contype":"c","convalidated":true,"def":"CHECK ((access_hash ~ '^[0-9a-f]{64}$'::text))","condeferrable":false,"condeferred":false,"conislocal":true},{"conname":"luma_native_auth_session_check","contype":"c","convalidated":true,"def":"CHECK ((access_expires_at > created_at))","condeferrable":false,"condeferred":false,"conislocal":true},{"conname":"luma_native_auth_session_check1","contype":"c","convalidated":true,"def":"CHECK ((refresh_expires_at >= access_expires_at))","condeferrable":false,"condeferred":false,"conislocal":true},{"conname":"luma_native_auth_session_check2","contype":"c","convalidated":true,"def":"CHECK ((revoked_at >= created_at))","condeferrable":false,"condeferred":false,"conislocal":true},{"conname":"luma_native_auth_session_created_at_check","contype":"c","convalidated":true,"def":"CHECK ((created_at > 0))","condeferrable":false,"condeferred":false,"conislocal":true},{"conname":"luma_native_auth_session_id_check","contype":"c","convalidated":true,"def":"CHECK ((id ~ '^[A-Za-z0-9_-]{43}$'::text))","condeferrable":false,"condeferred":false,"conislocal":true},{"conname":"luma_native_auth_session_previous_refresh_hash_check","contype":"c","convalidated":true,"def":"CHECK ((previous_refresh_hash ~ '^[0-9a-f]{64}$'::text))","condeferrable":false,"condeferred":false,"conislocal":true},{"conname":"luma_native_auth_session_refresh_hash_check","contype":"c","convalidated":true,"def":"CHECK ((refresh_hash ~ '^[0-9a-f]{64}$'::text))","condeferrable":false,"condeferred":false,"conislocal":true},{"conname":"luma_native_auth_session_owner_fkey","contype":"f","convalidated":true,"def":"FOREIGN KEY (owner) REFERENCES public.luma_users(id) ON DELETE CASCADE","condeferrable":false,"condeferred":false,"conislocal":true},{"conname":"luma_native_auth_session_pkey","contype":"p","convalidated":true,"def":"PRIMARY KEY (id)","condeferrable":false,"condeferred":false,"conislocal":true},{"conname":"luma_native_auth_session_access_hash_key","contype":"u","convalidated":true,"def":"UNIQUE (access_hash)","condeferrable":false,"condeferred":false,"conislocal":true},{"conname":"luma_native_auth_session_previous_refresh_hash_key","contype":"u","convalidated":true,"def":"UNIQUE (previous_refresh_hash)","condeferrable":false,"condeferred":false,"conislocal":true},{"conname":"luma_native_auth_session_refresh_hash_key","contype":"u","convalidated":true,"def":"UNIQUE (refresh_hash)","condeferrable":false,"condeferred":false,"conislocal":true}],"indexes":[{"def":"CREATE INDEX luma_native_auth_session_expiry ON public.luma_native_auth_session USING btree (refresh_expires_at)","indisunique":false,"indisprimary":false,"indisvalid":true,"indisready":true,"indislive":true,"indimmediate":true},{"def":"CREATE INDEX luma_native_auth_session_owner ON public.luma_native_auth_session USING btree (owner)","indisunique":false,"indisprimary":false,"indisvalid":true,"indisready":true,"indislive":true,"indimmediate":true},{"def":"CREATE UNIQUE INDEX luma_native_auth_session_access_hash_key ON public.luma_native_auth_session USING btree (access_hash)","indisunique":true,"indisprimary":false,"indisvalid":true,"indisready":true,"indislive":true,"indimmediate":true},{"def":"CREATE UNIQUE INDEX luma_native_auth_session_pkey ON public.luma_native_auth_session USING btree (id)","indisunique":true,"indisprimary":true,"indisvalid":true,"indisready":true,"indislive":true,"indimmediate":true},{"def":"CREATE UNIQUE INDEX luma_native_auth_session_previous_refresh_hash_key ON public.luma_native_auth_session USING btree (previous_refresh_hash)","indisunique":true,"indisprimary":false,"indisvalid":true,"indisready":true,"indislive":true,"indimmediate":true},{"def":"CREATE UNIQUE INDEX luma_native_auth_session_refresh_hash_key ON public.luma_native_auth_session USING btree (refresh_hash)","indisunique":true,"indisprimary":false,"indisvalid":true,"indisready":true,"indislive":true,"indimmediate":true}]}};

const tableNames=['luma_native_auth_flow','luma_native_auth_session'];
async function verifyAuth(client){
  const metadata=await schemaMetadata(client,'luma_users');
  if(metadata.relation.length!==1||!isOrdinary(metadata.relation[0]))fail('AUTH_SCHEMA_UNEXPECTED');
  for(const name of ['id','email','name']){
    const c=metadata.columns.find(v=>v.attname===name);
    if(!c||c.type!=='text'||!c.attnotnull||!c.defaultcollation||c.attidentity||c.attgenerated)fail('AUTH_SCHEMA_UNEXPECTED');
  }
  const p=metadata.constraints.filter(c=>c.contype==='p');
  if(p.length!==1||p[0].def!=='PRIMARY KEY (id)'||!p[0].convalidated||p[0].condeferrable||p[0].condeferred)fail('AUTH_SCHEMA_UNEXPECTED');
  const [role]=await query(client,`
    SELECT has_schema_privilege(current_user,'public','USAGE') AS schema_usage,
           has_table_privilege(current_user,'public.luma_users','SELECT') AS auth_read`);
  if(!role||Object.values(role).some(v=>v!==true))fail('NATIVE_ROLE_UNEXPECTED');
}
async function verifyNative(client,name,kind){
  const actual=await schemaMetadata(client,name);
  if(!isDeepStrictEqual(actual,expected[kind]))fail('NATIVE_SCHEMA_UNEXPECTED');
  const hooks=await query(client,`
    SELECT
      NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgrelid=to_regclass($1) AND NOT tgisinternal) AS no_triggers,
      NOT EXISTS (SELECT 1 FROM pg_rewrite WHERE ev_class=to_regclass($1)) AS no_rules,
      NOT EXISTS (SELECT 1 FROM pg_policy WHERE polrelid=to_regclass($1)) AS no_policies`,['public.'+name]);
  if(hooks.length!==1||Object.values(hooks[0]).some(v=>v!==true))fail('NATIVE_SCHEMA_UNEXPECTED');
  const roles=await query(client,`
    SELECT has_table_privilege(current_user,$1,'SELECT') AS r,
           has_table_privilege(current_user,$1,'INSERT') AS i,
           has_table_privilege(current_user,$1,'UPDATE') AS u,
           has_table_privilege(current_user,$1,'DELETE') AS d`,['public.'+name]);
  if(roles.length!==1||Object.values(roles[0]).some(v=>v!==true))fail('NATIVE_ROLE_UNEXPECTED');
}
export async function migrateNativeAuth(client){
  const statement=ddl();
  let began=false;
  try{
    await client.query('BEGIN');began=true;
    await client.query("SET LOCAL search_path=pg_catalog");
    await client.query("SET LOCAL lock_timeout='2s'");
    await client.query("SET LOCAL statement_timeout='8s'");
    await client.query("SET LOCAL idle_in_transaction_session_timeout='10s'");
    const lock=await query(client,'SELECT pg_try_advisory_xact_lock(592345728,120832) AS locked');
    if(lock.length!==1||lock[0].locked!==true)fail('MIGRATION_BUSY');
    await verifyAuth(client);
    const exists=await Promise.all(tableNames.map(name=>relation(client,name)));
    if(exists[0].length!==exists[1].length||exists.some(x=>x.length>1))fail('NATIVE_SCHEMA_UNEXPECTED');
    const status=exists[0].length?'already-present':'created';
    if(status==='created'){
      const [privileges]=await query(client,`
        SELECT has_schema_privilege(current_user,'public','CREATE') AS schema_create,
        has_table_privilege(current_user,'public.luma_users','REFERENCES') AS auth_reference`);
      if(!privileges||Object.values(privileges).some(v=>v!==true))fail('NATIVE_ROLE_UNEXPECTED');
      await client.query(statement);
    }
    // Both exact or neither: no DDL for pre-existing schema, ever.
    await verifyNative(client,tableNames[0],'flow');
    await verifyNative(client,tableNames[1],'session');
    await client.query('COMMIT');began=false;
    return {status,schema:'luma_native_auth_v1',verified:true};
  }catch(error){
    if(began){
      try{await client.query('ROLLBACK')}catch{fail('DATABASE_ROLLBACK_FAILED')}
    }
    fail(safeCode(error));
  }
}
export async function runProduction(){
  assertProductionInvocation(process.env,process.argv.slice(2));
  ddl(); // confirm reviewed file before loading driver or accessing DATABASE_URL
  if(!process.env.DATABASE_URL)fail('DATABASE_OPERATION_FAILED');
  // pg is the existing locked PostgreSQL driver from @prisma/adapter-pg.
  // The write-only Vercel credential remains solely in the build's server process.
  let client;
  try{
    const {Client}=await import('pg');
    client=new Client({connectionString:process.env.DATABASE_URL,application_name:'luma-native-auth-schema-v1',
      connectionTimeoutMillis:6000,query_timeout:12000});
    // Prevent unsolicited driver diagnostics from including credentials or server details.
    client.on('error',()=>{});
    await client.connect();
    return await migrateNativeAuth(client);
  }finally{
    if(client){try{await client.end()}catch{fail('DATABASE_DISCONNECT_FAILED')}}
  }
}
if(process.argv[1]&&import.meta.url===pathToFileURL(process.argv[1]).href){
  try{
    const result=await runProduction();
    console.log('LUMA_NATIVE_AUTH_MIGRATION '+result.status+' verified');
  }catch(error){
    console.error('LUMA_NATIVE_AUTH_MIGRATION failed '+safeCode(error));
    process.exitCode=1;
  }
}

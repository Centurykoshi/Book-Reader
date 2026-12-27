// Deliberately not part of the normal package build or any HTTP route.
// Run only in a reviewed, explicitly authorized one-off Vercel production build.
import {createHash} from 'node:crypto';
import {readFileSync} from 'node:fs';
import {pathToFileURL} from 'node:url';
import {isDeepStrictEqual} from 'node:util';

export const APPROVAL_ARG='--apply-approved-vocabulary-v1';
export const PROJECT_ID='prj_Tgh2iwvTIc684HHw9an2NwgTybmJ';
const PROJECT_NAME='book-reader';
const SQL_SHA256='bd863b1b9c56d2a49447d05cb1d2d69545fe92b19c75f72805491f94139a7352';
const SAFE_CODES=new Set([
  'INVOCATION_REFUSED','MIGRATION_SQL_CHANGED','AUTH_SCHEMA_UNEXPECTED','VOCABULARY_SCHEMA_UNEXPECTED',
  'MIGRATION_BUSY','DATABASE_OPERATION_FAILED','DATABASE_ROLLBACK_FAILED','DATABASE_DISCONNECT_FAILED'
]);
class MigrationFailure extends Error{
  constructor(code){super(code);this.code=code}
}
const fail=code=>{throw new MigrationFailure(code)};
export const safeCode=error=>error instanceof MigrationFailure&&SAFE_CODES.has(error.code)?error.code:'DATABASE_OPERATION_FAILED';
export function assertProductionInvocation(env,args){
  if(args.length!==1||args[0]!==APPROVAL_ARG||
     env.VERCEL!=='1'||env.CI!=='1'||env.VERCEL_ENV!=='production'||env.VERCEL_TARGET_ENV!=='production'||
     env.VERCEL_PROJECT_ID!==PROJECT_ID||env.VERCEL_PROJECT_NAME!==PROJECT_NAME||
     typeof env.VERCEL_DEPLOYMENT_ID!=='string'||!/^dpl_[A-Za-z0-9]{12,80}$/.test(env.VERCEL_DEPLOYMENT_ID))
    fail('INVOCATION_REFUSED');
}
function ddl(){
  const sql=readFileSync(new URL('../prisma/vocabulary.sql',import.meta.url),'utf8');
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
const column=(name,type,notNull,def=null)=>({attname:name,type,attnotnull:notNull,default:def,attidentity:'',attgenerated:'',defaultcollation:true});
const constraint=(name,type,definition)=>({conname:name,contype:type,convalidated:true,def:definition,condeferrable:false,condeferred:false,conislocal:true});
const expectedColumns=[
  column('owner','text',true),column('key','text',true),column('at','bigint',true),
  column('deleted','boolean',true,'false'),column('payload','jsonb',false),
];
const expectedConstraints=[
  constraint('luma_vocabulary_at_check','c','CHECK ((at > 0))'),
  constraint('luma_vocabulary_check','c',"CHECK (((deleted AND (payload IS NULL)) OR ((NOT deleted) AND (payload IS NOT NULL) AND (jsonb_typeof(payload) = 'object'::text))))"),
  constraint('luma_vocabulary_key_check','c',"CHECK ((key ~ '^[0-9a-f]{64}$'::text))"),
  constraint('luma_vocabulary_owner_fkey','f','FOREIGN KEY (owner) REFERENCES public.luma_users(id) ON DELETE CASCADE'),
  constraint('luma_vocabulary_pkey','p','PRIMARY KEY (owner, key)'),
];
async function verifyAuth(client){
  const r=await relation(client,'luma_users');
  if(r.length!==1||!isOrdinary(r[0]))fail('AUTH_SCHEMA_UNEXPECTED');
  const c=await cols(client,'luma_users');
  const id=c.find(v=>v.attname==='id');
  // Existing auth may have its own legitimate column defaults/unique constraints.
  // Require only the expected referenced text ID and a validated sole-column PK.
  if(!id||id.type!=='text'||!id.attnotnull||!id.defaultcollation||id.attidentity||id.attgenerated)
    fail('AUTH_SCHEMA_UNEXPECTED');
  const p=(await cons(client,'luma_users')).filter(v=>v.contype==='p');
  if(p.length!==1||p[0].def!=='PRIMARY KEY (id)'||!p[0].convalidated||p[0].condeferrable||p[0].condeferred)
    fail('AUTH_SCHEMA_UNEXPECTED');
}
async function verifyVocabulary(client){
  const r=await relation(client,'luma_vocabulary');
  if(r.length!==1||!isOrdinary(r[0])||
     !isDeepStrictEqual(await cols(client,'luma_vocabulary'),expectedColumns)||
     !isDeepStrictEqual(await cons(client,'luma_vocabulary'),expectedConstraints))
    fail('VOCABULARY_SCHEMA_UNEXPECTED');
  const indexes=await query(client,`
    SELECT pg_get_indexdef(indexrelid) AS def,indisunique,indisprimary,indisvalid,indisready,indislive,indimmediate
    FROM pg_index WHERE indrelid=to_regclass('public.luma_vocabulary')`);
  const expectedIndex={
    def:'CREATE UNIQUE INDEX luma_vocabulary_pkey ON public.luma_vocabulary USING btree (owner, key)',
    indisunique:true,indisprimary:true,indisvalid:true,indisready:true,indislive:true,indimmediate:true
  };
  if(!isDeepStrictEqual(indexes,[expectedIndex]))fail('VOCABULARY_SCHEMA_UNEXPECTED');
  const hooks=await query(client,`
    SELECT
      NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgrelid=to_regclass('public.luma_vocabulary') AND NOT tgisinternal) AS no_triggers,
      NOT EXISTS (SELECT 1 FROM pg_rewrite WHERE ev_class=to_regclass('public.luma_vocabulary')) AS no_rules,
      NOT EXISTS (SELECT 1 FROM pg_policy WHERE polrelid=to_regclass('public.luma_vocabulary')) AS no_policies`);
  if(hooks.length!==1||Object.values(hooks[0]).some(v=>v!==true))fail('VOCABULARY_SCHEMA_UNEXPECTED');
}
// Receives an explicitly supplied transaction-capable client for in-memory tests.
// No connection, credentials, or production actions occur on import.
export async function migrateVocabulary(client){
  const statement=ddl();
  let began=false;
  try{
    await client.query('BEGIN');began=true;
    await client.query("SET LOCAL search_path=pg_catalog");
    await client.query("SET LOCAL lock_timeout='2s'");
    await client.query("SET LOCAL statement_timeout='8s'");
    await client.query("SET LOCAL idle_in_transaction_session_timeout='10s'");
    const lock=await query(client,'SELECT pg_try_advisory_xact_lock(592345728,120831) AS locked');
    if(lock.length!==1||lock[0].locked!==true)fail('MIGRATION_BUSY');
    await verifyAuth(client);
    const exists=await relation(client,'luma_vocabulary');
    const status=exists.length?'already-present':'created';
    if(!exists.length)await client.query(statement);
    // Intentionally no DDL for any pre-existing relation, even if malformed.
    await verifyVocabulary(client);
    await client.query('COMMIT');began=false;
    return {status,schema:'luma_vocabulary',verified:true};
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
    client=new Client({connectionString:process.env.DATABASE_URL,application_name:'luma-vocabulary-schema-v1',
      connectionTimeoutMillis:6000,query_timeout:12000});
    // Prevent unsolicited driver diagnostics from including credentials or server details.
    client.on('error',()=>{});
    await client.connect();
    return await migrateVocabulary(client);
  }finally{
    if(client){try{await client.end()}catch{fail('DATABASE_DISCONNECT_FAILED')}}
  }
}
if(process.argv[1]&&import.meta.url===pathToFileURL(process.argv[1]).href){
  try{
    const result=await runProduction();
    console.log('LUMA_VOCABULARY_MIGRATION '+result.status+' verified');
  }catch(error){
    console.error('LUMA_VOCABULARY_MIGRATION failed '+safeCode(error));
    process.exitCode=1;
  }
}

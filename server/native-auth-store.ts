import { challengeFor, token, tokenHash, iso, nativeTiming, type StartInput, type ExchangeInput } from './native-auth-model.js';

/** Every SQL string is static with bound positional argument values only. */
export interface NativeSql{
  query<T extends object>(sql:string,values?:readonly unknown[]):Promise<T[]>;
  transaction<T>(work:(tx:NativeSql)=>Promise<T>):Promise<T>;
}
type Flow={id:string;platform:string;redirect_uri:string;state:string;owner:string|null;code_hash:string|null;expires_at:bigint|number;consumed_at:bigint|number|null};
type Owner={id:string;email:string;name:string};
type SessionRow={id:string;owner:string;access_expires_at:bigint|number;refresh_expires_at:bigint|number};
export type NativeSession={ownerId:string;sessionId:string;email:string;displayName:string;accessExpiresAt:string};
type TokenResponse=NativeSession & {accessToken:string;refreshToken:string;refreshExpiresAt:string};
export class NativeAuthStore{
  constructor(readonly db:NativeSql,readonly now=()=>Date.now(),readonly random=token){}
  async start(input:StartInput,clientKey:string){
    if(!/^[0-9a-f]{64}$/.test(clientKey))throw Error("Invalid rate key");
    const n=this.now(),id=this.random(),expires=n+nativeTiming.flow;
    return this.db.transaction(async tx=>{
      // Bounded public flow creation. Only our two new native tables are cleaned.
      await tx.query('SELECT pg_advisory_xact_lock(124829571)::text AS held');
      await tx.query('DELETE FROM public.luma_native_auth_flow WHERE id IN (SELECT id FROM public.luma_native_auth_flow WHERE expires_at <= $1 ORDER BY expires_at LIMIT 256) RETURNING id',[BigInt(n)]);
      await tx.query('DELETE FROM public.luma_native_auth_session WHERE id IN (SELECT id FROM public.luma_native_auth_session WHERE refresh_expires_at <= $1 ORDER BY refresh_expires_at LIMIT 256) RETURNING id',[BigInt(n)]);
      const [count]=await tx.query<{n:number}>('SELECT count(*)::int AS n FROM public.luma_native_auth_flow WHERE consumed_at IS NULL AND expires_at>$1',[BigInt(n)]);
      if(count.n>=1024)return null;
      const [recent]=await tx.query<{n:number}>('SELECT count(*)::int AS n FROM public.luma_native_auth_flow WHERE client_key=$1 AND created_at>$2',[clientKey,BigInt(n-nativeTiming.flow)]);
      if(recent.n>=12)return null;
      await tx.query('INSERT INTO public.luma_native_auth_flow(id,platform,redirect_uri,challenge,state,created_at,expires_at,client_key) VALUES($1,$2,$3,$4,$5,$6,$7,$8) RETURNING id',
        [id,input.platform,input.redirectUri,input.codeChallenge,input.state,BigInt(n),BigInt(expires),clientKey]);
      return {flowId:id,expiresAt:iso(expires)};
    });
  }
  async flow(id:string){
    const [f]=await this.db.query<Flow>('SELECT id,platform,redirect_uri,state,owner,code_hash,expires_at,consumed_at FROM public.luma_native_auth_flow WHERE id=$1 AND expires_at>$2',[id,BigInt(this.now())]);
    return f&&!f.code_hash&&!f.consumed_at?f:null;
  }
  async approval(id:string,owner:string,browserSessionId:string){
    const approval=this.random(),n=this.now();
    const rows=await this.db.query<{id:string}>(
      'UPDATE public.luma_native_auth_flow SET owner=$2,approval_hash=$3,approval_expires_at=LEAST(expires_at,$4),approval_session_hash=$6 WHERE id=$1 AND expires_at>$5 AND code_hash IS NULL AND consumed_at IS NULL RETURNING id',
      [id,owner,tokenHash(approval),BigInt(n+nativeTiming.approval),BigInt(n),tokenHash(browserSessionId)]);
    return rows.length===1?approval:null;
  }
  async approve(id:string,owner:string,browserSessionId:string,approval:string){
    const code=this.random(),n=this.now();
    const [r]=await this.db.query<{state:string;redirect_uri:string}>(
      'UPDATE public.luma_native_auth_flow SET code_hash=$4,code_expires_at=LEAST(expires_at,$5),approval_hash=NULL,approval_expires_at=NULL,approval_session_hash=NULL WHERE id=$1 AND owner=$2 AND approval_hash=$3 AND approval_session_hash=$7 AND approval_expires_at>$6 AND expires_at>$6 AND code_hash IS NULL AND consumed_at IS NULL RETURNING state,redirect_uri',
      [id,owner,tokenHash(approval),tokenHash(code),BigInt(n+nativeTiming.code),BigInt(n),tokenHash(browserSessionId)]);
    return r?{flowId:id,code,state:r.state,redirectUri:r.redirect_uri}:null;
  }
  private async owner(tx:NativeSql,owner:string){
    const [u]=await tx.query<Owner>('SELECT id,email,name FROM public.luma_users WHERE id=$1',[owner]);
    if(!u)throw Error('Native owner unavailable');
    return u;
  }
  private response(row:SessionRow,owner:Owner,accessToken:string,refreshToken:string):TokenResponse{
    return {ownerId:row.owner,sessionId:row.id,email:owner.email,displayName:owner.name,
      accessToken,refreshToken,accessExpiresAt:iso(Number(row.access_expires_at)),refreshExpiresAt:iso(Number(row.refresh_expires_at))};
  }
  async exchange(input:ExchangeInput){
    const n=this.now(),session=this.random(),access=this.random(),refresh=this.random();
    return this.db.transaction(async tx=>{
      // Atomically consume one-time authorization code; insert session in the
      // same transaction, so a partial operation cannot lose or duplicate it.
      const [flow]=await tx.query<{owner:string}>(
        'UPDATE public.luma_native_auth_flow SET consumed_at=$5 WHERE id=$1 AND code_hash=$2 AND challenge=$3 AND redirect_uri=$4 AND state=$6 AND code_expires_at>$5 AND expires_at>$5 AND consumed_at IS NULL AND owner IS NOT NULL RETURNING owner',
        [input.flowId,tokenHash(input.code),challengeFor(input.codeVerifier),input.redirectUri,BigInt(n),input.state]);
      if(!flow)return null;
      const [row]=await tx.query<SessionRow>(
        'INSERT INTO public.luma_native_auth_session(id,owner,access_hash,refresh_hash,created_at,access_expires_at,refresh_expires_at) VALUES($1,$2,$3,$4,$5,$6,$7) RETURNING id,owner,access_expires_at,refresh_expires_at',
        [session,flow.owner,tokenHash(access),tokenHash(refresh),BigInt(n),BigInt(n+nativeTiming.access),BigInt(n+nativeTiming.refresh)]);
      return this.response(row,await this.owner(tx,row.owner),access,refresh);
    });
  }
  async refresh(refreshToken:string){
    const n=this.now(),access=this.random(),refresh=this.random(),h=tokenHash(refreshToken);
    return this.db.transaction(async tx=>{
      const [row]=await tx.query<SessionRow>(
        'UPDATE public.luma_native_auth_session SET previous_refresh_hash=refresh_hash,access_hash=$2,refresh_hash=$3,access_expires_at=LEAST(refresh_expires_at,$4) WHERE refresh_hash=$1 AND revoked_at IS NULL AND refresh_expires_at>$5 RETURNING id,owner,access_expires_at,refresh_expires_at',
        [h,tokenHash(access),tokenHash(refresh),BigInt(n+nativeTiming.access),BigInt(n)]);
      if(!row){
        // Reuse of immediately replaced refresh token revokes the family.
        await tx.query('UPDATE public.luma_native_auth_session SET revoked_at=$2 WHERE previous_refresh_hash=$1 AND revoked_at IS NULL RETURNING id',[h,BigInt(n)]);
        return null;
      }
      return this.response(row,await this.owner(tx,row.owner),access,refresh);
    });
  }
  async revoke(refreshToken:string){
    await this.db.query('UPDATE public.luma_native_auth_session SET revoked_at=$2 WHERE (refresh_hash=$1 OR previous_refresh_hash=$1) AND revoked_at IS NULL RETURNING id',
      [tokenHash(refreshToken),BigInt(this.now())]);
  }
  async session(accessToken:string):Promise<NativeSession|null>{
    const [row]=await this.db.query<SessionRow & {email:string;name:string}>(
      'SELECT s.id,s.owner,s.access_expires_at,s.refresh_expires_at,u.email,u.name FROM public.luma_native_auth_session s JOIN public.luma_users u ON u.id=s.owner WHERE s.access_hash=$1 AND s.revoked_at IS NULL AND s.access_expires_at>$2 AND s.refresh_expires_at>$2',
      [tokenHash(accessToken),BigInt(this.now())]);
    return row?{ownerId:row.owner,sessionId:row.id,email:row.email,displayName:row.name,accessExpiresAt:iso(Number(row.access_expires_at))}:null;
  }
}

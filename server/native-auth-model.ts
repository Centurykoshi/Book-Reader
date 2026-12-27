import { createHash, randomBytes } from 'node:crypto';
import { z } from 'zod';

export const nativeOrigin='https://bookwarmlight.vercel.app';
export const androidRedirect='com.centurykoshi.lumareader:/oauth/callback';
export const opaque=z.string().regex(/^[A-Za-z0-9_-]{43}$/);
const verifier=z.string().regex(/^[A-Za-z0-9._~-]{43,128}$/);
export const nativeStart=z.object({platform:z.enum(['windows','android']),codeChallenge:opaque,
  codeChallengeMethod:z.literal('S256'),state:opaque,redirectUri:z.string().max(160)}).strict().refine(x=>validRedirect(x.platform,x.redirectUri));
export const nativeExchange=z.object({flowId:opaque,code:opaque,codeVerifier:verifier,redirectUri:z.string().max(160),state:opaque}).strict();
export const nativeRefresh=z.object({refreshToken:opaque}).strict();
export const nativeApprove=z.object({flowId:opaque,approval:opaque}).strict();
export function validRedirect(platform:string,uri:string){
  if(platform==='android')return uri===androidRedirect;
  if(platform!=='windows')return false;
  const m=/^http:\/\/127\.0\.0\.1:([1-9][0-9]{3,4})\/luma-native\/callback$/.exec(uri);
  return !!m&&Number(m[1])>=1024&&Number(m[1])<=65535;
}
export const token=()=>randomBytes(32).toString('base64url');
export const tokenHash=(s:string)=>createHash('sha256').update(s).digest('hex');
export const challengeFor=(s:string)=>createHash('sha256').update(s).digest('base64url');
export function bearer(value:unknown){
  return typeof value==='string'&&/^Bearer [A-Za-z0-9_-]{43}$/.test(value)?value.slice(7):null;
}
export const iso=(n:number)=>new Date(n).toISOString();
export type StartInput=z.infer<typeof nativeStart>;
export type ExchangeInput=z.infer<typeof nativeExchange>;
export const nativeTiming={flow:5*60_000,approval:2*60_000,code:90_000,access:15*60_000,refresh:30*24*60*60_000} as const;

export function nativeBridgeEnabled(req:{headers:{host?:string}},env:Record<string,string|undefined>=process.env){
  try{
    const configured=new URL(env.BETTER_AUTH_URL??nativeOrigin);
    return env.VERCEL_ENV==='production'&&configured.origin===nativeOrigin&&configured.pathname==='/'&&
      !configured.search&&!configured.hash&&!configured.username&&!configured.password&&req.headers.host==='bookwarmlight.vercel.app';
  }catch{return false;}
}

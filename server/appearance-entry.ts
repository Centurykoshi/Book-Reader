import type {IncomingMessage,ServerResponse} from 'node:http';
import {db,session} from './auth.js';
import {appearanceRoute} from './appearance.js';

export default async function handle(req:IncomingMessage,res:ServerResponse){
  const origin=process.env.BETTER_AUTH_URL??(process.env.VERCEL_ENV==='production'?'https://bookwarmlight.vercel.app':undefined);
  const preview=process.env.VERCEL_ENV==='preview'?[process.env.VERCEL_BRANCH_URL,process.env.VERCEL_URL].filter(Boolean).map(host=>'https://'+host):[];
  const allowed=[...preview,...(origin?[new URL(origin).origin]:[])];
  const owner=(await session(req))?.user.id;
  return appearanceRoute(req,res,owner,{
    async read(id){
      const [record]=await db.$queryRaw<Array<{settings:unknown}>>`SELECT "settings" FROM luma_appearance WHERE "owner" = ${id}`;
      return record?.settings;
    },
    async write(id,profile){
      const data=JSON.stringify(profile);
      await db.$executeRaw`INSERT INTO luma_appearance ("owner","settings") VALUES (${id}, ${data}::jsonb)
        ON CONFLICT ("owner") DO UPDATE SET "settings"=EXCLUDED."settings","updatedAt"=CURRENT_TIMESTAMP`;
    }
  },allowed);
}

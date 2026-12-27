import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import {PGlite} from '@electric-sql/pglite';
const db=await PGlite.create();try{
 for(const file of ['luma','auth','vocabulary'])await db.exec(readFileSync('prisma/'+file+'.sql','utf8'));
 await db.exec("INSERT INTO luma_users(id,name,email,\"createdAt\",\"updatedAt\") VALUES ('a','A','a@example.invalid',now(),now()),('b','B','b@example.invalid',now(),now())");
 const source=readFileSync('server/vocabulary-entry.ts','utf8'),sql=source.match(/\x60(INSERT INTO public.luma_vocabulary[\s\S]*?RETURNING key,at,deleted,payload)\x60/)[1];
 let i=0;const query=sql.replace(/\$\{[^}]+\}/g,()=>'$'+(++i));assert.equal(i,5);
 const key='a'.repeat(64),payload={term:'serene',sense:{definition:'calm'}},write=async(owner,stamp,deleted,body)=>(await db.query(query,[owner,key,stamp,deleted,body===null?null:JSON.stringify(body)])).rows[0];
 assert.equal((await write('a',10,false,payload)).deleted,false);assert.equal((await write('a',11,true,null)).deleted,true);assert.equal((await write('a',10,false,payload)).deleted,true);assert.equal((await write('a',11,false,payload)).deleted,true);assert.equal((await write('a',12,false,payload)).deleted,false);assert.equal((await write('b',9,true,null)).deleted,true);
 const rows=(await db.query('SELECT owner,key,at,deleted,payload FROM luma_vocabulary ORDER BY owner')).rows;assert.equal(rows.length,2);assert.equal(rows[0].deleted,false);assert.equal(rows[1].payload,null);console.log('PASS actual additive schema and exact production SQL upsert in isolated PGlite: owner separation, stale/tie tombstone, deliberate later resave.');
}finally{await db.close()}

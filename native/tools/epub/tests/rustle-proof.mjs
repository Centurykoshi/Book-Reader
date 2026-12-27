import assert from 'node:assert/strict';
import {nativeRustle,rustleGain,playbackRate} from '../scripts/native-rustle.mjs';
let allowed=true,plays=0,stops=0,decodeBytes=0,lastGain,lastRate,ctx;
class FakeAudioContext{
 constructor(){ctx=this;this.currentTime=1;this.state='running';this.destination={};}
 async decodeAudioData(data){decodeBytes=data.byteLength;return {duration:.21};}
 async resume(){this.state='running';}
 async close(){this.state='closed';}
 createGain(){const g={value:0,cancelScheduledValues(){},setValueAtTime(v){g.value=v},linearRampToValueAtTime(v){g.value=v}};return{gain:g,connect(){lastGain=g.value;},disconnect(){}};}
 createBufferSource(){const s={playbackRate:{value:1},connect(){},disconnect(){},start(){plays++;lastRate=s.playbackRate.value;},stop(){stops++;s.onended?.();}};return s;}
}
const env={AudioContext:FakeAudioContext,navigator:{userActivation:{isActive:false}}};
const rustle=nativeRustle(()=>allowed,env);
rustle.preload();rustle.commit();assert.equal(plays,0);assert.equal(ctx,undefined);
rustle.prime(false);assert.equal(ctx,undefined); // no unactivated direct gesture
rustle.prime(true);rustle.commit();assert.equal(plays,0); // cold buffer skips, never defers late
await Promise.resolve();await Promise.resolve();
rustle.commit();assert.equal(plays,1);assert.equal(decodeBytes,2204);assert.equal(lastGain,rustleGain);assert.equal(lastRate,playbackRate);
rustle.commit();assert.equal(plays,1); // duplicate <95ms
ctx.currentTime+=.25;allowed=false;rustle.stop();rustle.commit();assert.equal(plays,1);
allowed=true;rustle.commit();assert.equal(plays,2);
rustle.close();rustle.commit();assert.equal(plays,2);assert.ok(stops>=2);
console.log('PASS exact embedded 2204-byte sound; no startup/untrusted/cold-delay; gain .18, rate 1.2; duplicate suppression; muted and close stop');

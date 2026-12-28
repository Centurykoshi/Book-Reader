import sample from './page-turn.mp3';
// Exact web page-turn recording and playback parameters; no network request.
// Native content WebView invokes only on genuine committed page turns.
export const rustleGain=.18,playbackRate=1.2;
export function nativeRustle(usable,env=window){
 let ctx,source,last=-Infinity,buffer,loading=false;
 function prepare(){
   if(!usable()||!ctx||buffer||loading)return;
   const output=ctx;loading=true;
   void output.decodeAudioData(sample.buffer.slice(sample.byteOffset,sample.byteOffset+sample.byteLength))
     .then(decoded=>{if(ctx===output)buffer=decoded;}).catch(()=>{}).finally(()=>{loading=false;});
 }
 function stop(){
   const active=source,output=ctx;source=undefined;
   if(!active||!output)return;
   try{const t=output.currentTime,g=active.gain.gain;
     g.cancelScheduledValues(t);g.setValueAtTime(g.value,t);g.linearRampToValueAtTime(0,t+.009);active.play.stop(t+.011);
   }catch{}
 }
 function prime(trustedNative=false){
   if(!usable()||(!trustedNative&&env.navigator.userActivation?.isActive===false))return;
   try{const Ctor=env.AudioContext??env.webkitAudioContext;if(!Ctor)return;
     ctx??=new Ctor();if(ctx.state!=='running'&&ctx.state!=='closed')void ctx.resume().catch(()=>{});
     prepare();
   }catch{}
 }
 function commit(){
   const output=ctx;
   if(!output||!buffer||!usable()||output.state!=='running'||output.currentTime-last<.095)return false;
   try{stop();const play=output.createBufferSource(),gain=output.createGain();
     play.buffer=buffer;play.playbackRate.value=playbackRate;gain.gain.value=rustleGain;
     play.connect(gain);gain.connect(output.destination);
     play.onended=()=>{play.disconnect();gain.disconnect();if(source?.play===play)source=undefined;};
     source={play,gain};last=output.currentTime;play.start();return true;
   }catch{stop();return false;}
 }
 function close(){stop();const output=ctx;ctx=undefined;buffer=undefined;if(output&&output.state!=='closed')void output.close().catch(()=>{});}
 return {prime,commit,stop,close,preload:prepare};
}

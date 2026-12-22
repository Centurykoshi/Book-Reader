import sampleUrl from './audio/page-turn.mp3?no-inline';

export const rustleGain=.18;
const playbackRate=1.2;
const preference='book-reader-epub-rustle-v1';
type AudioWindow=Window&{webkitAudioContext?:typeof AudioContext};

export function epubRustle(input:HTMLInputElement,motion:MediaQueryList){
  let enabled=true;
  try{enabled=localStorage.getItem(preference)!=='muted';}catch{}
  input.checked=enabled;
  let ctx:AudioContext|undefined,source:{play:AudioBufferSourceNode;gain:GainNode}|undefined,last=-Infinity;
  let bytes:Promise<ArrayBuffer|undefined>|undefined,buffer:AudioBuffer|undefined,loading=false;
  const usable=()=>enabled&&!motion.matches&&!document.hidden;
  function prepare(){
    if(!usable())return;
    bytes??=fetch(sampleUrl).then(r=>r.ok?r.arrayBuffer():undefined).catch(()=>undefined);
    const output=ctx;
    if(!output||buffer||loading)return;
    loading=true;
    void bytes.then(data=>data&&output.decodeAudioData(data.slice(0)))
      .then(decoded=>{if(decoded)buffer=decoded;else bytes=undefined;})
      .catch(()=>{bytes=undefined;}).finally(()=>{loading=false;});
  }
  function stop(){
    const active=source,output=ctx;source=undefined;
    if(!active||!output)return;
    try{
      const t=output.currentTime,g=active.gain.gain;
      g.cancelScheduledValues(t);g.setValueAtTime(g.value,t);g.linearRampToValueAtTime(0,t+.009);
      active.play.stop(t+.011);
    }catch{}
  }
  input.onchange=()=>{
    enabled=input.checked;
    if(enabled)prime();else stop();
    try{localStorage.setItem(preference,enabled?'on':'muted');}catch{}
  };
  motion.addEventListener('change',()=>{if(motion.matches)stop();});
  document.addEventListener('visibilitychange',()=>{if(document.hidden)stop();});
  // Load the small local asset early, but unlock audio only during input.
  // A cold load may skip the first sound; do not play it after the turn.
  function prime(){
    if(!usable()||navigator.userActivation?.isActive===false)return;
    try{
      const Ctor=window.AudioContext??(window as AudioWindow).webkitAudioContext;
      if(!Ctor)return;
      ctx??=new Ctor();
      if(ctx.state!=='running'&&ctx.state!=='closed')void ctx.resume().catch(()=>{});
      prepare();
    }catch{}
  }
  function commit(){
    const output=ctx;
    if(!output||!buffer||!usable()||output.state!=='running'||output.currentTime-last<.095)return;
    try{
      stop();
      const play=output.createBufferSource(),gain=output.createGain();
      play.buffer=buffer;play.playbackRate.value=playbackRate;
      gain.gain.value=rustleGain;
      play.connect(gain);gain.connect(output.destination);
      play.onended=()=>{
        play.disconnect();gain.disconnect();
        if(source?.play===play)source=undefined;
      };
      source={play,gain};last=output.currentTime;play.start();
    }catch{stop();}
  }
  // Cache in the reading room only when a turn can use it.
  function preload(){prepare();}
  return {prime,stop,commit,preload};
}

export const rustleSeconds=.245,rustleGain=.043;
const preference='book-reader-epub-rustle-v1';
type AudioWindow=Window&{webkitAudioContext?:typeof AudioContext};
export function makeRustlePCM(rate:number,seed:number){
  // Three softly overlapped fibrous bursts, with no speech, recording or
  // external assets. Filtered noise keeps this small and device-local.
  let state=seed||1,low=0,high=0,grain=0;
  const out=new Float32Array(Math.ceil(rate*rustleSeconds));
  for(let i=0;i<out.length;i++){
    state^=state<<13;state^=state>>>17;state^=state<<5;
    const n=(state>>>0)/2147483648-1,t=i/rate;
    low+=(.24*24000/rate)*(n-low);
    high+=(.047*24000/rate)*(n-high);
    grain+=.24*(low-grain);
    const strike=(from:number,width:number)=>{
      const u=(t-from)/width;
      return u>0&&u<1?Math.sin(Math.PI*u)**1.8:0;
    };
    const shape=.72*strike(.005,.098)+.53*strike(.043,.144)+.26*strike(.124,.112);
    if(!shape)continue;
    out[i]=Math.max(-.88,Math.min(.88,((low-high)*.77+(n-low)*.2+grain*.25)*shape));
  }
  return out;
}
export function epubRustle(input:HTMLInputElement,motion:MediaQueryList){
  let enabled=true;
  try{enabled=localStorage.getItem(preference)!=='muted';}catch{}
  input.checked=enabled;
  let ctx:AudioContext|undefined,source:{play:AudioBufferSourceNode;gain:GainNode}|undefined,last=-Infinity,index=0;
  let buffers:AudioBuffer[]=[];
  const usable=()=>enabled&&!motion.matches&&!document.hidden;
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
    if(!enabled)stop();
    try{localStorage.setItem(preference,enabled?'on':'muted');}catch{}
  };
  motion.addEventListener('change',()=>{if(motion.matches)stop();});
  // Only unlock in the currently active input. Audio is not played here.
  function prime(){
    if(!usable()||navigator.userActivation?.isActive===false)return;
    try{
      const Ctor=window.AudioContext??(window as AudioWindow).webkitAudioContext;
      if(!Ctor)return;
      ctx??=new Ctor();
      if(ctx.state!=='running'&&ctx.state!=='closed')void ctx.resume().catch(()=>{});
    }catch{}
  }
  function commit(){
    const output=ctx;
    if(!output||!usable()||output.state!=='running'||output.currentTime-last<.095)return;
    try{
      stop();
      if(!buffers.length)buffers=[314159,4357].map(seed=>{
        const data=makeRustlePCM(24000,seed),buffer=output.createBuffer(1,data.length,24000);
        buffer.getChannelData(0).set(data);return buffer;
      });
      const play=output.createBufferSource(),gain=output.createGain();
      play.buffer=buffers[index++%buffers.length];
      gain.gain.value=rustleGain;
      play.connect(gain);gain.connect(output.destination);
      play.onended=()=>{
        play.disconnect();gain.disconnect();
        if(source?.play===play)source=undefined;
      };
      source={play,gain};last=output.currentTime;play.start();
    }catch{stop();}
  }
  return {prime,stop,commit};
}

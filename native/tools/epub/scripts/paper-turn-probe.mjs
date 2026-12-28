// Synthetic Windows host proof only. No book text, CFI, coordinates, remote
// data, or per-frame bridge traffic. One start/end event per genuine effect.
export function createPaperTurnProbe(emit){
  let active=null,frame=0;
  function cancel(){
    cancelAnimationFrame(frame);frame=0;active=null;
  }
  function start(root){
    cancel();
    const engine=root?.dataset?.engine,stage=root?.querySelector('.st-page-turn-ready');
    if(!stage||!['stpageflip','luma-lite-paper'].includes(engine))return;
    const job={root,stage,engine,start:performance.now(),times:[],last:''};
    active=job;
    emit('fixturePaperTurnStart',{engine,startedAtMs:Date.now()});
    function tick(now){
      if(active!==job||!root.isConnected||!stage.isConnected)return;
      const sheet=stage.querySelector('.luma-lite-sheet'),flap=stage.querySelector('.luma-lite-outer');
      const signature=sheet&&flap
        ?getComputedStyle(sheet).transform+'|'+getComputedStyle(flap).transform
        :[...stage.querySelectorAll('.st-page-turn-leaf:not(.--simple)')]
          .map(el=>getComputedStyle(el).transform+'|'+getComputedStyle(el).clipPath).join(';');
      if(signature&&signature!==job.last&&job.times.length<240){
        job.last=signature;job.times.push(now);
      }
      if(active===job&&now-job.start<2400)frame=requestAnimationFrame(tick);
    }
    frame=requestAnimationFrame(tick);
  }
  function end(root,completedAnimation){
    const job=active;
    if(!job||job.root!==root)return;
    const elapsedMs=performance.now()-job.start;
    const gaps=job.times.slice(1).map((time,i)=>time-job.times[i]).sort((a,b)=>a-b);
    const nth=q=>gaps.length?gaps[Math.max(0,Math.ceil(gaps.length*q)-1)]:0;
    const round=n=>Math.round(n*10)/10;
    cancel();
    emit('fixturePaperTurnEnd',{
      engine:job.engine,elapsedMs:round(elapsedMs),movingFrames:job.times.length,
      medianGapMs:round(nth(.5)),p95GapMs:round(nth(.95)),maxGapMs:round(nth(1)),
      completedAnimation:completedAnimation===true&&job.times.length>=2,
    });
  }
  return {start,end,cancel};
}

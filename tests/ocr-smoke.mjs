import {buildSync} from 'esbuild';
import {unzipSync,strFromU8} from 'fflate';
import {inflateSync} from 'node:zlib';
import {createCanvas} from '@napi-rs/canvas';
import {createWorker} from 'tesseract.js';
import {scanProse,fromTsv} from '../src/scan-prose.mjs';
import assert from 'node:assert/strict';
// Synthetic five-line scan with an English paragraph. No local font dependency.
const gray=inflateSync(Buffer.from('eJztnYuSozgMRfn/n2artjugx5VsCMmkwzlVOx3AliVZFwjZwusKAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAt2JZ9k+L3blvnTc5amP//SiOu7S4LssRA2+I//QQhzu2HT5wpj+BSzW4BJOjYb9Lg4vbeuVghzkTz7mOaPA4W1pMEf3/AQ0e7GH6LJ+mwRUNfjBWeI/Pb9Ng/vwhfJ0GD4MG34gRHhp8cOrezdzLHzLwgfGjwbdikp01GL/khLvVJVj6afHzX9HTjbr/u7f43dotPnr87PZfWsPoqzNRu54uWvGrXCqW1voaNOg/uxDS0PHrQCx913rvXl12t+zlpBZTKm9UH1M5NZdHcx9D62bjHthZtwWwbDzaLa5G3EHTIh9cctOowWzaevCz/2e3Pw2Esa103dQ3ruum6uzSxV5oMKRQ50W0lVGaPI0mJnoZEh0dWBOP3XNzOU6vLTIf2zK0//3k9Pgzrf+jD262Vn9wFQZWZ6Y2HXb/nt3t2VMFIQzmg8tEG5kiZcC02bWWzArr4YoW2+Qo94GtA9paMNtNqa54b0bNRW467OA0qH1JUd+C3+jXPGHuuDt7hYObqXV1+S/LqdCgNq3NhCuEb+oNNnZmwho4sm+ZClLWi6Fl2IUGw9/WTM6BH6OYQx+0HksmP+a+TEDhfjp0I9wkreWEheatBrPl2FbMSTQt2+bNcCyr7pAGhauV9as0KAz1UR6bmEaDcnzlxkCDtZNDDSb3hSs3wAa/pNuofW7tt4eqfsY9Xb9WB3vTeQ2q6ipdX/3BsQaj9SKLSw5FaFCfm57XYDTqNNg3Ld0YzaXZmsi9/zc0uKcKP1iDtl/UYApBmBi6PhXWsMz9ofCP6Flo0GWpifLTNBieEI1z71zyFpPtm7As22Q3Gkxd/IefrXFP16/XoDp7BieTF1KDtetTYb1Hg/E8UEf5LzUoWm7OD06ohQa1rWKcryX8Ol+c0GKX8OFna9zT9ZsrjZdqUNs5qcE9f4XMpFuPK4a3+qc0uG4RzGow2hem7oT7aSvNdCiRdv76edMlW7UPI0YNxghsp9bX7uBAg+Mb1i2VaqyQ2sHQdZQfoMG6y1Tu7Q+oW28V6n0I/1vH49NqP3hpVBocV544pE3Hp+yme7pZGfg6X/qNr1V48dhhDVYZLaM8aqYMXQUbBpvo0p/UCl/X6OeES1+NmexGg/7PGlq5pk1P0bI3nb5oiOo0bcWIrX1fa3O/0avYfZtk1nVwm4s/U9jL/6QG+4kpNTj5G/24Swin6WDOFybK3OB+96Iu5GISV/XUTmhwWQY93aG9CqXp371Jg+I0GUz4EVvXfVv12G8q9kqD6pmhPxizsKzKfqnBkXO1BqvEb8eG2RI5my2bJfZWWzdiSoPr6lIVDxpLumcc0v8bv/3ZbjMaDOfWfKqu4wpz7kOYMWA35Jkkuh0O2mptcltpcOBco8E4foy4rIKQnL4yJlIX5vx+CvyDDCbpSybxXVFs8nnTePAFjDT2HRp8dRT5qvja8eCLGN6sfIUGX35LFm+bvyFp8BYmvi98gQbf8a1IP38CGDFRM19QVe9RBgoEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAgM9DvnByHb5TQr7VdGa0pzw7xIte9PCU2fnO8U28F5qe78a7Mt6AfCfJWIPLcgcN6v6fp0H5lt9LPEKDb0AmeUaDQyMHxivbPlcCd9GgftP2JR6hwTfwwRq0i7qd4m9rcL7fcxo8PSxcxGdr8N/U+27gerNo8Nswq3/EbfsqdLuiUegfViqx6ov5j8vreDfS0it6a/dkt9TElvytuvZLv3gHxMJDqzCkV3Byb5nPebd+qq+0g1TpFVb0oM7jZTwLnZ+5c1o0RvV1ft6VVNLrNin7rk1nqaoOaNCvkJU06HY1C2JtBkRDEVquIe9DGKLfXFO/1tciW8p3dS7ckhJvGYa+OV3rWNLMjEyvwWZMcei8LIvarGzcGp1UW+c2j7ZLNGA3hQa90axPYSz5ET3sb6KqE4HyuxsxH6zjiqkKDmmz9l/TcQntfQSFb8pknWGXqWw6D99psKkd9wcNBsTcJz35qk3aWlWfql2oltXtzPcveXzXopvGVuxpjJAOtRXzEeMS5ruxlQdOBdnXbEWHURsZzKESdGj6aBEnQ4+zSCeyjXvzyMOezj0pqt5PajD21oWcCmuR7uhKioH5wlr9VmGiU6T0vL0GRw02Zrd9Yw3Wror7xj6W4K02nefRlcvEeUtVlLdxb3JClsXdzJtTWvhqsfd/kQa94Kx32556CkcVrIMJ44vA44jShbEGU0J+//k5mNtXVoJvpq3W4MQcStPBaKnBtRJd2ESDO485t3P/ZzSYH3us/kjhrQhGqmxGg9KjIxrct+1/pzTofBEanJvDJzWo713iJhrcaeZ+byB2h8Pv1GB8TFBcicoS0hczVx6P3U0+0ljJzls02Pky0dzanG67mL8nNChs3BxzQvobGlQuqlLMQ1s3F9n6nAY3C4NnMnWQq7sXeUaD1hl1bdPtp03ncjmnwWDj5jQadJtLWxMv0WD1TGZCF+4ys+Td5Yi5UbUZBxQPi5ogc9v9eYyShLai26iz1YSuy5NEMD3W4OB8gwYD9jbqscf+TdN26vtg7K01OPvbRHHZERbD54EG5VP56vG+SJbQVdVUtA3zUOnFD1gPr2PRNtWARXKNn7XlOKGpsoKNuxN+FjKVGJOr8uY7uz6qdvQvs6MfxbM7YSNOpfwSKM7IyY4YscpHzJ5I5VyU29FJDYrQ6+T0gwbH3ICFTkS5yM5NQrONu5MT4p/tmbIVjyFtCYXb2TTR8aFdOiYd0O7skyw8LS4doUl8nGgt/UbT5kMeTJtlmDGdOkJxzapT5QZQ+8pJXNSdtGo6rUFbD9EUGgyo4nL58rvTlLgutQZ9RUYNxvnwAwl3woPIYDObHwSzpDL8/7o2yIeKyz8YVReRkLLo21CDdXJcUD4WL1oRghqwbDrUoNC191KmBwAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABeQ3rD5YfydteeHvD1Hsv3ifYdus1xB3gJr9XgdfYOu/ZOCcn3Dr+6fsNbtvNx1aXbFMfQ4Dv4Vg2+9TL2LzRYvHTfNBjuQ4OfARq8wMA/0KB4vXxsccRGcQwNvgM0eIGB92uwWn3KNpkwMjqGBp8nrhMSVxRRGqxXHVGLfZTWt28ssakZzC0ZJL3Og8o2ydti6N8FaPRKMaFptwJLDDsuDbOMDDSxlonw3byNzqlqrZhmAZhH71FBDDIjcnA34npZcqWsRXUIbdxhufJWtG7bJzvOeDosfRisqJa89R92Y6s3pqN/HBLBh2uc0KBdn6lLptqp0i0LOEVeOxVmyQXqN5Nbw4IYZUaXxZ3waTFFmf/sPdTBzk6x92FwzQbiYIVH0ryMbN/reqihfworHV1Tm8IPeckp/XBXEW9AuVz9EfWbVKCcqpJizk4i3mCym5tHS99E988x3IKUDr/pG61Nm8eZ1TVqrW8G12ynGGxq0GjH7pVmQks9pDTqzxC9nUqDZVipqYpcZlTuG2vQZrOdyGiymZvwuSuL+14If1HpnJHFfqjp8owG405huBhU9eiuMEURdUb1uSBIstdgM3K7Ic2Vcc9pcByZbtoUROttF/UNGWQ+tXx8WgxjDeqD2WoaLAyzHx5rUN9JK7cOaDDePnXnoxkNbpc1EWX+Ipm/PT2rwZiUFEqR/tkY4jObuv8tEd/HL9RgbX03GHbp2Wq++ZeTqKt1qW6e8uUsxj6drys1GB9flnlIjopNqUH3TOQ1GhR5R4O/+Do+o8Fgzn3orO99wq76jFm4XdmNErX7zaD9NSAFOJWvsxpcC9pYip7j56J2Yn1SilDSCIdjEE6gwSYdV2iwtr73yVYL94phtN12aqWQ5HbSdR3RCzX4GDpfXOoYYzp6DfqkvEKDlRN312ChmfnaXrourfXdoPIkbPjTQTvo9rmdWtuxcvNHg7lbFZHZelKDQ5cnOyyhd69Ba3PmbFw0nT33ocEfepXIs2z5+8VSbg002BxMe/08q0Gzm7kSJzUYf3JMQ02Fe0SDIuHds+pB+Rrv9c/jylMVma6EUdGIvCtraPAxF7qK7J+9i01d92t8b331W12pxmG8XT9oMqv3ZqeFB5UGl+hOMNAclEEPEu6tygB0+S4pCdV07X/URGrHKg3qoimb3F2D4Vl3TMfjSCiJ7sGceyjWWzc9sp3Y0h3eNtx2ul43e8PJQT21y57GgIK1bMhmz8fWJzwmocy3dydXcXQwpkokIE79wLEnYuA6+IsTSE7H70HXQdVTvHbY+ait2zHEVSfqIV+h7KQqu4sczSk72e40uHXfy0ffJTgH/Fh2Sya8GrMIwBgSVZzk4FOlrpSyYeVYFYMMQjqBBl/El+TzO6KAO/Fl57TviAJuRfnF5E9SPeoA+GDkF/K/yZeEAffja0r3W+IAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAPhDlG/l7fddN+L8GPFFm/PWr2dimHlPxi15L8c38681eOBNbrfU4IEX3SHUP8qf1WDxAt8/qcHhMTT4zbx/4q7S4BON/hBo8PtBg58NGvxs8sof23ZeViT0dGuE2KWH1nVbqdMtI7LExWLkQi12uGA6LTKyvVO4sp5Ml14J63mxlOrv3sW4O1i8ZSInKpU6bVsG0ktRH/mRqdRNmyi6LTiJLT5TGHmdqliOdq0s1+JROGKfXDQtXdWcab3M2hI71G1jtJVXyXoeSp+wfKetLuX7xkNso5yoVMY1yYxr0ZY1GGepntUmirEFOIHSoN+nbvVSEab2xb4ljhXPpfqg/JNDyNazwJ1154ByWYVtBCeStTwuXG5AmbZhTmTURdpytrZj65oP6nVBrNeqErL/3L4+jygrcbdUaDDc4ITz+9S+okx9+WkDoYuskOS3bSvH6MYSCgnjpF5jDTY5OZi2FMnvlm/f50dkouijB4MTPLLrK2pdc+bTkW3jKQ3qSVT6KHrIwmlrzNkbFZxKyHMarDtIa9OBHdDg3mJeg6EP2ruMRz4bDeZsu33ThbM3FN2UW3UR5Kaprf7umO3lwi3D/j3y6L76cfzFQY0v0tbmRDjYiac6R/XpaTVoW6VQUeFFPMppLyuTfLMRe9nj1tSUBpuKEc8tTmiwr7EZDVbPdNx/BzXoUjmRk4/WoEwQnCGXlX3SuDXKyS6E8qQG/dhPaLAMNtqrNKjCVhqUA9SlGdL2zzTY5UdHIfogwmsw96Hb+W07YpvJKbheg7nfuetgEWuy12gwh21uGE5qMKTtb2uwqAs4iNDgfsS3U32v1aC0NaqxtsikwlsNdmGb5zFq1JGxevSDqXxeg11+dBR9H3gCe3v/u2M7YjOvpHKFBuXP4Lrg2vPzEQ3WV6LhWClZRS+ZtZy2NiedBuVvEyrmUSpbDTZD6wTBKWI5pd+s3V5/6AkNbv+qMo3fSO145W/0wnqWUIrM9BODpLGi1/KX/aK7S+VETnQqRdrOaHAulXVKtAU4hTili+eiuRaffCZjxhGGpQa3R3FKF5V15bYttb2Ft67622SpVFS767S1OVGpjLNjjpUaXJa59KRUhlbNFkp8iqJ+wnSJXr42jmswVkceO1fV70ERgLSeFGRP3FGD0boOOzjk2xW7U3RzOZEalGnrNLhKDeppjRqMUfg+ReDw52D6MhM5IW3wLJxCMxM5URdigFPwTSIzkZP45R3gPPqhx72ZyAlpgwuhlDITOSFtAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAPDRuPeTvOs9CXKcz3lJw3OenO/9xLj5fakvHxKuIby3eWpGLpi2+Grfq+xexFlPzgrh2XHPDH026Z8zS19CXmZiqtMF44qtz5nd5zS4/jsNHhgaDX4G9nXl8+dRNHh1vwv6n9USGvzHuOUDVjT4AA1eOBC0iGU/1EIfoUlYoGdX78/6IrHTkgzmhUU2g9WyItuu+JppZd0t3JJLJnz/HbiXPQmrnZjlh9KaLXldlKXwTS/lEpaDG3Z1c1Gm5WjSRYw6D6xhcBy1NlGz4JXZpTT4W4Hegt4qNDgaO1kvuvjNFPO+t4pXnXaUW65/0mBoGf4O0rJntFh2TG3KoZ9PuhvBfgh5QIMniOn2c7l/S+xuHfcpUX3in9bgUhvYHewGaYauxjoYr+y/iCZLdFUlrxs3ZrTts+ihL0m6DCT106caGBNOe0lIj92+z5oPpp83vIVwazZlcBVtD1iXBlIbG692L9y4rr6/iEAm5Hha8t7fxo0H81EdSLpssu9UYyDBQ4RbkdV8sNp0Pdy+YvZ0sSl70mA/trRQVKcuiHn3qvGXFOx5DeqhYj3Pxnxx0lW/0BINPk34PmEyW3xRWePs1Rq0Fg6VQze2LNdUj8rAGtr4eLVxuRF6JKOD69U4LeZKozMRVHMsqmNJT4qs8pAOwzyv0WCwcEE5hD5rab0w4HpcqMEkgU6DU2mpNai6vlKDqx+8y0PchAPoMi6a2j8DDaqec+Wgx/Z9XClOOm8j/WcanEiLz28RwdUalDlzKkSDl5LvMa7XoJr3yzTYFVt1C9p4/c7r4DgthQaXIk2v1eA+8ECD/39EgvNMa3A4e4UGnymHXhDLktoUVZ+jPOZeGHLbeEKDh8Zto2wcuC7pIuRWg62UwbOEVPaF45ue0eAZg/qZjC8Z+YD8uAa1e5UGy/6HNTgxro3S5UXZjRp8MumyiXbqdw8aPMB+k1/Uhv2zumP6p9tUT/FPa3BmbDHoEveqoV3/wusTv9GH/qlhYXoiLcbAdMxno2qbep/72c/jwIjwHCwqqXywuB/sr4PRRPnYTam3eagZmoRtObQKuIpXDiqM5moP/+tmNH0gLfuGjDls198Hr0u67VfkwWoQLc7iUp6UJO8s/HQMNLiGOTV9gsFRz8cxuzNV0rL0BrpHqZV7IQtmQ1R7k5DOtzxuOBokma6TjQbj0K7bRNJ9/Iu3mnzVd9bwNUzNK5MveVNayP6X002wPivfnnenhex/Ob0G85cTeHdayP63086wfqJye96ZFrL//QxmGAVK3pcW0g8AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABwLf8BVmAP/Q==','base64'));
const c=createCanvas(900,360),ctx=c.getContext('2d');
const pixels=ctx.createImageData(900,360);
for(let i=0;i<gray.length;i++){
  pixels.data.set([gray[i],gray[i],gray[i],255],4*i);
}
ctx.putImageData(pixels,0,0);
const worker=await createWorker('eng',1,{langPath:'public/ocr-v1',cacheMethod:'none'});
try{
  const {data}=await worker.recognize(c.toBuffer('image/png'),{},{text:true,blocks:true});
  const png=c.toBuffer('image/png');
  const fast=async engine=>scanProse(fromTsv((await engine.recognize(png,{}, {tsv:true,text:false})).data),c);
  const blocks=await fast(worker);
  assert.deepEqual(blocks,scanProse(data,c));
  if(process.env.BENCHMARK_OCR==='1'){
    const extra=await createWorker('eng',1,{langPath:'public/ocr-v1',cacheMethod:'none'});
    try{
      await fast(extra);
      const t0=performance.now();
      for(let i=0;i<8;i++)await worker.recognize(png,{},{text:true,blocks:true});
      const t1=performance.now();
      for(let i=0;i<4;i++){
        const result=await Promise.all([fast(worker),fast(extra)]);
        for(const page of result)assert.deepEqual(page,blocks);
      }
      console.log('OCR benchmark 8 pages in ms, sequential vs two workers',Math.round(t1-t0),Math.round(performance.now()-t1));
    }finally{await extra.terminate();}
  }
  console.log('OCR test',data.confidence,data.blocks?.length,blocks?.length,data.text?.slice(0,55));
  assert.match(blocks?.map(b=>b.text).join(' ')??'',/library opened on Monday morning/);
  // Exercise the same scan message and EPUB packaging code as the browser.
  const compiled=buildSync({entryPoints:['src/epub-pack.worker.ts'],bundle:true,write:false,platform:'browser',format:'iife'});
  let result;
  const port={postMessage(value){result=value;}};
  new Function('self',compiled.outputFiles[0].text)(port);
  port.onmessage({data:{type:'scan',n:1,blocks}});
  assert.equal(result,'ok');
  port.onmessage({data:{type:'finish',meta:{id:'fixture',title:'Scan test'}}});
  const files=unzipSync(result);
  const chapter=strFromU8(files['EPUB/p1.xhtml']);
  assert.match(chapter,/<p[^>]*>When the library opened on Monday morning/);
  assert.doesNotMatch(chapter,/<img/);
  console.log('OCR text chapter verified');
  assert.equal(scanProse({...data,confidence:30},c),null);
  ctx.fillStyle='black';ctx.fillRect(50,290,400,50);
  assert.equal(scanProse(data,c),null);
}finally{await worker.terminate();}

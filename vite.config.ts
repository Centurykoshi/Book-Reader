import { defineConfig,loadEnv,type Connect } from 'vite';
function installApi(server:{middlewares:Connect.Server,config:{mode:string}}){
  const env=loadEnv(server.config.mode,process.cwd(),'')
  for(const k of ['DATABASE_URL','BETTER_AUTH_URL','BETTER_AUTH_SECRET','GOOGLE_CLIENT_ID','GOOGLE_CLIENT_SECRET'])
    if(env[k])process.env[k]=env[k]
  server.middlewares.use((req,res,next)=>{
    if(!req.url?.startsWith('/api/'))return next()
    const path=req.url.split('?')[0];
    const route=path==='/api/shelf'?import('./server/shelf-entry'):
      path==='/api/vocabulary'?import('./server/vocabulary-entry'):
      path==='/api/appearance'?import('./server/appearance-entry'):
      req.url.startsWith('/api/auth/')?import('./server/entry'):import('./server/books')
    void route.then(m=>m.default(req,res)).catch((err)=>{
      console.error('Luma service error',err.name,err.code)
      res.statusCode=500;res.end()
    })
  })
}
import { readFileSync } from 'node:fs';
const codecs=['jbig2_nowasm_fallback.js','openjpeg_nowasm_fallback.js'];
const codecSource=(file:string)=>readFileSync(new URL('./node_modules/pdfjs-dist/wasm/'+file,import.meta.url));
export default defineConfig({
  plugins: [{name:'luma-api',configureServer:installApi,configurePreviewServer:installApi},{
    name:'bundled-pdf-image-decoders',
    generateBundle(){
      for(const file of codecs)this.emitFile({type:'asset',fileName:'pdf-codecs/'+file,source:codecSource(file)});
    },
    configureServer(server){
      server.middlewares.use('/pdf-codecs',(req,res,next)=>{
        const file=req.url?.split('?')[0]?.slice(1);
        if(!file||!codecs.includes(file)){next();return;}
        res.setHeader('Content-Type','text/javascript; charset=utf-8');
        res.end(codecSource(file));
      });
    }
  },{
    name:'book-reader-stpageflip-lifecycle',
    enforce:'pre',
    transform(code,id){
      if(!id.split('?')[0].endsWith('/page-flip/dist/js/page-flip.module.js'))return;
      // The pinned 2.0.7 build renders indefinitely after destroy(). These
      // guarded replacements cancel its loop and timer, and remove the
      // resize listener even with mouse input disabled.
      const replacements=[
        ['start(){this.update();const t=e=>{this.render(e),requestAnimationFrame(t)};requestAnimationFrame(t)}',
          'start(){this.update();const t=e=>{this.render(e);this.lumaFrame!==void 0&&(this.lumaFrame=requestAnimationFrame(t))};this.lumaFrame=requestAnimationFrame(t)}stop(){cancelAnimationFrame(this.lumaFrame);this.lumaFrame=void 0;this.animation=null}'],
        ['destroy(){this.ui.destroy(),this.block.remove()}',
          'destroy(){clearTimeout(this.lumaInit);this.render?.stop();this.ui?.destroy();this.block.remove()}'],
        ['destroy(){this.app.getSettings().useMouseEvents&&this.removeHandlers(),this.distElement.remove(),this.wrapper.remove()}',
          'destroy(){this.removeHandlers(),this.distElement.remove(),this.wrapper.remove()}'],
        ['setTimeout(()=>{this.ui.update(),this.trigger("init"',
          'this.lumaInit=setTimeout(()=>{this.ui.update(),this.trigger("init"']
      ];
      for(const [from,to] of replacements){
        if(!code.includes(from))throw Error('Unrecognized page-flip 2.0.7 lifecycle');
        code=code.replaceAll(from,to);
      }
      return code;
    }
  },{
    name: 'book-reader-sandbox',
    enforce: 'pre',
    transform(code, id) {
      if (id.endsWith('/foliate-js/view.js'))
        return code.replace("const { makePDF } = await import('./pdf.js')", "throw new UnsupportedTypeError('PDF is handled by Book Reader')").replace('book = await makePDF(file)', '');
      if (/foliate-js\/(paginator|fixed-layout)\.js/.test(id)){
        let patched=code.replaceAll('allow-same-origin allow-scripts', 'allow-same-origin');
        // For EPUB only, let the shell handle one directional swipe. Disable
        // Foliate's separate drag/snap path, without suppressing DOM events.
        if(id.endsWith('/paginator.js'))for(const method of ['#onTouchStart(e) {','#onTouchMove(e) {','#onTouchEnd() {']){
          if(!patched.includes(method))throw new Error('Unrecognized pinned Foliate touch handler: '+method);
          patched=patched.replace(method,method+"\n        if (this.hasAttribute('data-luma-epub-turn')) return");
        }
        return patched;
      }
    },
  }],
  build: { target: 'es2022' },
  optimizeDeps: { exclude: ['foliate-js/view.js','page-flip'] },
});

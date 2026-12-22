import { defineConfig,loadEnv,type Connect } from 'vite';
function installApi(server:{middlewares:Connect.Server,config:{mode:string}}){
  const env=loadEnv(server.config.mode,process.cwd(),'')
  for(const k of ['DATABASE_URL','BETTER_AUTH_URL','BETTER_AUTH_SECRET','GOOGLE_CLIENT_ID','GOOGLE_CLIENT_SECRET'])
    if(env[k])process.env[k]=env[k]
  server.middlewares.use((req,res,next)=>{
    if(!req.url?.startsWith('/api/'))return next()
    const route=req.url.startsWith('/api/auth/')?import('./server/entry'):import('./server/books')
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
  optimizeDeps: { exclude: ['foliate-js/view.js'] },
});


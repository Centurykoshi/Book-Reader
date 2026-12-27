"""Explicitly enabled overlay; never modifies a running app or existing user files."""
import sys
from pathlib import Path
import xml.etree.ElementTree as ET
A='{http://schemas.android.com/apk/res/android}'
ET.register_namespace('android',A[1:-1])
ET.register_namespace('tools','http://schemas.android.com/tools')
def render_activity(text:str)->str:
    close_anchor='    override fun onDestroy() {'
    initial='        super.configureFlutterEngine(engine)'
    class_anchor='class MainActivity : FlutterActivity() {'
    if text.count(initial)!=1 or text.count(close_anchor)!=1 or text.count(class_anchor)!=1 or 'private var nativeAuth:' in text:
        raise ValueError('Unexpected existing activity')
    text=text.replace(class_anchor,class_anchor+'\n    private var nativeAuth: NativeAuthBridge? = null\n    override fun onNewIntent(intent: Intent) {\n        super.onNewIntent(intent)\n        nativeAuth?.onIntent(intent)\n    }')
    text=text.replace(initial, initial+'\n        nativeAuth = NativeAuthBridge(this, engine.dartExecutor.binaryMessenger).also { it.onIntent(intent) }')
    return text.replace(close_anchor,close_anchor+'\n        nativeAuth?.close(); nativeAuth = null')

def apply(root:Path):
    base=root.resolve()/'app/src/main'
    activity=base/'kotlin/com/centurykoshi/lumareader/MainActivity.kt'
    manifest=base/'AndroidManifest.xml'
    bridge=activity.parent/'NativeAuthBridge.kt'
    original=(Path(__file__).resolve().parents[1]/'templates/MainActivity.kt').read_text()
    intended=render_activity(original)
    current=activity.read_text()
    if current not in (original,intended):
        raise ValueError('Refusing to overwrite an unrecognized MainActivity')
    bridge_bytes=Path(__file__).with_name('NativeAuthBridge.kt').read_bytes()
    if bridge.exists() and bridge.read_bytes()!=bridge_bytes:
        raise ValueError('Refusing to overwrite an unrecognized NativeAuthBridge.kt')
    rootxml=ET.parse(manifest).getroot()
    application=rootxml.find('application')
    acts=[a for a in application.findall('activity') if (a.get(A+'name') or '').endswith('MainActivity')]
    if len(acts)!=1:raise ValueError('Unexpected MainActivity manifest')
    target=acts[0]
    if target.get(A+'launchMode')!='singleTop':raise ValueError('Unexpected MainActivity launch mode')
    # Disable Flutter's automatic deep-link navigation. Callback is decoded only
    # by the dedicated state/PKCE handler, not by the reader's route parser.
    settings=[x for x in target.findall('meta-data') if x.get(A+'name')=='flutter_deeplinking_enabled']
    if settings and (len(settings)!=1 or settings[0].get(A+'value')!='false'):
        raise ValueError('Conflicting native deep-link navigation policy')
    if not settings: ET.SubElement(target,'meta-data',{A+'name':'flutter_deeplinking_enabled',A+'value':'false'})
    filters=[f for f in target.findall('intent-filter') if any(d.get(A+'scheme')=='com.centurykoshi.lumareader' for d in f.findall('data'))]
    if filters:
        if (len(filters)!=1 or len(filters[0].findall('data'))!=1 or
            {x.get(A+'name') for x in filters[0].findall('action')}!={'android.intent.action.VIEW'} or
            {x.get(A+'name') for x in filters[0].findall('category')}!={'android.intent.category.DEFAULT','android.intent.category.BROWSABLE'}):
            raise ValueError('Conflicting native auth callback filter')
    else:
        filter=ET.SubElement(target,'intent-filter')
        ET.SubElement(filter,'action',{A+'name':'android.intent.action.VIEW'})
        for category in ['android.intent.category.DEFAULT','android.intent.category.BROWSABLE']:
            ET.SubElement(filter,'category',{A+'name':category})
        # Custom one-colon URI has no authority; validate exact path within app.
        ET.SubElement(filter,'data',{A+'scheme':'com.centurykoshi.lumareader'})
    if rootxml.find(f'uses-permission[@{A}name="android.permission.INTERNET"]') is None:
        rootxml.insert(0,ET.Element('uses-permission',{A+'name':'android.permission.INTERNET'}))
    for f in (activity,manifest,bridge):
        if f.is_symlink() or base.resolve() not in f.resolve().parents:raise ValueError('Unexpected file')
    ET.indent(rootxml,space='    ')
    activity.write_text(intended)
    bridge.write_bytes(bridge_bytes)
    manifest.write_bytes(ET.tostring(rootxml,encoding='utf-8',xml_declaration=True)+b'\n')
if __name__=='__main__':apply(Path(sys.argv[1]))

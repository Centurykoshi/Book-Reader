import test from 'node:test';
import assert from 'node:assert/strict';
import {appearanceProfile,appearanceFamily,availableFontFamilies} from '../src/appearance-model.ts';
const preset={id:'custom-1234567890',name:'Saved',base:'sepia',paper:'#202020',text:'#ffffff',font:'mono',size:24,spacing:1.85,measure:57};
const old={version:1,selected:preset.id,presets:[preset]};
test('legacy profile exact; new controls optional round trip',()=>{
 assert.deepEqual(appearanceProfile.parse(old),old);
 const ext={...preset,fontFamily:'Aptos Display',margin:12,letterSpacing:.04,wordSpacing:.12,paragraphSpacing:1.2,alignment:'justify'};
 const p={...old,presets:[ext]}; assert.deepEqual(appearanceProfile.parse(p),p);
 assert.match(appearanceFamily(ext),/^"Aptos Display",/);
 assert.equal(availableFontFamilies.length>=45,true);
 for(const v of ['Bad";color:red','a} body {','url(foo)','<script>'])assert.equal(appearanceProfile.safeParse({...old,presets:[{...preset,fontFamily:v}]}).success,false);
 assert.equal(appearanceProfile.safeParse({...old,presets:[{...preset,margin:500}]}).success,false);
});

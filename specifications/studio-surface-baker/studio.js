// UI state is local to this tab. The job timeline is illustrative.
const paths={
 cube:'M12 2 3 7v10l9 5 9-5V7z M3 7l9 5 9-5M12 12v10M7.5 4.5l9 5',
 folder:'M2 6a2 2 0 0 1 2-2h6l2 3h8a2 2 0 0 1 2 2v10H2z',
 image:'M3 3h18v18H3z M3 17l5-6 4 4 3-3 6 6M16 8a1 1 0 1 1-2 0 1 1 0 1 1 2 0',
 down:'M6 9l6 6 6-6',close:'M5 5l14 14M5 19 19 5',download:'M12 2v14m-5-5 5 5 5-5M4 16v5h16v-5',
 help:'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0 M9 9a3 3 0 1 1 4 2.8q-1 .5-1 2M12 17v.1',
 clock:'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0 M12 6v6l4 2',
 info:'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M12 11v5M12 7v.1',
 reset:'M4 10a8 8 0 1 1 1 7M4 4v6h6',eye:'M2 12Q12 -3 22 12 12 27 2 12 M15 12a3 3 0 1 1-6 0 3 3 0 1 1 6 0',
 expand:'M3 9V3h6m6 0h6v6m0 6v6h-6m-6 0H3v-6',focus:'M3 9V3h6m6 0h6v6m0 6v6h-6m-6 0H3v-6M16 12a4 4 0 1 1-8 0 4 4 0 1 1 8 0',
 split:'M2 4h20v16H2zM12 4v16',uv:'M3 3h18v18H3zM3 9h18M3 15h18M9 3v18M15 3v18',code:'M7 6l-6 6 6 6M17 6l6 6-6 6M14 4l-4 16',
 play:'M6 4v16l13-8z',compare:'M12 2v20M8 5H3v14h5M16 5h5v14h-5',rotate:'M14 6c11 1 12 12-2 12S-2 7 9 6m-4-3 4 3-4 4',
 mouse:'M5 9a7 7 0 0 1 14 0v6a7 7 0 0 1-14 0zM12 6v4',ok:'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M7 12l3 3 7-7',
 hidden:'M3 3l18 18M2 12q3-5 5-5M4 14q5 7 13 3M10 5q7-2 12 7l-2 3'
};
function icon(i){return '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="'+paths[i]+'"/></svg>'}
const all=s=>[...document.querySelectorAll(s)];
const select=(id,ix)=>[...$(id).children].forEach((el,k)=>el.classList.toggle('on',ix===k));
const options=arr=>arr.map(x=>'<option>'+x+'</option>').join('');
all('[data-i]').forEach(x=>x.insertAdjacentHTML('afterbegin',icon(x.dataset.i)));
function sphere(i){
 let col=matColors[i]||[[.92,.9,.86],[.6,.62,.65],[.93,.44,.255]][i-8];
 let rgb=f=>'rgb('+col.map(c=>Math.round(c*255*f)).join(',')+')';
 return '<i class="swatch" style="--light:'+rgb(1.25)+';--mid:'+rgb(.84)+';--dark:'+rgb(.29)+'"></i>';
}
$('shading').innerHTML=shades.map((x,i)=>'<button>'+sphere(i?i+7:7)+x+'</button>').join('');
$('slots').innerHTML=['Shell','Frame','Optics','Trim'].map((name,i)=>'<div class="r"><span>'+sphere(i)+'</span><label for="mat'+i+'">0'+i+'</label><select id="mat'+i+'" title="'+name+' · preview only">'+options(materialNames)+'</select><button title="Toggle '+name.toLowerCase()+' visibility">'+icon('eye')+'</button></div>').join('');
$('maps').innerHTML=modes.map((x,i)=>'<button class="tile"><img id="thumb'+i+'" alt=""><span>'+x+'</span></button>').join('');
const channels=Array.from({length:8},(_,i)=>'UV'+i+'  ·  '+(i===0?'Base':i===1?'Atlas':'Empty'));
for(let id of ['channel','bigChannel','target','copy']){
 $(id).innerHTML=options(channels);
 if(id!=='target')for(let j=2;j<8;j++)$(id).options[j].disabled=true;
 $(id).selectedIndex=id==='copy'?0:1;
}
$('bigLayer').innerHTML=$('uvLayer').innerHTML;
$('size').innerHTML=options([64,128,256,512,1024,2048,4096].map(t=>t+' × '+t));$('size').selectedIndex=4;
function setChannel(i,layer=view.layer){
 view.channel=i;view.layer=i?layer:Math.min(2,layer);
 for(let id of ['channel','bigChannel'])$(id).selectedIndex=i;
 for(let id of ['uvLayer','bigLayer']){
  $(id).selectedIndex=view.layer;
  for(let k=3;k<6;k++)$(id).options[k].disabled=i===0;
 }
 $('charts').textContent='768 islands';
 $('coverage').textContent=i?'55.6% coverage':'Base UVs';
 drawUV();schedule();
}
function layout(i){
 view.layout=i;select('views',i);
 $('model').hidden=i===2;$('largeUV').hidden=i===0;
 $('expandUV').classList.toggle('on',i>0);$('compare').disabled=i===2;
 schedule();drawUV()
}
function styleView(shade=view.shade,map=view.map){
 view.shade=shade;view.map=map;select('shading',shade);select('maps',map);
 $('mode').textContent=$('normals').selectedIndex===3?'Normals':map?modes[map]:shades[shade];
 $('normalTools').hidden=![1,2].includes($('normals').selectedIndex);
 schedule();
}
function showMap(i){
 $('normals').selectedIndex=0;
 if(i>0&&i<4)setChannel(1,i+2);
 else setChannel(view.channel,i===4?2:0);
 styleView(view.shade,i);
}
function chooseMaterial(i,m){
 view.materials[i]=m;$('mat'+i).selectedIndex=m;
 $('mat'+i).parentElement.firstElementChild.innerHTML=sphere(m)
}
all('#slots select').forEach((x,i)=>{
 chooseMaterial(i,i);
 x.onchange=()=>{chooseMaterial(i,x.selectedIndex);$('normals').selectedIndex=0;styleView(0,0)};
 const btn=x.nextElementSibling;
 btn.onclick=()=>{view.hide[i]=1-view.hide[i];btn.innerHTML=icon(view.hide[i]?'hidden':'eye');btn.parentElement.classList.toggle('off',!!view.hide[i]);schedule()};
});
all('#shading button').forEach((x,i)=>x.onclick=()=>{$('normals').selectedIndex=0;styleView(i,0)});
all('#maps button').forEach((x,i)=>x.onclick=()=>showMap(i));
all('#views button').forEach((x,i)=>x.onclick=()=>layout(i));
for(let id of ['channel','bigChannel'])$(id).onchange=e=>setChannel(e.target.selectedIndex);
for(let id of ['bigLayer','uvLayer'])$(id).onchange=e=>setChannel(view.channel,e.target.selectedIndex);
for(let id of ['wire','floor','length','projection','normals'])$(id).oninput=()=>styleView();
$('compare').onclick=()=>{
 view.compare=!view.compare;$('compare').classList.toggle('on',view.compare);
 document.querySelector('.compareline').hidden=!view.compare;schedule()
};
$('frame').onclick=frameAll;
$('fitUV').onclick=()=>{view.uvPan=[0,0];view.uvZoom=1;drawUV()};
$('rotate').onclick=()=>{
 view.spin=!view.spin;$('rotate').classList.toggle('on',view.spin);
 let time=performance.now();
 function spin(t){if(!view.spin)return;view.yaw+=(t-time)*.0004;time=t;schedule();requestAnimationFrame(spin)}
 if(view.spin)requestAnimationFrame(spin);
};
$('expandUV').onclick=$('uvSmall').onclick=()=>layout(view.layout?0:1);
$('full').onclick=()=>document.body.classList.toggle('focus');
$('scout').onclick=()=>{layout(0);frameAll();showMap(0)};
$('mapfile').onclick=()=>{setChannel(1,3);layout(1);showMap(1)};
$('restore').onclick=()=>{
 for(let i=0;i<4;i++){chooseMaterial(i,i);if(view.hide[i])$('mat'+i).nextElementSibling.click()}
 if(view.compare)$('compare').click();if(view.spin)$('rotate').click();
 $('wire').checked=false;$('floor').checked=true;$('projection').selectedIndex=$('normals').selectedIndex=0;
 frameAll();styleView(3,0);setChannel(1,0);layout(0)
};
setChannel(1);styleView();
loadAsset().catch(e=>{console.error(e);$('loading').textContent=e.message});
let op=2,cmd='',problem='',job=null,timer=0,notifyTimer=0;
const val=id=>$(id).value.trim(),ix=id=>$(id).selectedIndex,checked=id=>$(id).checked;
const display=(sel,show)=>all(sel).forEach(el=>el.hidden=!show);
const defaults=all('#right input,#right select').map(x=>[x,x.value,x.checked]);
const modeNames=['UV only','UV + Bake','Bake only'];
function message(s){
 clearTimeout(notifyTimer);$('notice').textContent=s;$('notice').hidden=false;
 notifyTimer=setTimeout(()=>$('notice').hidden=true,3600)
}
function log(s){
 const x=document.createElement('div');x.textContent=new Date().toLocaleTimeString('en-GB')+'   '+s;
 $('log').prepend(x)
}
function operation(i){
 op=i;select('operation',op);
 $('target').selectedIndex=i===2?view.channel:2;
 $('replace').checked=false;refresh()
}
function restoreBake(){
 for(const [x,v,checked] of defaults){x.value=v;x.checked=checked}
 $('sceneSettings').open=false;
 for(const id of ['unwrapping','resolution'])$(id).hidden=false;
 all('#right details:not(#sceneSettings)').forEach(d=>d.open=true);
 op=2;select('operation',op);$('target').selectedIndex=1;refresh()
}
function refresh(){
 const write=op!==2,bake=op!==0,copy=write&&ix('method')===1,packed=bake&&ix('pack')===1;
 const ch=ix('target'),replace=write&&ch<2,generate=write&&!copy;
 const bind=checked('bind'),shader=ix('shader'),open=shader===1;
 display('.write',write);display('.baking',bake);display('.packed,#rgb',packed);
 display('#protect',replace);display('#copyrow',copy);display('#paddingrow',generate);
 display('#resolution',generate||bake);display('#skiprow',bake&&!generate);
 display('#sceneFields',bind);display('#pathLabel',shader===2);
 $('targetLabel').textContent=write?'Target channel':'Use existing';
 $('bindState').textContent=bind?$('shader').value:'Off';
 $('sampler').disabled=$('slot').disabled=open;
 if(open){$('sampler').value='uAmbientMap';$('slot').value='6'}
 $('rgb').hidden=!packed;
 $('format').textContent=bake?'PNG + .meta   ·   Linear '+(packed?'BC7':'BC4')+'   ·   Mipmaps':'Source geometry   ·   Preserves other UV channels';
 let uvIssue=write?(copy&&ix('copy')===ch?'Choose a different source channel':replace&&!checked('replace')?'UV'+ch+' already contains coordinates':''):ch>1?'UV'+ch+' is empty. Choose UV + Bake.':'';
 const uvOk=write?(copy?'Copy UV'+ix('copy')+' to UV'+ch:'Generate new atlas on UV'+ch):'UV'+ch+' available · geometry unchanged';
 $('uvStatus').classList.toggle('warn',!!uvIssue);
 $('uvStatus').innerHTML=icon(uvIssue?'info':'ok')+'<span>'+(uvIssue||uvOk)+'</span>';
 problem=uvIssue;
 const check=(test,why)=>{if(!test&&!problem)problem=why};
 const args=['surface_baker','assets/robots/Scout.geo','--uv',ch];
 const safe=(s,ext)=>s.toLowerCase().endsWith(ext)&&!s.includes('..')&&!s.startsWith('/')&&/^[\w. /-]+$/.test(s);
 const q=s=>s.includes(' ')?'"'+s+'"':s;
 if(write){
  check(safe(val('geo'),'.geo')&&val('geo').toLowerCase()!=='scout.geo','Choose a new .geo file name');
  args.push('--output',q('assets/robots/'+val('geo')));
  if(copy)args.push('--copy-uv-from',ix('copy'));
  if(replace&&checked('replace'))args.push('--replace-uv');
  if(generate){
   check(+$('padding').value<parseInt(val('size'))/4,'Padding must be below a quarter of the size');
   args.push('--padding',val('padding'));
  }
 }
 if(!bake)args.push('--uv-only');
 if(!write)args.push('--bake-only');
 if(bake||generate)args.push('--size',parseInt(val('size')));
 if(bake){
  check(safe(val('texture'),'.png')&&val('texture').toLowerCase()!=='scout.ao.png','Choose a new PNG name');
  args.push('--texture',q('assets/robots/'+val('texture')),'--dilation',val('dilation'),'--samples',val('samples'),'--distance',val('distance'));
  if(packed)args.push('--surface','--curvature-radius',val('radius'),'--thickness-distance',val('thickness'));
  if(!generate&&checked('skip'))args.push('--skip-invalid-uv');
 }
 if(bind){
  check(safe(val('scene'),'.scn'),'Enter a relative .scn path');
  args.push('--asset-root','assets','--scene',q(val('scene')));
  if(shader){
   const path=open?'core/shader/openpbr.hps':val('shaderPath');
   check(safe(path,'.hps'),'Enter a relative .hps shader path');args.push('--shader',q(path));
   check(!bake||path!=='core/shader/openpbr.hps'||ch===1,'OpenPBR requires UV1 for the ambient map');
  }
  if(bake&&!open){
   check(/^[A-Za-z_]\w*$/.test(val('sampler')),'Invalid sampler name');
   if(val('sampler')!=='uAmbientMap'||val('slot')!=='')args.push('--sampler',val('sampler'));
   if(val('slot')!=='')args.push('--stage',val('slot'));
  }
  if(bake&&checked('replaceTex'))args.push('--replace-texture')
 }
 for(const input of all('#right input[type=number]')){
  if(input.closest('[hidden]')||input.disabled)continue;
  if((input.value===''&&input.id!=='slot')||input.validity.rangeOverflow||input.validity.rangeUnderflow||(['padding','samples','dilation','slot'].includes(input.id)&&!Number.isInteger(+input.value)))check(false,'Check the numeric settings');
 }
 cmd=args.join(' ');
 const busy=job&&job.running;
 $('validation').className=problem?'warn':'';
 $('validation').textContent=problem||(busy?'Running in background · '+job.label:'CPU  ·  Background task');
 $('bake').disabled=!!problem&&!busy;
 $('bake').innerHTML=icon(busy?'clock':'play')+(busy?'View task':['Generate UVs','Unwrap & bake','Bake maps'][op]);
 if(copy&&!busy)$('bake').innerHTML=icon('play')+(bake?'Copy UVs & bake':'Copy UVs');
 $('cmd').disabled=!!problem
}
all('#operation button').forEach((el,i)=>el.onclick=()=>operation(i));
$('right').addEventListener('input',e=>{
 if(e.target.id==='target')$('replace').checked=false;
 if(e.target.id==='shader'&&ix('shader')!==1){$('slot').value='';$('sampler').value='uAmbientMap'}
 refresh();
 if(e.target.id==='bind'||e.target.id==='shader')requestAnimationFrame(()=>$('sceneSettings').scrollIntoView({block:'nearest'}))
});
$('sceneSettings').ontoggle=()=>{if($('sceneSettings').open)$('sceneSettings').scrollIntoView({block:'nearest'})};
$('reset').onclick=restoreBake;
function shelf(i){
 select('shelfNav',i);['maps','queue','log'].forEach((x,j)=>$(x).hidden=i!==j)
}
all('#shelfNav button').forEach((el,i)=>el.onclick=()=>shelf(i));
$('tasks').onclick=$('taskState').onclick=()=>{document.body.classList.remove('focus');shelf(1)};
function review(){
 shelf(0);setChannel(1,job.op?3:0);layout(job.op?0:1);
 styleView(3,job.op?1:0);
 message('Preview uses the supplied UV1 reference bake. Run the CLI command to produce your own files.');
}
function drawJob(){
 const busy=job&&job.running;
 $('taskState').textContent=busy?'◷  1 background task':'No background tasks';
 $('taskState').classList.toggle('active',!!busy);$('count').textContent=busy?'(1)':'';
 if(!job){$('queue').textContent='No background tasks';return}
 const desc=job.cancelled?'Cancelled':busy?job.stage:'Ready for review';
 $('status').textContent='Scout.geo   ·   '+desc+'   ·   Simulation';
 $('queue').innerHTML='<div class="task">'+icon(busy?'clock':job.cancelled?'close':'ok')+'<b>Scout.geo</b>  '+job.label+'<span class="space"></span><small>SIMULATION</small><button id="jobCmd">CLI</button><button id="jobAction"></button></div><div class="task"><small>'+desc+'</small><span class="space"></span><small>CPU · '+job.elapsed.toFixed(1)+' s</small></div><div class="progress" style="width:calc(100% - 24px)"><span style="width:'+job.progress+'%"></span></div>';
 $('jobCmd').onclick=()=>showCommand(job.command);
 $('jobAction').textContent=busy?'Cancel':job.cancelled?'Dismiss':'Review maps';
 $('jobAction').onclick=()=>{if(busy)cancel();else if(job.cancelled){job=null;drawJob();shelf(0);$('status').textContent='Ready'}else review()}
}
function cancel(){
 clearInterval(timer);job.running=false;job.cancelled=true;
 log('Simulation cancelled. Original assets preserved.');drawJob();refresh()
}
function start(){
 if(problem||job?.running){if(job?.running)$('tasks').click();return}
 job={command:cmd,label:modeNames[op]+'  ·  UV'+ix('target'),op:op,running:true,elapsed:0,progress:0,stage:'Reading geometry'};
 const phases=['Reading geometry'];
 if(op!==2)phases.push(ix('method')?'Copying UVs':'Unwrapping charts');
 if(op!==0){phases.push('Tracing occlusion','Filtering texels');if(ix('pack'))phases.push('Baking curvature and thickness')}
 phases.push('Preparing preview');
 const startTime=performance.now();
 log('Simulation started · '+job.label);drawJob();refresh();$('tasks').click();
 timer=setInterval(()=>{
  job.elapsed=(performance.now()-startTime)/1000;
  job.progress=Math.min(100,job.elapsed/(phases.length*1.7)*100);
  job.stage=phases[Math.min(phases.length-1,Math.floor(job.elapsed/1.7))];
  if(job.progress>=100){
   clearInterval(timer);job.running=false;log('Simulation complete. Reference maps ready. No files written.');
   message('Simulation complete · Review the reference maps in Background tasks.');refresh()
  }
  // Update in place to keep the cancel button focusable during the operation.
  if(job.running){
   const labels=all('#queue .task:nth-child(2) small');
   labels[0].textContent=job.stage;labels[1].textContent='CPU · '+job.elapsed.toFixed(1)+' s';
   document.querySelector('#queue .progress span').style.width=job.progress+'%';
   $('status').textContent='Scout.geo  ·  '+job.stage+'  ·  Simulation'
  }else drawJob()
 },180)
}
$('bake').onclick=start;
function modal(title,text){
 $('dialogTitle').textContent=title;$('content').innerHTML=text;
 $('dialog').showModal()
}
$('close').onclick=()=>$('dialog').close();
$('dialog').addEventListener('click',e=>{if(e.target===$('dialog'))$('dialog').close()});
function showCommand(command){
 modal('Surface Baker · CLI','<p>Run from the project root. This prototype simulates background work and never writes to the project.</p><pre id="command"></pre><p>Use the sample file under <b>assets/robots/Scout.geo</b>. A command with <b>--scene</b> updates the scene in place.</p><button class="primary" id="copyCmd">Copy command</button>');
 $('command').textContent=command;
 $('copyCmd').onclick=async()=>{
  try{await navigator.clipboard.writeText(command);$('copyCmd').textContent='Copied'}
  catch{getSelection().selectAllChildren($('command'));$('copyCmd').textContent='Press Ctrl+C to copy'}
 }
}
$('cmd').onclick=()=>showCommand(cmd);
function download(name,data){
 const a=document.createElement('a');a.download=name;a.href=typeof data==='string'?data:URL.createObjectURL(new Blob([data]));a.click();
 if(typeof data!=='string')setTimeout(()=>URL.revokeObjectURL(a.href),1000)
}
$('download').onclick=()=>{if(fileBytes)download('Scout.geo',fileBytes)};
$('help').onclick=()=>modal('Geometry Viewer · Prototype','<p><b>Scout.geo</b> is an isolated mesh. Its shading and four material slots are temporary viewport settings.</p><p>Drag to orbit, hold Shift to pan, scroll to zoom. Press F to frame the model, Tab for a larger viewport and W for wireframe. Select a map to inspect it. Drag the divider in Compare.</p><p>The sample includes actual packed maps on UV1. The UV Inspector channel and the Surface Baker target are independent.</p><p><b>Bake maps</b> simulates a background task. Use CLI to copy a real command for the standalone tool. Download Scout.geo from Project to try it.</p>');
$('slotsHelp').onclick=()=>modal('Preview materials','<p>Geometry stores material indices. Choose a temporary material for each slot to inspect the mesh outside a scene. The eye hides that slot. Selecting a material switches back to Materials shading.</p><p>The preview never changes a scene. Scene binding is optional and keeps each original shader by default.</p>');
const click=id=>()=>$(id).click();
const menus={
 File:[['Download Scout.geo',click('download')],['Download reference PNG',()=>download('Scout.ao.png',scoutMap)]],
 Project:[['Frame Scout.geo',click('scout')],['Inspect Scout.ao.png',click('mapfile')]],
 Edit:[['Reset preview',click('restore')],['Reset bake settings',click('reset')]],
 View:[['3D',()=>layout(0)],['3D + UV',()=>layout(1)],['UV Inspector',()=>layout(2)],['Frame all    F',frameAll],['Focus viewport    Tab',click('full')]],
 Scene:[['Scene binding…',()=>{$('sceneSettings').open=true;$('sceneSettings').scrollIntoView({block:'nearest'})}],['Preview materials',click('slotsHelp')]],
 Tools:[['Surface Baker command',()=>problem?message(problem):showCommand(cmd)],['List UV channels',()=>showCommand('surface_baker assets/robots/Scout.geo --list-uv')]],
 Window:[['Maps',()=>shelf(0)],['Background tasks',click('tasks')],['Log',()=>shelf(2)]],
 Help:[['Prototype guide',click('help')],['Studio reference',()=>window.open('studio-reference.png','_blank')]]
};
for(const [title,items] of Object.entries(menus)){
 const button=document.createElement('button');button.textContent=title;$('menu').append(button);
 button.onclick=e=>{
  e.stopPropagation();const drop=$('dropdown');drop.replaceChildren();
  drop.style.left=button.getBoundingClientRect().left+'px';drop.style.top=button.getBoundingClientRect().bottom+'px';
  drop.hidden=!drop.hidden&&drop.dataset.menu===title;drop.dataset.menu=title;
  for(let [label,action] of items){
   const b=document.createElement('button');b.textContent=label;b.onclick=action;drop.append(b)
  }
 }
}
document.addEventListener('click',()=>$('dropdown').hidden=true);
document.addEventListener('keydown',e=>{
 if(e.key==='Escape'){$('dropdown').hidden=true;document.body.classList.remove('focus')}
 if($('dialog').open||['INPUT','SELECT'].includes(e.target.tagName)||e.ctrlKey||e.metaKey||e.altKey)return;
 if(e.key==='Tab'&&e.target===document.body){e.preventDefault();$('full').click()}
 if(e.key.toLowerCase()==='f')frameAll();
 if(e.key.toLowerCase()==='w')$('wire').click()
});
refresh();drawJob();log('Scout.geo · UV0 and UV1 loaded. Reference surface maps on UV1.');

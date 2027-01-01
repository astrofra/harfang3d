// The sample is a real .geo v2 and a linear BC7-source PNG from Surface Baker.
// The prototype runs entirely on local assets, including under file://.
const $=id=>document.getElementById(id);
const view={yaw:.48,pitch:.225,zoom:1,pan:[0,0],split:.50,compare:false,shade:3,map:0,materials:[0,1,2,3],hide:[0,0,0,0],channel:1,layer:0,uvZoom:1,uvPan:[0,0],layout:0,spin:false};
const materialNames=['Porcelain','Graphite','Blue glass','Brass','Red enamel','Aluminium','Rubber','Blue paint'];
const matColors=[[.91,.91,.84],[.23,.255,.29],[.055,.27,.39],[.86,.55,.225],[.84,.22,.11],[.65,.69,.74],[.145,.15,.16],[.09,.49,.79]];
const shades=['Materials','Plaster','Grey matte','Clay'];
const modes=['Shaded','Occlusion','Curvature','Thickness','UV checker'];
let fileBytes,mesh,draw3D,renderPending=false;
const uvCache=new Map();
function schedule(){
 if(renderPending || !draw3D)return;
 renderPending=true;requestAnimationFrame(()=>{
  renderPending=false;
  if(!$('model').hidden)draw3D();
 });
}
function frameAll(){Object.assign(view,{yaw:.48,pitch:.225,zoom:1,pan:[0,0],uvZoom:1,uvPan:[0,0]});schedule();drawUV()}
function clamp(x,a,b){return Math.max(a,Math.min(x,b))}
const dpr=()=>Math.min(2,devicePixelRatio||1);
function resize(canvas){
 let w=Math.max(1,Math.round(canvas.clientWidth*dpr())),h=Math.max(1,Math.round(canvas.clientHeight*dpr()));
 if(canvas.width!==w||canvas.height!==h){canvas.width=w;canvas.height=h}
 return [w,h];
}
async function loadAsset(){
 const blob=new Blob([Uint8Array.from(atob(scoutGeo),c=>c.charCodeAt(0))]);
 fileBytes=await new Response(blob.stream().pipeThrough(new DecompressionStream('deflate'))).arrayBuffer();
 let off=9,raw=new DataView(fileBytes);
 function read(Type,dim){
  let count=raw.getUint32(off,true);off+=4;
  let end=off+count*dim*Type.BYTES_PER_ELEMENT;
  let result=new Type(fileBytes.slice(off,end));off=end;return result;
 }
 const pos=read(Float32Array,3),faces=read(Uint8Array,2),idx=read(Uint32Array,1),norm=read(Float32Array,3);
 read(Float32Array,4);read(Float32Array,6);
 const uv=[read(Float32Array,2),read(Float32Array,2)];
 const img=new Image();img.src=scoutMap;await img.decode();
 mesh={pos,faces,idx,norm,uv,img};
 initGL();drawUV();
 $('loading').hidden=true;
}
function orientation(){
 const a=view.yaw,b=view.pitch,c=Math.cos(a),s=Math.sin(a),p=Math.sin(b),q=Math.cos(b);
 return [c,-s*p,s*q,0,q,p,-s,-c*p,c*q]
}
function axes(R){
 const a=$('axes'),c=a.getContext('2d');c.clearRect(0,0,160,160);
 for(const i of [0,1,2].sort((a,b)=>R[a*3+2]-R[b*3+2])){
  const x=80+R[3*i]*55,y=80-R[3*i+1]*55;
  c.strokeStyle=c.fillStyle=['#fa8075','#8ed985','#6cb6ff'][i];
  c.beginPath();c.moveTo(80,80);c.lineTo(x,y);c.lineWidth=3;c.stroke();
  c.beginPath();c.arc(x,y,13,0,Math.PI*2);c.fill();
  c.fillStyle='#19242d';c.font='bold 17px Arial';c.textAlign='center';c.fillText('XYZ'[i],x,y+6);
 }
}
function initGL(){
 const canvas=$('screen'),g=canvas.getContext('webgl2',{alpha:false,antialias:true,preserveDrawingBuffer:true});
 if(!g)throw Error('WebGL 2 is required for the 3D preview.');
 function program(vs,fs){
  const prog=g.createProgram();
  for(let [type,src] of [[g.VERTEX_SHADER,vs],[g.FRAGMENT_SHADER,fs]]){
   const shader=g.createShader(type);g.shaderSource(shader,'#version 300 es\nprecision highp float;\n'+src);g.compileShader(shader);
   if(!g.getShaderParameter(shader,g.COMPILE_STATUS))throw Error(g.getShaderInfoLog(shader));
   g.attachShader(prog,shader);
  }
  g.linkProgram(prog);if(!g.getProgramParameter(prog,g.LINK_STATUS))throw Error(g.getProgramInfoLog(prog));
  return prog;
 }
 const common='uniform mat3 R; uniform float aspect, zoom, ortho; uniform vec2 pan; ';
 const floorP=program(
 'out vec2 v; void main(){v=vec2(gl_VertexID==1?3.:-1.,gl_VertexID==2?3.:-1.);gl_Position=vec4(v,0,1);}',
 common+`
 in vec2 v; out vec4 color;uniform float grid;
 void main(){
  vec3 bg=mix(vec3(.096,.109,.126),vec3(.275,.303,.334),max(0.,1.-.52*length(v*vec2(.91,1.)-vec2(0.,.20))));
  vec2 q=(v-pan)*vec2(aspect,1.)*3.46/zoom;
  vec3 ori=vec3(0,2.77,0)+transpose(R)*vec3(q*ortho,14.);
  vec3 ray=transpose(R)*vec3(q*(1.-ortho),-14.);
  vec3 p=ori-ray*ori.y/min(ray.y,-.0001);
  vec2 co=p.xz*2.;vec2 aa=max(fwidth(co),vec2(.0001));
  vec2 d=abs(fract(co-.5)-.5)/aa;
  float line=1.-smoothstep(.0,.85,min(d.x,d.y));
  bg+=vec3(.121,.143,.162)*grid*line*exp(-dot(p.xz,p.xz)*.023);
  vec2 foot=vec2(abs(p.x)-.55,p.z-.14);
  float soft=exp(-dot(p.xz-vec2(.33,-.28),p.xz-vec2(.33,-.28))*.53);
  float contact=exp(-dot(foot,foot*vec2(3.3,1.97)));
  float edge=length(max(abs(foot)-vec2(.32,.54),vec2(0.)));
  bg*=1.-.48*soft-.32*contact-.15*exp(-edge*edge*18.);
  color=vec4(bg,1);
 }
 `);
 const modelP=program(common+`
 layout(location=0) in vec3 pos;
 layout(location=1) in vec3 normal;
 layout(location=2) in vec4 uvs;
 layout(location=3) in float slot;
 layout(location=4) in float distanceN;
 uniform vec4 invisible;uniform float nScale;
 out vec3 n,bar;out vec4 tc;flat out int id;
 void main(){
   vec3 p=R*(pos-vec3(0,2.77,0)+normal*distanceN*nScale);
   float d=14.-p.z,w=mix(d,14.,ortho);
   gl_Position=vec4(p.xy*(14./3.46)*zoom/vec2(aspect,1.)+pan*w,(d*.07-.8)*w,w);
   id=int(slot);
   if(invisible[id]>.5)gl_Position=vec4(3,3,3,1);
   n=R*normal;tc=uvs;
   int k=gl_VertexID%3;bar=vec3(k==0,k==1,k==2);
 }
 `,`
 in vec3 n,bar;in vec4 tc;flat in int id;
 uniform sampler2D baked;uniform int shade,mode,channel,lines,wire,normalMap;
 uniform float split;uniform vec3 paint[4];out vec4 color;
 void main(){
  if(lines==1){color=vec4(.28,.92,1.,1);return;}
  vec3 N=normalize(n);
  vec3 tex=texture(baked,tc.zw).rgb;
  float ao=clamp(tex.r,0.,1.);
  vec3 albedo=paint[id];
  float shine=id==2?.82:(id==3?.47:.17);
  if(shade==1){albedo=vec3(.89,.875,.84);shine=.11;}
  if(shade==2){albedo=vec3(.57,.60,.63);shine=.055;}
  if(shade==3){albedo=vec3(1.,.515,.322);shine=.18;}
  bool raw=gl_FragCoord.x<split;
  if(raw)ao=1.;
  vec3 light=normalize(vec3(-.6,.88,.64));
  float key=max(0.,(dot(N,light)+.23)/1.23);
  float ambient=.38+.1*N.y;
  vec3 diff=albedo*(ambient+.64*key);
  diff+=.075*max(-N.y,0.)*albedo;
  float spec=pow(max(0.,dot(N,normalize(light+vec3(0,0,1)))),shade==0?64.:23.);
  float rim=pow(1.-clamp(N.z,0.,1.),3.);
  vec3 col=diff*pow(.078+.922*ao,1.14)+shine*spec*vec3(1.,.93,.86)*ao;
  col+=max(dot(N,normalize(vec3(.85,.45,-.66))),0.)*vec3(.27,.29,.34)*ao;
  col+=rim*vec3(.18,.17,.16)*ao;
  if(shade==3){
    col+=.085*vec3(1.,.02,-.25)*(1.-ao)*ao;
    col+=.045*(tex.g-.5)*vec3(1.,.55,.39)*(raw?0.:1.);
  }
  if(mode>0 && mode<4 && !raw)col=vec3(tex[mode-1]);
  if(mode==4 && !raw){
    vec2 uv=channel==0?tc.xy:tc.zw;
    vec2 t=floor(uv*40.);
    col=mix(vec3(.16,.27,.36),vec3(.81,.89,.92),mod(t.x+t.y,2.))*(.62+key*.45)*ao;
  }
  if(normalMap==1)col=.5+.5*N;
  if(wire==1){
   vec3 b=smoothstep(vec3(0.),fwidth(bar)*.60,bar);
   col=mix(vec3(.05,.096,.117),col,.24+.76*min(min(b.x,b.y),b.z));
  }
  color=vec4(col,1.);
 }
 `);
 const {idx,norm,pos,uv,faces,img}=mesh;
 const verts=new Float32Array(idx.length*12),vn=[],fn=[];
 for(let i=0;i<idx.length;i++){
  const at=i*12,j=3*idx[i],k=3*i,t=2*i,m=faces[2*Math.floor(i/3)+1];
  verts.set([pos[j],pos[j+1],pos[j+2],norm[k],norm[k+1],norm[k+2],uv[0][t],uv[0][t+1],uv[1][t],uv[1][t+1],m,0],at);
  if(i%31==0)for(let l of [0,1])vn.push(...verts.slice(at,at+11),l);
  if(i%33==2){
   const a=verts.slice(at-24,at-21),b=verts.slice(at-12,at-9),c=verts.slice(at,at+3);
   const v=b.map((x,j)=>x-a[j]),w=c.map((x,j)=>x-a[j]);
   const d=[v[1]*w[2]-v[2]*w[1],v[2]*w[0]-v[0]*w[2],v[0]*w[1]-v[1]*w[0]];
   const center=a.map((x,j)=>(x+b[j]+c[j])/3);
   for(let l of [0,1])fn.push(...center,...d.map(x=>x/Math.hypot(...d)),0,0,0,0,m,l);
  }
 }
 function buffer(arr){
  const vao=g.createVertexArray();g.bindVertexArray(vao);g.bindBuffer(g.ARRAY_BUFFER,g.createBuffer());
  g.bufferData(g.ARRAY_BUFFER,arr,g.STATIC_DRAW);
  let ofs=0;[3,3,4,1,1].forEach((size,i)=>{g.enableVertexAttribArray(i);g.vertexAttribPointer(i,size,g.FLOAT,false,48,ofs);ofs+=4*size});
  g.bindVertexArray(null);return [vao,arr.length/12];
 }
 const buffers=[buffer(verts),buffer(new Float32Array(vn)),buffer(new Float32Array(fn))];
 const tex=g.createTexture();g.bindTexture(g.TEXTURE_2D,tex);
 g.texImage2D(g.TEXTURE_2D,0,g.RGBA,g.RGBA,g.UNSIGNED_BYTE,img);g.generateMipmap(g.TEXTURE_2D);
 const loc=(p,k)=>g.getUniformLocation(p,k);
 draw3D=(thumb=false)=>{
  const [w,h]=thumb?[canvas.width=272,canvas.height=134]:resize(canvas);
  const a=w/h,R=orientation();g.viewport(0,0,w,h);
  function config(p){
   g.useProgram(p);g.uniformMatrix3fv(loc(p,'R'),false,R);g.uniform1f(loc(p,'aspect'),a);
   g.uniform1f(loc(p,'zoom'),thumb?1.064:view.zoom*Math.min(1,a*1.35));
   g.uniform1f(loc(p,'ortho'),$('projection').selectedIndex);g.uniform2fv(loc(p,'pan'),view.pan);
  }
  g.disable(g.DEPTH_TEST);config(floorP);
  g.uniform1f(loc(floorP,'grid'),+($('floor').checked&&!thumb));g.drawArrays(g.TRIANGLES,0,3);
  g.enable(g.DEPTH_TEST);g.clear(g.DEPTH_BUFFER_BIT);config(modelP);
  const ui=(k,v)=>g.uniform1i(loc(modelP,k),v);
  ui('shade',view.shade);ui('mode',view.map);ui('wire',+$('wire').checked);ui('normalMap',+($('normals').selectedIndex===3));ui('channel',view.channel);
  g.uniform1f(loc(modelP,'split'),view.compare?view.split*w:0);
  g.uniform3fv(loc(modelP,'paint[0]'),view.materials.flatMap(i=>matColors[i]));
  g.uniform4fv(loc(modelP,'invisible'),view.hide);
  ui('lines',0);g.bindVertexArray(buffers[0][0]);g.drawArrays(g.TRIANGLES,0,idx.length);
  const j=$('normals').selectedIndex;
  if(j==1||j==2){
   ui('lines',1);g.uniform1f(loc(modelP,'nScale'),+$('length').value/100);
   g.bindVertexArray(buffers[j][0]);g.drawArrays(g.LINES,0,buffers[j][1]);
  }
  g.bindVertexArray(null);
  if(!thumb)axes(R);
 };
 const prev=view.map;
 for(let i=0;i<5;i++){
  view.map=i;draw3D(true);$('thumb'+i).src=canvas.toDataURL();
 }
 view.map=prev;draw3D();
}
// Rebuild visible UV boundaries from the actual triangle corners.
function atlasLayer(ch,layer){
 const key=ch+'-'+layer;if(uvCache.has(key))return uvCache.get(key);
 const tile=document.createElement('canvas'),s=tile.width=tile.height=1024,c=tile.getContext('2d');
 c.fillStyle='#11161c';c.fillRect(0,0,s,s);
 c.strokeStyle='#25323e';c.lineWidth=2;c.beginPath();
 for(let i=0;i<17;i++){c.moveTo(64*i,0);c.lineTo(64*i,s);c.moveTo(0,64*i);c.lineTo(s,64*i)}
 c.stroke();
 if(layer>2){
  c.drawImage(mesh.img,0,0);
  let img=c.getImageData(0,0,s,s),data=img.data;
  for(let i=0;i<data.length;i+=4)data[i]=data[i+1]=data[i+2]=data[i+layer-3];
  c.putImageData(img,0,0);
 }else{
  const path=new Path2D(),edges=new Map(),uv=mesh.uv[ch];
  const points=new Array(uv.length/2);
  for(let i=0;i<points.length;i++){
   const x=uv[2*i]*s,y=uv[2*i+1]*s;points[i]=[x,y,Math.round(x*128)+Math.round(y*128)*131072];
  }
  for(let i=0;i<points.length;i+=3){
   path.moveTo(...points[i].slice(0,2));path.lineTo(...points[i+1].slice(0,2));path.lineTo(...points[i+2].slice(0,2));path.closePath();
   for(let j=0;j<3;j++){
    const a=points[i+j],b=points[i+(j+1)%3];
    const k=a[2]<b[2]?a[2]+':'+b[2]:b[2]+':'+a[2];
    if(edges.has(k))edges.delete(k);else edges.set(k,[a,b]);
   }
  }
  c.fillStyle='#295571';c.fill(path);
  if(layer===2){
   c.save();c.clip(path);
   for(let x=0;x<40;x++)for(let y=0;y<40;y++){c.fillStyle=(x+y)%2?'#b8d2df':'#346488';c.fillRect(25.6*x,25.6*y,26,26)}
   c.restore();
  }else if(layer===1){
   c.lineWidth=.85;c.strokeStyle='#64a2c2';c.stroke(path);
  }else{
   c.strokeStyle='#396783';c.lineWidth=.52;c.stroke(path);
  }
  c.beginPath();for(let [a,b] of edges.values()){c.moveTo(a[0],a[1]);c.lineTo(b[0],b[1])}
  c.lineWidth=1.8;c.strokeStyle='#80d6fc';c.stroke();
 }
 uvCache.set(key,tile);return tile;
}
function drawUV(){
 if(!mesh)return;
 for(let big of [false,true]){
  const canvas=$(big?'bigUV':'atlas');if(!canvas.clientWidth)continue;
  const [w,h]=resize(canvas),c=canvas.getContext('2d'),s=Math.min(w,h)*(big?view.uvZoom:1);
  c.fillStyle='#15191e';c.fillRect(0,0,w,h);
  const x=(w-s)/2+(big?view.uvPan[0]:0),y=(h-s)/2+(big?view.uvPan[1]:0);
  c.imageSmoothingQuality='high';
  c.drawImage(atlasLayer(view.channel,view.layer),x,y,s,s);
  c.strokeStyle='#547285';c.strokeRect(x+.5,y+.5,s-1,s-1);
 }
}
function drag(el,fn){
 let point=null;
 el.onpointerdown=e=>{el.setPointerCapture(e.pointerId);point=[e.clientX,e.clientY];e.preventDefault()};
 el.onpointermove=e=>{if(!point)return;fn(e.clientX-point[0],e.clientY-point[1],e);point=[e.clientX,e.clientY]};
 el.onlostpointercapture=()=>point=null;el.oncontextmenu=e=>e.preventDefault();
}
drag($('screen'),(x,y,e)=>{
 if(e.shiftKey||e.buttons!==1){view.pan[0]+=2*x/$('screen').clientWidth;view.pan[1]-=2*y/$('screen').clientHeight}
 else{view.yaw-=x*.009;view.pitch=clamp(view.pitch+y*.008,-1.25,1.35)}
 schedule();
});
drag(document.querySelector('.compareline'),x=>{view.split=clamp(view.split+x/$('model').clientWidth,.08,.92);document.querySelector('.compareline').style.left=100*view.split+'%';schedule()});
drag($('bigUV'),(x,y)=>{view.uvPan[0]+=x*dpr();view.uvPan[1]+=y*dpr();drawUV()});
$('screen').onwheel=e=>{e.preventDefault();view.zoom=clamp(view.zoom*Math.exp(-.001*e.deltaY),.4,4);schedule()};
$('bigUV').onwheel=e=>{e.preventDefault();view.uvZoom=clamp(view.uvZoom*Math.exp(-.001*e.deltaY),.5,9);drawUV()};
$('screen').ondblclick=frameAll;
const resizeView=new ResizeObserver(()=>{schedule();drawUV()});
for(const id of ['screen','bigUV','atlas'])resizeView.observe($(id));

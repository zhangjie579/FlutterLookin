const panel = r'''
<!doctype html><html lang="zh-CN"><meta charset="utf-8">
<title>FlutterLookin · Flutter</title>
<style>
*{box-sizing:border-box}body{margin:0;background:#14181f;color:#dce3ed;font:13px system-ui;min-width:930px}
header,nav,footer{display:flex;align-items:center;gap:10px;padding:0 16px}
header{height:58px;border-bottom:1px solid #303845;background:#1b2029}
strong{font-size:18px;letter-spacing:-.5px}b{color:#51e1c2}
small,footer,#status{color:#98a7ba}button,input,select{font:inherit;border:1px solid #364252;background:#252d39;color:inherit;padding:7px 11px;border-radius:6px}
button{cursor:pointer}button:hover,.row:hover{background:#323f50}button.active,#refresh{background:#59ddc0;color:#0a2926;border-color:transparent;font-weight:600}
button:disabled{opacity:.45}input{min-width:0;accent-color:#59ddc0}#search{width:100%;background:#12171f}
main{display:grid;grid-template-columns:clamp(260px,24vw,430px) 1fr clamp(275px,23vw,420px);height:calc(100vh - 92px)}
aside,section{display:flex;flex-direction:column;min-width:0;min-height:0;background:#1b2029}
aside{border-right:1px solid #303845}aside:last-child{border-left:1px solid #303845}
h3{font-size:13px;margin:0;padding:15px 16px}#tree,#detail{overflow:auto;flex:1;padding:6px 0 24px}
.row{white-space:nowrap;cursor:pointer;line-height:27px;min-width:100%;width:max-content;padding-right:16px}
.row.selected{background:#204841;color:#70f3d3}i{display:inline-block;width:20px;color:#94a3b7;font-style:normal;text-align:center}
.local{color:#8ccaff}.dim{opacity:.48}nav{height:52px;justify-content:center;border-bottom:1px solid #303845}nav input[type=range]{width:80px}
#stage{flex:1;min-height:0;padding:24px;background:radial-gradient(#303845 1px,transparent 1px) 0 0/18px 18px,#11151c}
svg{width:100%;height:100%;overflow:visible}rect{cursor:crosshair;vector-effect:non-scaling-stroke;fill:transparent;stroke-width:1}
rect:hover,rect.pick{stroke:#36efd1;stroke-width:2;fill:#28f8c52b}
h2{margin:0 16px 10px;font-size:18px;overflow-wrap:anywhere;color:#72e4ca}
dl{display:grid;grid-template-columns:40% 60%;padding:0 16px;gap:9px 0;margin:8px 0 16px;overflow-wrap:anywhere}
dt{color:#93a3b8;padding-right:8px}dd{margin:0;font:12px/1.5 monospace;user-select:all}
label{display:flex;align-items:center;gap:5px}#detail label{margin:14px 16px}#detail h3{border-top:1px solid #303845}
footer{height:34px;border-top:1px solid #303845;white-space:nowrap;overflow:auto}footer span{cursor:pointer}footer span:hover{color:#59ddc0}
</style>
<header><strong><b>◇</b> FlutterLookin</strong><small>ANDROID　/　FLUTTER</small>
<select hidden id="engine" aria-label="Flutter Engine"></select><span style="flex:1"></span><span id="status"></span><button id="refresh">↻　刷新快照</button></header>
<main><aside><h3>Widget 层级　<small id="count"></small></h3>
<div style="padding:0 14px 10px"><input id="search" placeholder="搜索组件、Key 或文本"></div>
<nav><label><input type="checkbox" id="local" checked>仅项目组件</label><button id="fold">折叠</button><button id="expand">展开</button></nav>
<div id="tree"></div></aside>
<section><nav><button id="flat" class="active">2D</button><button id="space">3D</button>
<label><input id="lines" type="checkbox">边框</label><label>层距<input id="gap" type="range" min="1" max="16" value="6"></label></nav>
<div id="stage"><svg id="scene" xmlns="http://www.w3.org/2000/svg"></svg></div></section>
<aside><h3>节点详情　<small>READ ONLY</small></h3><div id="detail"></div></aside></main>
<footer id="path"></footer>
<script>
'use strict';
const $=id=>document.getElementById(id);
let data,nodes=[],selected=-1,deep=false,collapsed=new Set(),hidden=new Set();
function add(parent,tag,text,cls){
 const el=document.createElement(tag);el.textContent=text??'';el.className=cls||'';parent.append(el);return el;
}
function svg(tag,attrs){
 const el=document.createElementNS($('scene').namespaceURI,tag);
 for(const [k,v] of Object.entries(attrs))el.setAttribute(k,v);
 $('scene').append(el);return el;
}
function eligible(n){return !$('local').checked||n.local}
function tree(){
 const el=$('tree'),q=$('search').value.trim().toLowerCase();el.replaceChildren();
 let count=0;
 for(const n of nodes){
   const p=nodes[n.parent];
   n.indent=p?p.indent+Number(eligible(p)):0;
   n.folded=p&&(p.folded||collapsed.has(p.id));
   if(!eligible(n)||(q?![n.name,n.text,n.key].join(' ').toLowerCase().includes(q):n.folded))continue;
   count++;
   const row=add(el,'div','','row'+(selected===n.id?' selected':'')+(n.local?' local':'')+(n.hidden?' dim':''));
   row.style.paddingLeft=(8+(q?0:n.indent*13))+'px';
   const arrow=add(row,'i',n.children&&!q?(collapsed.has(n.id)?'▸':'▾'):'');
   arrow.onclick=e=>{if(!n.children||q)return;e.stopPropagation();collapsed.has(n.id)?collapsed.delete(n.id):collapsed.add(n.id);tree()};
   add(row,'span',n.name);add(row,'small','  '+(n.text||n.key||'').slice(0,55));
   row.onclick=()=>choose(n.id,false);
 }
 $('count').textContent=count+' / '+nodes.length;
 if(!count)add(el,'h3','没有匹配的组件');
}
function draw(){
 if(!data)return;
 const {width:w,height:h,image}=data,scene=$('scene');scene.replaceChildren();
 const g=deep?Number($('gap').value):0;
 let max=0;
 for(const n of nodes){
   const p=nodes[n.parent];n.hidden=hidden.has(n.id)||!!p?.hidden;
   n.z=(p?.z||0)+Number(eligible(n)&&!!n.rect);
   if(!n.hidden)max=Math.max(max,n.z);
 }
 const shift=max*g;
 scene.setAttribute('viewBox',deep?('0 0 '+(.84*w+shift)+' '+(h+.24*w+.45*shift)):'0 0 '+w+' '+h);
 const transform=z=>deep?'matrix(.84 .24 0 1 '+(g*z)+' '+(.45*(shift-g*z))+')':'';
 svg('image',{width:w,height:h,href:'data:image/png;base64,'+image,transform:transform(0),opacity:deep?.68:1});
 for(const n of nodes){
   if(!n.rect||n.hidden||!eligible(n))continue;
   const [x,y,width,height]=n.rect;
   const r=svg('rect',{x,y,width,height,transform:transform(n.z),stroke:deep||$('lines').checked?'#86bcff55':'none',class:n.id===selected?'pick':''});
   r.dataset.node=n.id;
   const title=document.createElementNS(scene.namespaceURI,'title');title.textContent=n.name;r.append(title);
 }
}
// Overlays often cover the whole screen. Prefer a smaller local widget
// and allow repeated clicks to cycle through coincident layout boxes.
let lastHit='';
$('scene').onclick=e=>{
 const hits=document.elementsFromPoint(e.clientX,e.clientY)
   .filter(el=>el.dataset.node!==undefined).map(el=>nodes[+el.dataset.node]);
 if(!hits.length)return;
 if(!deep){
   const area=n=>n.rect[2]*n.rect[3];
   hits.sort((a,b)=>area(a)-area(b)||Number(b.local)-Number(a.local));
 }
 const key=hits.map(n=>n.id).join(',');
 const index=key===lastHit?hits.findIndex(n=>n.id===selected)+1:0;
 lastHit=key;choose(hits[index%hits.length].id,true);
};
function group(label,values){
 if(!values||!Object.keys(values).length)return;
 add($('detail'),'h3',label);const dl=add($('detail'),'dl');
 for(const [key,value] of Object.entries(values)){add(dl,'dt',key);add(dl,'dd',value??'—')}
}
function choose(id,reveal){
 const n=nodes[id];if(!n)return;selected=id;
 const chain=[];for(let a=n;a;a=nodes[a.parent]){chain.unshift(a);if(reveal&&a!==n)collapsed.delete(a.id)}
 if(reveal){$('search').value='';if(!eligible(n))$('local').checked=false}
 draw();tree();
 if(reveal)document.querySelector('.selected')?.scrollIntoView({block:'center',inline:'nearest'});
 const d=$('detail');d.replaceChildren();d.scrollTop=0;add(d,'h2',n.name);
 const label=add(d,'label'),check=add(label,'input');check.type='checkbox';check.checked=!hidden.has(id);
 label.append('显示子树边框与选取区域');check.onchange=()=>{check.checked?hidden.delete(id):hidden.add(id);draw();tree()};
 group('Flutter',{Key:n.key,Element:n.element,RenderObject:n.render,...(n.text?{Text:n.text}:{})});
 if(n.rect){const [x,y,w,h]=n.rect.map(v=>+v.toFixed(2));group('布局 · dp',{X:x,Y:y,Width:w,Height:h})}
 else add(d,'h3','无可见布局');
 group('创建位置',n.source);group('Widget 属性',n.props);group('RenderObject 属性',n.layout);
 const path=$('path');path.replaceChildren();for(const a of chain)add(path,'span',a.name+'　›').onclick=()=>choose(a.id,true);
 path.scrollLeft=path.scrollWidth;
}
async function refresh(){
 $('refresh').disabled=true;$('status').textContent='正在采集…';
 try{
   const res=await fetch('snapshot?engine='+encodeURIComponent($('engine').value));if(!res.ok)throw Error(await res.text()||'连接已过期');
   data=await res.json();nodes=data.nodes;
   const picker=$('engine');picker.hidden=!data.engines;picker.replaceChildren();
   for(const id of data.engines||[])picker.add(new Option('Engine · '+id,id,false,id===data.engine));
   nodes.forEach((n,id)=>{n.id=id;const p=nodes[n.parent];if(p)p.children=true});
   lastHit='';hidden.clear();collapsed.clear();$('search').value='';
   if(!nodes.some(n=>n.local))$('local').checked=false;
   choose(nodes.find(n=>n.local&&n.rect&&n.text)?.id??nodes.find(n=>n.local&&n.rect)?.id??nodes.find(n=>n.rect)?.id??0,true);
   $('status').textContent=data.warning||+data.width.toFixed(1)+' × '+(+data.height.toFixed(1))+' dp　·　'+new Date().toLocaleTimeString();
 }catch(e){
   data=null;nodes=[];selected=-1;
   for(const id of ['tree','scene','detail','path','count','engine'])$(id).replaceChildren();
   $('engine').hidden=true;$('status').textContent='刷新失败 · '+e.message.slice(0,120);
 }
 finally{$('refresh').disabled=false}
}
$('engine').onchange=refresh;$('refresh').onclick=refresh;$('search').oninput=tree;
$('local').onchange=()=>{collapsed.clear();draw();tree()};
$('fold').onclick=()=>{collapsed=new Set(nodes.filter(eligible).map(n=>n.id));tree()};
$('expand').onclick=()=>{collapsed.clear();tree()};
$('lines').onchange=draw;$('gap').oninput=draw;
for(const id of ['flat','space'])$(id).onclick=()=>{deep=id==='space';$('flat').classList.toggle('active',!deep);$('space').classList.toggle('active',deep);draw()};
refresh();
</script></html>
''';

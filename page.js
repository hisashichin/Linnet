$('.pl').outerHTML = I.play;
const enter = new IntersectionObserver(entries => {
  for (const {target, isIntersecting} of entries) {
    if (!isIntersecting) continue;
    target.classList.add('seen');
    enter.unobserve(target);
  }
}, {rootMargin:'0px 0px -9% 0px'});
$$('.s2,.s5,.s6,.grid article,.s9').forEach(el => enter.observe(el));
$$('.grid article').forEach((tile,i) => tile.style.setProperty('--wait', (i<2?i:i-2)*.075+'s'));

// 六张新照片和空格子都取自真实的图鉴页，2560 × 1680，格子的位置由 tools/screens/make.py 量出，三种语言相同。
const atlas=$('.atlas'), intro=$('.s1'), portrait=$('.s5'), kingfisher=$('.s5 img');
const fly=$('.fly'), slotLayer=atlas.appendChild(document.createElement('span'));
slotLayer.className='slots';
slotLayer.setAttribute('aria-hidden','true');
const cell=354.67, columns=[0,1,2,3,4,5].map(i=>337.33+394.67*i), rowsY=[433.33,1004,1574.67], floor=1664;
const full='url("'+$('.win',atlas).src+'")', empty='url("'+new URL('a/s/atlas-empty.webp',assetRoot)+'")';
// 从整张图里取一块，作为元素的背景。
function cut(el,image,cx,cy,width,height){
  el.style.backgroundImage=image;
  el.style.backgroundSize=2560/width*100+'% auto';
  el.style.backgroundPosition=(cx-width/2)/(2560-width)*100+'% '+(cy-height/2)/(1680-height)*100+'%';
}
// 还没有照片的格子，连同四周一圈页面底色，正好盖住底图上的照片。
function slot(col,row){
  const el=slotLayer.appendChild(document.createElement('span')), around=cell+16;
  el.style.left=columns[col]/25.6+'%';
  el.style.top=rowsY[row]/16.8+'%';
  el.style.width=around/25.6+'%';
  cut(el,empty,columns[col],rowsY[row],around,around);
  return el;
}
// 列、行、初始中心、宽度、倾角、起飞延迟和弧线偏移。末行只用窗口里看得到的部分。
const photos=[
  [2,2,123,204,144,-6,125,-108,-28],
  [5,0,51,396,178,4,250,-34,76],
  [2,0,296,359,104,-3,175,9,-48],
  [0,0,1318,196,147,5,0,92,44],
  [0,2,1398,404,168,-5,85,-12,121],
  [0,1,1143,360,106,4,205,-26,111]
].map(([col,row,x,y,size,angle,delay,bow,lift])=>{
  const tile=fly.appendChild(document.createElement('span'));
  const top=rowsY[row]-cell/2, height=Math.min(cell,floor-top);
  const cx=columns[col], cy=top+height/2;
  const width=160;
  Object.assign(tile.style,{width:width+'px',height:width*height/cell+'px',left:-width/2+'px',top:-width*height/cell/2+'px'});
  cut(tile,full,cx,cy,cell,height);
  return {tile,empty:slot(col,row),cx,cy,x:x-720,y,size,angle,delay,bow,lift};
});
// 前段加速，中段滑行，最后约三成时间留给贴合与回稳。
// 位移始终单调，反馈只改变尺寸，不越过格子中心。
const flightMs=1020;
const finishMs=flightMs+Math.max(...photos.map(f=>f.delay));
function approach(t) {
  return 1-(1-t)**5*(1+5*t);
}
function settle(t) {
  return 1-.018*sm((t-.59)/.15)+.021*sm((t-.74)/.145)-.003*sm((t-.885)/.115);
}
let geometry,landing=false,clock=0,frame=0,last=0;
function layoutPhotos(){
  const width=parseFloat(getComputedStyle(atlas).width), top=parseFloat(getComputedStyle(atlas).top);
  geometry={ratio:width/2560,top,scale:Math.min(1,intro.clientWidth/1440),py:Math.min(1,top/462)};
  drawFlight();
}
function drawFlight(){
  const {ratio,top,scale,py}=geometry;
  for (const f of photos){
    const t=cl((clock-f.delay)/flightMs), p=approach(t), arc=Math.sin(Math.PI*p);
    const x=mix(f.x*scale,(f.cx-1280)*ratio,p)+arc*f.bow*scale;
    const y=mix(f.y*py,top+f.cy*ratio,p)+arc*f.lift*scale;
    const size=mix(f.size*scale,cell*ratio,p)*settle(t);
    const style=f.tile.style;
    style.transform='translate3d('+x+'px,'+y+'px,0) rotate('+f.angle*(1-p)+'deg) scale('+size/160+')';
    style.boxShadow='0 12px 28px -8px rgba(22,41,71,'+(.3*(1-p))+')';
    const settled=t===1 || CALM || intro.clientWidth<560;
    style.visibility=settled?'hidden':'visible';
    // 贴合时让原图接住边缘，缩放的最后几帧不会露出白边。
    f.empty.style.opacity=settled?0:1-sm((t-.71)/.14);
  }
}
// 滚动只触发一次起飞。放开触控板后让动画自然落稳，回到顶部才复位。
function tick(now){
  clock=cl(clock+(landing?1:-1)*Math.min(64,now-last),0,finishMs);
  last=now;
  drawFlight();
  frame=clock===(landing?finishMs:0)?0:requestAnimationFrame(tick);
}
function floatPhotos(y){
  const next=y>38 || (landing && y>6);
  if(next===landing || CALM) return;
  landing=next;
  if(!frame){last=performance.now();frame=requestAnimationFrame(tick)}
}

// 读者可以随时反向滚动或点选步骤。让浏览器负责实际滚动和历史记录。
const trip = $('#trip'), pin = $('.pin'), list = $('.side ol');
const steps = $$('.side button'), screens = $$('.stack img');
let active = 0, targetStep = null, settleTimer;
const pinned = () => getComputedStyle(pin).position === 'sticky';
function markStep() {
  const el = steps[active];
  list.style.setProperty('--y',el.parentElement.offsetTop+'px');
  list.style.setProperty('--length',el.offsetHeight+'px');
}
function showStep(n) {
  if (n === active) return;
  active = n;
  steps.forEach((b,i) => {
    b.parentElement.classList.toggle('on',i===n);
    if (i===n) b.setAttribute('aria-current','step');
    else b.removeAttribute('aria-current');
    screens[i].classList.toggle('on', i===n);
    screens[i].setAttribute('aria-hidden',String(i!==n));
  });
  markStep();
}
function chooseStep(n,focus=false) {
  showStep(n);
  if (focus) steps[n].focus({preventScroll:true});
  if (!pinned()) return;
  targetStep=n;
  const start = trip.getBoundingClientRect().top+scrollY;
  window.scrollTo({top:start+(n+.5)/5*(trip.offsetHeight-pin.offsetHeight),behavior:CALM?'instant':'smooth'});
  scheduleRelease();
}
function release() {
  if (targetStep===null) return;
  targetStep=null;
  schedule();
}
function scheduleRelease() {
  clearTimeout(settleTimer);
  settleTimer=setTimeout(release,180);
}
['wheel','touchstart','pointerdown'].forEach(type=>addEventListener(type,release,{passive:true}));
steps.forEach((b,i) => {
  const t = b.querySelector('span');
  const inner = document.createElement('i');
  inner.textContent=t.textContent;
  t.replaceChildren(inner);
  screens[i].setAttribute('aria-hidden',String(i!==0));
  b.onclick=()=>chooseStep(i);
  b.onkeydown=e=>{
    const offsets={ArrowRight:1,ArrowDown:1,ArrowUp:-1,ArrowLeft:-1,Home:-i,End:4-i};
    if (!Object.hasOwn(offsets,e.key)) return;
    e.preventDefault();
    chooseStep(cl(i+offsets[e.key],0,4),true);
  };
});
const indicator = new ResizeObserver(markStep);
steps.forEach(b=>indicator.observe(b));

// 昼夜只取决于页面位置。停下时画面静止，回滚时原路恢复。
const compare=$('#compare'), dusk=$('.dusk');
let previousNight;
function progressNight(){
  const rect=compare.getBoundingClientRect();
  const progress=cl(-rect.top/Math.max(1,rect.height-dusk.offsetHeight));
  const p=sm((progress-.05)/.88);
  if (p!==previousNight) dusk.style.setProperty('--progress',p);
  previousNight=p;
}

// 每帧至多一次，同一屏幕外的元素不持续重绘。
let pending=false;
function update() {
  pending=false;
  progressNight();
  const r=trip.getBoundingClientRect(), pic=portrait.getBoundingClientRect();
  floatPhotos(scrollY);
  if (pinned() && targetStep===null) {
    const pos=cl(-r.top/(r.height-pin.offsetHeight));
    showStep(Math.min(4,Math.floor(pos*5)));
  }
  if (!CALM && pic.top < innerHeight && pic.bottom>0) {
    const t=cl((innerHeight-pic.top)/(innerHeight+pic.height));
    kingfisher.style.transform='scale(1.085) translateY('+((.5-t)*6)+'%)';
  }
}
function schedule() {
  if (!pending) {pending=true;requestAnimationFrame(update)}
}
function resize() {
  layoutPhotos();markStep();schedule();
}
addEventListener('scroll',()=>{ if (targetStep!==null) scheduleRelease();schedule() },{passive:true});
addEventListener('resize',resize);
addEventListener('pageshow',resize);
resize();
update();


// Browse the outing screenshots in the viewer.
const viewer=$('#viewer'), pan=$('.pan'), image=$('img',pan), zoom=$('.zoom');
let position;
function fitShot() {
  if (image.naturalHeight) {
    pan.style.setProperty('--shot-ratio', image.naturalWidth / image.naturalHeight);
  }
}
image.addEventListener('load',fitShot);
image.draggable=false;
function magnify(enabled) {
  if (!enabled) pan.scrollTo({left:0,top:0,behavior:'instant'});
  pan.classList.toggle('large',enabled);
  const action=enabled?ui.fit:ui.zoom;
  zoom.setAttribute('aria-label',action);
  zoom.title=action;
  $('use',zoom).setAttribute('href',enabled?'#lucide-minimize':'#lucide-maximize');
  if (!enabled) return;
  pan.scrollTop=(pan.scrollHeight-pan.clientHeight)/2;
  pan.scrollLeft=(pan.scrollWidth-pan.clientWidth)/2;
}
function displayShot(i) {
  position=(i+screens.length)%screens.length;
  const shot=screens[position];
  image.src=shot.src;
  if (image.complete) fitShot();
  image.alt=shot.alt;
  $('#view-title').textContent=image.alt;
  $('.viewer-foot span').textContent=(position+1)+' / '+screens.length;
  magnify(false);
}
function openShot(i) {
  displayShot(i);
  viewer.showModal();
}
$('.stack').onclick=()=>openShot(active);

zoom.onclick=pan.onclick=()=>magnify(!pan.classList.contains('large'));
$$('.viewer-foot button').forEach((el,i)=>el.onclick=()=>displayShot(position+(i?1:-1)));
viewer.onkeydown=e=>{
  if (pan.classList.contains('large')) return;
  if (e.key==='ArrowLeft'||e.key==='ArrowRight') {
    e.preventDefault();
    displayShot(position+(e.key==='ArrowLeft'?-1:1));
  }
};
$('[data-credits]').onclick=()=>$('#credits').showModal();
for (const dialog of [viewer,$('#credits')]) {
  $('.x',dialog).onclick=()=>dialog.close();
  dialog.onclick=e=>{
    const r=dialog.getBoundingClientRect();
    if (e.target===dialog && (e.clientY<r.top||e.clientY>r.bottom||e.clientX<r.left||e.clientX>r.right)) dialog.close();
  };
}

// 保留原生 details 的可访问性，在内容真实高度之间过渡。
if (!CALM) $$('.s8 details').forEach(item=>{
  const summary=$('summary',item);
  let motion, expanding;
  summary.onclick=e=>{
    e.preventDefault();
    const start=item.getBoundingClientRect().height;
    expanding=motion?!expanding:!item.open;
    if (motion) motion.cancel();
    item.open=true;
    item.style.overflow='hidden';
    const end=expanding?item.getBoundingClientRect().height:summary.offsetHeight+1;
    motion=item.animate([{height:start+'px'},{height:end+'px'}],
      {duration:320,easing:'cubic-bezier(.22,.8,.24,1)'});
    motion.onfinish=()=>{
      item.open=expanding;
      item.style.overflow='';
      motion=null;
    };
  };
});

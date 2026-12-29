const assetRoot=new URL('.',document.currentScript.src);
// 三种首屏共用：图标、顶栏、短片，和几条动作曲线（和片子里用的是同一套）
const $ = (s, r = document) => r.querySelector(s), $$ = (s, r = document) => [...r.querySelectorAll(s)];
const cl = (v, a = 0, b = 1) => Math.max(a, Math.min(b, v)), mix = (a, b, k) => a + (b - a) * k, sm = k => (k = cl(k), k * k * (3 - 2 * k));
const CALM = matchMedia('(prefers-reduced-motion:reduce)').matches;
const svg = (d, w = 2) => `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="${w}" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${d}</svg>`;
const I = { play: '<svg viewBox="0 0 24 24" aria-hidden="true"><path fill="currentColor" d="M7 4.8v14.4a1 1 0 0 0 1.53.85l11.4-7.2a1 1 0 0 0 0-1.7L8.53 3.95A1 1 0 0 0 7 4.8Z"/></svg>', out: svg('<path d="M7 17 17 7M8 7h9v9"/>'), x: svg('<path d="M18 6 6 18M6 6l12 12"/>'), sun: svg('<circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/>'), moon: svg('<path d="M20 14.5A8.5 8.5 0 0 1 9.5 4a8.5 8.5 0 1 0 10.5 10.5Z"/>'), check: svg('<path d="m5 12.5 4.5 4.5L19 7.5"/>', 2.6), back: svg('<path d="M3 12a9 9 0 1 0 3-6.7L3 8"/><path d="M3 3v5h5"/>') };
// 一帧一帧跑，返回停止函数
const run = (ms, f, done) => { if (CALM) { f(1); done && done(); return () => { } } let t0 = 0, id, off = false; const s = t => { if (off) return; t0 ||= t; const k = Math.min(1, (t - t0) / ms); f(k); k < 1 ? id = requestAnimationFrame(s) : done && done() }; id = requestAnimationFrame(s); return () => { off = true; cancelAnimationFrame(id) } };
// 每个角由两段对称的三次曲线构成。与水平和垂直边相接处的曲率都为零。
// 按播放器实际尺寸计算，避免把宽屏视频的四角横向拉伸。
function continuousOutline(w,h,r) {
  const a=.48*r, b=.36*r, c=.18*r;
  return `path("M ${r} 0 H ${w-r}
    C ${w-a} 0 ${w-b} 0 ${w-c} ${c} S ${w} ${a} ${w} ${r}
    V ${h-r} C ${w} ${h-a} ${w} ${h-b} ${w-c} ${h-c} S ${w-a} ${h} ${w-r} ${h}
    H ${r} C ${a} ${h} ${b} ${h} ${c} ${h-c} S 0 ${h-a} 0 ${h-r}
    V ${r} C 0 ${a} 0 ${b} ${c} ${c} S ${a} 0 ${r} 0 Z")`.replace(/\s+/g,' ');
}

// 浏览器暂不支持 corner-shape 时，用播放器的同一条曲线。
// 只观察会变化的尺寸，滚动时不读布局。圆按钮、标点和胶囊不参与。
const curvedElements = '.sq,.languages a,.atlas .win,.dusk .win,.fly span,.slots span,.pile img,.sheet,.stack,.visit,.grid article,.grid .demo,.calendar figure,.monthbar button,.place,.flags button,.stars,.identify img,.choices button,.s8 details img,.view-frame img';
const cornerObserver = !CSS.supports('corner-shape','superellipse(1.7)') && CSS.supports('clip-path','path("M0 0H1V1Z")')
  ? new ResizeObserver(entries=>{
    for (const entry of entries) {
      const el=entry.target;
      const w=entry.borderBoxSize?.[0]?.inlineSize ?? el.offsetWidth;
      const h=entry.borderBoxSize?.[0]?.blockSize ?? el.offsetHeight;
      if (!w || !h) continue;
      const radius=getComputedStyle(el).borderTopLeftRadius.split(' ')[0];
      const r=Math.min(w/2,h/2,1.6*parseFloat(radius)*(radius.endsWith('%')?w/100:1));
      el.style.clipPath=r?continuousOutline(w,h,r):'';
    }
  }) : null;
function watchCorners(root) {
  if (!cornerObserver) return;
  $$(curvedElements,root).forEach(el=>cornerObserver.observe(el,{box:'border-box'}));
}
addEventListener('DOMContentLoaded',()=>watchCorners(document));

// 短片：从按下去的那个按钮长出来
addEventListener('DOMContentLoaded', () => {
  const D = document.createElement('dialog'); D.id = 'film'; D.setAttribute('aria-label', ui.film); const F = new URL('film/linnet-film',assetRoot);
  D.innerHTML = `<div class="box"><div class="film-frame"><video controls playsinline preload="none"><source src="${F}.hevc.mp4" type='video/mp4; codecs="hvc1.2.4.L123.B0"'><source src="${F}.h264.mp4" type='video/mp4; codecs="avc1.64002A"'></video></div></div><button class="x" aria-label="${ui.close}">${I.x}</button><p hidden>${ui.unavailable}</p>`; document.body.append(D);
  const v = $('video', D), box = $('.box', D); let from;
  const frame = $('.film-frame', D);
  new ResizeObserver(([entry]) => {
    const {width,height}=entry.contentRect;
    if (width && height) frame.style.setProperty('--film-outline', continuousOutline(width,height,Math.min(62,height*.072)));
  }).observe(frame);
  const shut = () => {
    if (location.hash === '#watch') history.replaceState(history.state, '', location.pathname + location.search);
    D.classList.remove('on');
    v.pause();
    setTimeout(() => { D.close(); from?.focus({ preventScroll: true }) }, CALM ? 0 : 420);
  };
  function showFilm(button) {
    if (!button || D.open) return;
    from = button;
    const r = button.getBoundingClientRect();
    D.showModal();
    box.style.setProperty('--fx', r.left + r.width / 2 - innerWidth / 2 + 'px');
    box.style.setProperty('--fy', r.top + r.height / 2 - innerHeight / 2 + 'px');
    box.style.setProperty('--fs', Math.max(.08, r.width / box.offsetWidth));
    box.offsetWidth;
    D.classList.add('on');
    if (v.ended) v.currentTime = 0;
    // 从 README 进入时，若浏览器拦截有声播放，保留封面和原生播放控件。
    v.poster = new URL('a/brand/linnet.webp', assetRoot).href;
    v.play().catch(() => {});
  }
  document.addEventListener('click', e => showFilm(e.target.closest('[data-film]')));
  function openLinkedFilm() {
    if (location.hash === '#watch') showFilm($('[data-film]'));
    else if (D.open) shut();
  }
  addEventListener('hashchange', openLinkedFilm);
  openLinkedFilm();
  $('source:last-of-type', v).addEventListener('error', () => { $('p', D).hidden = false }); $('.x', D).onclick = shut; D.addEventListener('cancel', e => { e.preventDefault(); shut() }); D.addEventListener('click', e => { if (e.target === D) shut() });
});

// 独立首屏改为滚到识鸟区才启动，快捷键只在题目可见时生效。
(() => {
  const area = $('#quiz'), card = $('.card'), rows = $('.in9'), hint = $('.say p');
  const again = $('.again'), answer = $('[data-skip]'), ring = $('.spot');
  const birds = [
    [ui.quiz[0], 'Linaria cannabina'],
    [ui.quiz[1], 'Linaria flavirostris', ui.clues[0], .513, .392, .098],
    [ui.quiz[2], 'Carpodacus erythrinus', ui.clues[1], .5, .283, .108]
  ];
  let order = [1, 0, 2], state = 'ask', spot, w, x, y;
  const question = hint.textContent;
  again.innerHTML = I.back + ui.again;
  $('.word').innerHTML = [...'Linnet'].map((letter,i) =>
    '<span aria-hidden="true" style="--j:'+i+'">'+letter+'</span>').join('');
  function render() {
    if (cornerObserver) $$(curvedElements,rows).forEach(el=>cornerObserver.unobserve(el));
    rows.innerHTML = order.map((id,i) => {
      const [common,latin] = birds[id];
      return `<button class="opt sq ${id ? '' : 'hit'}" data-id="${id}">
        <span class="white"></span><span class="key sq"><b>${i+1}</b></span>
        <span><span class="nm">${common}</span><span class="la9" lang="la">${latin}</span></span>
        <span class="pc"></span><span class="ok">${id ? '' : I.check}</span></button>`;
    }).join('');
    watchCorners(rows);
  }
  function highlight(id) {
    spot = id;
    ring.classList.remove('on');
    if (!id) return;
    const [, , , a,b,r] = birds[id];
    ring.style.setProperty('--sz', w*r+'px');
    ring.style.translate = (x+a*w)+'px '+(y+b*w*1684/3000)+'px';
    ring.getBoundingClientRect();
    ring.classList.add('on');
  }
  function fit() {
    const W = area.clientWidth, H = area.clientHeight;
    w = Math.max(W * 1.504, H * 1.94);
    x = W * .338 - w * .475;
    y = Math.min(0, H * .49 - w * .56133 * .40);
    // 超宽屏保持头部完整，并避免图片底部露出空白。
    if (W / H > 2.1) {
      w = Math.max(W * 1.18, H * 2.45);
      x = Math.max(W-w, W * .335 - w * .475);
      y = H * .31 - w * .56133 * .283;
    }
    y = cl(y, H - w*1684/3000, 0);
    if (W < 860) {
      w = Math.max(W * 1.16, H * 1.04);
      x = W * .5 - w * .476;
      y = Math.min(0, (H - 430) * .48 - w * .56133 * .38);
    }
    for (const [key,v] of Object.entries({pw:w,px:x,py:y,cl:card.offsetLeft}))
      area.style.setProperty('--'+key,v+'px');
    if (spot) highlight(spot);
  }
  render();
  fit();
  new ResizeObserver(fit).observe(area);
  function light() {
    if (area.classList.contains('go')) return;
    area.classList.add('go');
    const halo = $('.halo');
    if (CALM) return area.classList.add('lit');
    halo.style.opacity = 1;
    run(1320, t => {
      area.style.setProperty('--lx', mix(-300,area.clientWidth+400,sm(t)*.45+t*.55)+'px');
    }, () => { area.classList.add('lit'); halo.style.opacity = 0 });
  }
  const seen = new IntersectionObserver(entries => {
    if (entries.some(e => e.isIntersecting)) { seen.disconnect(); light() }
  }, {rootMargin:'0px 0px -18% 0px'});
  seen.observe(area);
  area.addEventListener('focusin', () => { light(); area.classList.add('lit') });
  function pick(id, reveal=false) {
    if (state !== 'ask') return;
    light();
    area.classList.add('lit');
    const btn = rows.querySelector('[data-id="'+id+'"]');
    if (!btn) return;
    highlight(id);
    if (id) {
      btn.classList.remove('no');
      btn.getBoundingClientRect();
      btn.classList.add('no','out9');
      hint.textContent = birds[id][2];
      return;
    }
    state = 'correct';
    const focusInside = area.contains(document.activeElement);
    hint.textContent = ui.reveal;
    area.classList.add('yes');
    $('.hit .pc').textContent = reveal ? ui.answer : ui.correct;
    if (document.activeElement === answer) $('.hit').focus({preventScroll:true});
    answer.disabled = true;
    setTimeout(() => {
      state = 'named';
      area.classList.add('named');
      again.hidden = false;
      if (focusInside && area.contains(document.activeElement)) again.focus({preventScroll:true});
      rows.inert = true;
    }, CALM ? 0 : 1050);
  }
  rows.addEventListener('click', e => {
    const option = e.target.closest('[data-id]');
    if (option) pick(Number(option.dataset.id));
  });
  answer.onclick = () => pick(0,true);
  again.onclick = () => {
    state = 'ask';
    order.push(order.shift());
    area.classList.remove('named','yes');
    hint.textContent = question;
    rows.inert = false;
    answer.disabled = false;
    again.hidden = true;
    render();
    $('.opt').focus({preventScroll:true});
  };
  addEventListener('keydown', e => {
    if (e.metaKey || e.altKey || e.ctrlKey || e.repeat || !/^[123]$/.test(e.key) ||
        $('dialog[open]') || state !== 'ask' || e.target.closest('input,textarea,select,[contenteditable]')) return;
    const r = area.getBoundingClientRect();
    if (r.top <= innerHeight*.4 && r.bottom >= innerHeight*.6) pick(order[+e.key-1]);
  });
})();

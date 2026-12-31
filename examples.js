// 五张卡片共用示例数据，所有操作只修改当前页面。
(() => {
  const icon=name=>'<svg class="lucide" aria-hidden="true"><use href="#lucide-'+name+'"/></svg>';
  const lang=$('.languages');
  // 只记住用户在菜单里主动选择的语言，访问分享链接不改变偏好。
  lang.addEventListener('click', e => {
    const link = e.target.closest('a[lang]');
    if (!link) return;
    try { localStorage.setItem('linnet.language', link.lang.split('-')[0]); } catch {}
  });
  lang.addEventListener('keydown',e=>{
    if(e.key==='Escape'){lang.open=false;$('summary',lang).focus()}
  });
  document.addEventListener('click',e=>{
    if(!lang.contains(e.target)||e.target.closest('a')) lang.open=false;
  });
  lang.onfocusout=e=>{if(e.relatedTarget && !lang.contains(e.relatedTarget))lang.open=false};

  // 同一天会见到不同的鸟。始终以照片编号查找记录，不通过日期猜是哪张照片。
  const {places}=ui;
  const samples=[
    {no:104,month:11,day:14,pin:0,photo:'sanderling',focus:'40% 35%',stars:5,answer:2},
    {no:105,month:11,day:14,pin:0,photo:'dunlin',focus:'52% 8%',stars:3,answer:1},
    {no:107,month:12,day:5,pin:1,photo:'gadwall',focus:'6% 10%',stars:2,answer:0},
    {no:108,month:12,day:12,pin:2,photo:'grebe',focus:'68% 69%',stars:3,answer:1},
    {no:110,month:12,day:5,pin:1,photo:'kingfisher-a',focus:'23% 8%',stars:4,answer:0}
  ];
  const records=samples.map(r=>{
    const options=ui.ids[r.no];
    return {...r,name:options[r.answer],choices:options.slice(0,3),hint:options[3],flag:-1,pick:-1};
  });
  const byNo=new Map(records.map(r=>[r.no,r]));
  const months=$$('.monthbar button'), dates=$('.dates'), chart=$('.plot');
  const flags=$$('.flags button'),choices=$$('.choices button'),message=$('.identify output');
  let current,activeMonth;
  function button(host,label,click){
    const b=document.createElement('button');
    b.type='button';b.setAttribute('aria-label',label);b.onclick=click;
    host.append(b);return b;
  }
  function selected(nodes,index) {
    nodes.forEach((b,i)=>b.setAttribute('aria-pressed',i===index));
  }
  function cycle(group) {
    const i=group.findIndex(r=>r.no===current.no);
    show(group[(i+1)%group.length].no);
  }
  function calendar(){
    const {month,day}=current;
    if(month!==activeMonth) {
      activeMonth=month;
      $('.monthbar strong').textContent=ui.month(month);
      months[0].disabled=month===11;
      months[1].disabled=month===12;
      dates.replaceChildren();
      for(const label of ui.week){
        const weekday=document.createElement('small');
        weekday.textContent=label;dates.append(weekday);
      }
      const weekday=(new Date(2026,month-1,1).getDay()+6)%7;
      for(let d=1;d<=new Date(2026,month,0).getDate();d++){
        const group=records.filter(v=>v.month===month&&v.day===d);
        const el=group.length?button(dates,ui.date(month,d)+' · '+places[group[0].pin],()=>cycle(group)):
          dates.appendChild(document.createElement('span'));
        if(d===1) el.style.gridColumnStart=weekday+1;
        el.textContent=d;
      }
    }
    $$('.dates button').forEach(b=>b.setAttribute('aria-pressed',+b.textContent===day));
    const sameDay=records.filter(r=>r.month===month&&r.day===day);
    const next=$('.next-bird');
    next.hidden=sameDay.length<2;
    next.onclick=()=>cycle(sameDay);
  }
  months.forEach((b,i)=>b.onclick=()=>show(i?110:104));
  [[77,49],[30,68],[41,26]].forEach(([x,y],pin)=>{
    const group=records.filter(r=>r.pin===pin);
    const b=button($('.pins'),places[pin],()=>cycle(group));
    b.style.left=x+'%';b.style.top=y+'%';b.innerHTML=icon('map-pin');
  });
  const marks=[[8,86],[29,67],[50,54],[71,35],[92,10]];
  records.forEach(({no,name},i)=>{
    const b=button(chart,ui.number(no)+' · '+name,()=>show(no));
    b.style.left=marks[i][0]+'%';b.style.top=marks[i][1]+'%';
  });
  function thumbnail(el){
    // 图鉴里的方形缩略图已裁掉了赤膀鸭的喙。两张卡片都从完整照片按各自宽高取景。
    el.src=new URL('a/'+current.photo+'.webp',assetRoot);
    el.style.objectPosition=current.focus;
    el.alt=current.name;
  }
  function rating(){
    const {flag,stars,name}=current;
    selected(flags,flag);
    const buttons=$$('.stars button');
    selected(buttons,stars-1);
    buttons.forEach((b,i)=>b.classList.toggle('filled',i<stars));
    $('.rating output').textContent=name+' · '+ui.stars(stars)+' · '+ui.flags[flag+1];
    $('.rating output').title=ui.metadata;
    $('.calendar .badges').innerHTML=(flag<0?'':icon(flag?'x':'check'))+(stars?'★ '+stars:'');
  }
  flags.forEach((b,i)=>b.onclick=()=>{current.flag=current.flag===i?-1:i;rating()});
  for(let n=1;n<=5;n++){
    button($('.stars'),ui.stars(n),()=>{current.stars=current.stars===n?0:n;rating()}).innerHTML=icon('star');
  }
  function identify(n) {
    current.pick=n;
    const {name,hint,no}=current;
    const confirmed=n===current.answer;
    selected(choices,n);
    message.replaceChildren();
    if(confirmed){
      message.innerHTML=icon('check')+ui.confirmed(name);
      button(message,ui.reset,()=>identify(-1)).innerHTML=icon('rotate-ccw')+ui.retry;
    } else message.textContent=n<0?ui.pending:hint;
    $('.calendar .species').textContent=name+(confirmed?' ✓':'');
    $('.chart strong').innerHTML=ui.number(no)+' · '+name+(confirmed?' ✓':'')+'<small>'+ui.first(no<107?ui.date(11,14):ui.date(12,5))+'</small>';
    $('.place').textContent=places[current.pin]+' · '+name;
  }
  choices.forEach((b,i)=>b.onclick=()=>identify(i));
  function show(no) {
    current=byNo.get(no);
    const {month,day,pin}=current;
    calendar();
    selected($$('.pins button'),pin);
    selected($$('button',chart),records.findIndex(v=>v.no===no));
    $('.calendar .date').textContent=ui.date(month,day);
    $('.calendar figcaption strong').textContent=places[pin];
    $$('.sample-photo').forEach(el=>{
      thumbnail(el);
      if(!CALM) el.animate([{opacity:.55,scale:1.04},{opacity:1,scale:1}],{duration:325});
    });
    choices.forEach((b,i)=>b.textContent=current.choices[i]);
    rating();
    identify(current.pick);
  }
  $('.visit').onclick=()=>{
    show(110);
    $('#more').scrollIntoView({block:'start'});
    $('.dates button[aria-pressed=true]').focus({preventScroll:true});
  };
  show(110);
})();

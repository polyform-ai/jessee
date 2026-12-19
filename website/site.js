const icons = {
  apple:'<path fill="currentColor" stroke="none" d="M17 1c.2 2.6-2 5.3-4.6 5.2C12.2 3.7 14.4 1.3 17 1ZM20 8c-4 2.3-3 7.5.6 8.7-1 2.4-2.8 6.2-5 6.2-1.4 0-2.1-1-3.8-1-1.6 0-2.4 1-3.7 1C5 23 2 16.3 2 12.7 2 8.9 4.5 6.5 7.7 6.5c1.5 0 3 1.1 4 1.1 1.2 0 2.6-1.2 4.5-1.2 1.4 0 2.9.6 3.8 1.6Z"/>',
  github:'<path fill="currentColor" stroke="none" d="M12 1a11 11 0 00-3.5 21.4c.6.1.8-.3.8-.6v-2.2c-3.1.7-3.8-1.3-3.8-1.3-.5-1.2-1.2-1.6-1.2-1.6-1-.7.1-.7.1-.7 1.1.1 1.7 1.2 1.7 1.2 1 1.7 2.5 1.2 3.2.9.1-.7.4-1.2.7-1.5-2.5-.3-5.1-1.2-5.1-5.5 0-1.2.4-2.2 1.1-3-.1-.2-.5-1.4.1-3 0 0 .9-.3 3.1 1.2a10.8 10.8 0 015.6 0c2.2-1.5 3.1-1.2 3.1-1.2.6 1.6.2 2.8.1 3 .7.8 1.1 1.8 1.1 3 0 4.3-2.6 5.2-5.1 5.5.4.4.8 1.1.8 2.1v3.1c0 .3.2.7.8.6A11 11 0 0012 1Z"/>',
  record:'<circle cx="12" cy="12" r="9"/><circle cx="12" cy="12" r="4" fill="currentColor"/>',
  wifi:'<path d="M2 8a16 16 0 0120 0M6 12a10 10 0 0112 0M9 16a5 5 0 016 0M12 20h.1"/>',
  battery:'<rect x="2" y="6" width="18" height="12" rx="3"/><path d="M22 10v4"/><rect x="5" y="9" width="11" height="6" rx="1" fill="currentColor"/>',
  reset:'<path d="M3 4v7h7M3 11a9 9 0 119 10"/>',
  doc:'<path d="M5 3h9l5 5v13H5zM14 3v6h5M8 13h8M8 17h6"/>',
  camera:'<path d="M3 7h4l2-3h6l2 3h4v13H3z"/><circle cx="12" cy="13" r="4"/>',
  book:'<path d="M4 4v16M9 4v16M14 5l5 15"/>',
  gear:'<circle cx="12" cy="12" r="3"/><path d="M10 3h4l1 3 3-1 2 3-2 3 3 2-2 4-3-1-1 4H9l-1-4-3 1-2-4 3-2-2-3 3-3 2 1z"/>',
  mic:'<rect x="9" y="3" width="6" height="12" rx="3"/><path d="M5 11a7 7 0 0014 0M12 18v3"/>',
  upload:'<path d="M12 16V3M6 9l6-6 6 6M4 14v6h16v-6"/>',
  pen:'<path d="M4 16L16 4a2.8 2.8 0 014 4L8 20l-5 1zM14 6l4 4"/>',
  link:'<path d="M10 14a5 5 0 007 0l3-3a5 5 0 00-7-7l-2 2M14 10a5 5 0 00-7 0l-3 3a5 5 0 007 7l2-2"/>'
};
const icon = name => `<svg aria-hidden="true" width="18" height="18" viewBox="0 0 24 24" stroke="currentColor" stroke-width="1.8" stroke-linejoin="round" stroke-linecap="round" fill="none">${icons[name]}</svg>`;
const el = s => document.querySelector(s);
document.querySelectorAll('[data-icon]').forEach(node => node.innerHTML = icon(node.dataset.icon));
const logo = '<img src="assets/jessee-icon.png" width="32" height="32" alt="">';
const chart = `<div class="chart">
  <div class="chart-header"><b>Store revenue</b><span>Last 30 days ⌄</span></div>
  <strong>$284,620</strong><small>↗ 18.4%</small>
  <svg viewBox="0 0 400 94" aria-label="Example revenue chart trending up" role="img">
    <path d="M0 12H400M0 48H400M0 84H400" stroke="#e6e6f3" stroke-dasharray="4 4"/>
    <path class="trend" d="M0 78L24 61L43 69L68 55L90 56L112 35L125 49L147 42L168 53L194 39L215 46L238 26L250 37L273 34L298 17L322 28L344 22L365 8L386 17L400 9" fill="none" stroke="#6455ed" stroke-width="3" stroke-linejoin="round"/>
    <circle cx="365" cy="8" r="4" fill="#6455ed"/>
  </svg></div>`;
const rows = [
  ['camera','Revenue dashboard','Screenshot','2m ago','screenshot'],
  ['doc','Weekly sales review','Story PDF','18m ago','guide'],
  ['upload','December orders.csv','File upload','1h ago','file'],
  ['doc','Pricing proposal.pdf','Uploaded PDF','Yesterday','file']
];
const recentItems = rows.map(([i,title,type,time,view])=>`<button class="item" data-view="${view}"><i>${icon(i)}</i><span>${title}<small>${type} · ${time}</small></span><b>···</b><strong>${icon(view==='guide'?'doc':'link')} ↗</strong></button>`).join('');
const home = `<div class="popover">
  <div class="apphead">${logo} JesSee <button data-view="guide" aria-label="Open sample guide">${icon('book')}</button><button data-view="settings" aria-label="Preview settings">${icon('gear')}</button></div>
  <button class="start" data-view="record">${icon('record')} Start recording <kbd>⌥⇧S</kbd></button>
  <button class="capture" data-view="screenshot">${icon('camera')} Screenshot <kbd>⌥⇧C</kbd></button>
  <button class="mic" data-view="settings">${icon('mic')} MacBook Pro Microphone ⌄</button>
  <div class="history">Recent <button data-view="library">View Library ↗</button></div>
  ${recentItems}
</div>`;
const back = '<button class="back" data-view="home">‹ Menu</button>';
const panel = el('#panel');
const mockToast = (title,body)=>`<div class="toast">${logo}<div><strong>${title}</strong><span>${body}</span></div></div>`;
let timer;
function view(name){
  clearTimeout(timer);
  let hint = 'Try “Start recording” in the demo';
  let html = home;
  if(name==='record'){
    html=`<div class="recording">${chart}<div class="recbar"><i></i> 00:14 <span class="meter">▂▆▃▇▅</span><button title="Draw · ⌥D" id="draw" aria-label="Draw on chart">${icon('pen')}</button><button id="undo" aria-label="Clear drawing">${icon('reset')}</button><button data-view="working">■ Stop</button></div></div>`;
    hint='Try the pen, then press Stop';
  } else if(name==='working'){
    const phases=['Preparing audio','Transcribing video','Choosing images','Building your story'];
    let step=0;
    el('#hint').textContent='Processing a sample recording';
    function tick(){
      if(step===4){view('guide');return;}
      panel.innerHTML=mockToast(phases[step],'Weekly sales review · '+(++step)+' of 4');
      panel.querySelector('.toast div').insertAdjacentHTML('beforeend',`<progress max="4" value="${step}"></progress>`);
      timer=setTimeout(tick,850);
    }
    tick();return;
  } else if(name==='guide'||name==='screenshot'){
    const guide=name==='guide';
    html=`<div class="mock">${back}<h3>${guide?'Weekly sales review':'Revenue dashboard'}</h3>${guide?'<p>Choose Last 30 days and compare revenue with the previous period.</p>':''}${chart}<a href="#how">Explore a sample guide ↓</a></div>`;
    hint=guide?'Your illustrated guide is ready':'Screenshot preview · No screen access needed';
  } else if(name==='file'){
    html=mockToast('Link copied to clipboard','One-time download link · Demo');
    hint='Simulated upload · No files leave your device';
    timer=setTimeout(()=>view('home'),3600);
  } else if(name==='library'){
    html=`<div class="mock">${back}<h3>Library</h3>${recentItems}</div>`;
    hint='Choose a recent item to preview it';
  } else if(name==='settings'){
    html=`<div class="mock">${back}<h3>Sharing</h3><div class="pref">Finder extension <b>Enabled</b></div><label class="pref">Notify when a link is copied<input type="checkbox" checked></label><label class="pref">Play a sound<input type="checkbox"></label><p>Right-click a file in Finder to copy a one-time download link.</p></div>`;
    hint='Settings preview · Changes stay in this demo';
  }
  panel.innerHTML=html;
  el('#hint').textContent=hint;
}
el('.demo').addEventListener('click',e=>{
  const button=e.target.closest('button');
  if(!button)return;
  if(button.dataset.view)view(button.dataset.view);
  if(button.id==='draw')el('#panel .chart').classList.toggle('drawn');
  if(button.id==='undo')el('#panel .chart').classList.remove('drawn');
});
view('home');
const examples=[
  ['Date filter resets on refresh','Reproduce the issue','Choose Last 30 days, then refresh the dashboard.','The report switches back to 7 days. Keep the selected range after refresh.'],
  ['Weekly sales review','Check the revenue trend','Open Store revenue and select the last 30 days.','Compare this month with the previous period. Flag any unexpected drops in the weekly update.'],
  ['Remember the date range','Keep the filter in the URL','Add the selected date range to the dashboard URL.','A teammate opening the link should see the same chart. Test refresh, back navigation and shared links.']
];
const drafts = examples.map(([title,step,action,result])=>({title,step,action,result,marked:true}));
let reading = false;
function setMode(read){
  reading = read;
  el('.editor').classList.toggle('reading',read);
  el('#read').setAttribute('aria-pressed',String(read));
  el('#edit').setAttribute('aria-pressed',String(!read));
  el('.editor-outer>small').textContent=read
    ? 'Reader view · Select Edit to change the sample'
    : 'Sample guide · Try editing the text or toggling the markup';
  document.querySelectorAll('#sample [data-field]').forEach(node=>{
    node.contentEditable=read?'false':'plaintext-only';
    node.spellcheck=false;
  });
}
function sample(index){
  const draft=drafts[index];
  document.querySelectorAll('[data-example]').forEach(b=>b.setAttribute('aria-pressed',String(Number(b.dataset.example)===index)));
  el('#sample').innerHTML=`<h3 data-field="title"></h3><strong>1. ${draft.step}</strong>
    <p data-field="action"></p><div class="examplechart">${chart}
    <button class="toolbar" aria-label="Toggle chart markup">${icon('pen')} Markup</button></div>
    <span class="source">↗ demo.example / reports / revenue</span><p data-field="result"></p>`;
  document.querySelectorAll('#sample [data-field]').forEach(node=>{
    const key=node.dataset.field;
    node.textContent=draft[key];
    node.oninput=()=>{draft[key]=node.innerText;};
  });
  const draw=()=>{
    el('.examplechart').classList.toggle('marked',draft.marked);
    el('.toolbar').setAttribute('aria-pressed',String(draft.marked));
  };
  el('.toolbar').onclick=()=>{draft.marked=!draft.marked;draw();};
  draw();
  setMode(reading);
}
el('.examples').addEventListener('click',e=>{
  const choice=e.target.closest('button');if(choice)sample(Number(choice.dataset.example));
});
sample(0);
el('#read').onclick=()=>setMode(true);
el('#edit').onclick=()=>setMode(false);
el('#upload').onclick=()=>{
  const success=el('.success');
  if(!success.hidden)return;
  success.hidden=false;
  success.innerHTML=mockToast('Uploading file…','Proposal.pdf');
  setTimeout(()=>{success.innerHTML=mockToast('Link copied to clipboard','One-time download link · Demo')},850);
  setTimeout(()=>{success.hidden=true},3800);
};

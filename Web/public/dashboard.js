// All percentages, predictions and account permissions originate on the server.
const $ = id => document.getElementById(id);
const known = Number.isFinite;
const plans = {max:'Max', pro:'Pro', ultra:'Ultra', 'team-premium':'Team Premium', 'team-standard':'Team Standard', plus:'Plus', 'pro-100':'Pro 100', 'pro-200':'Pro 200', 'pro-500':'Pro 500', 'ultra-5x':'Ultra', 'ultra-20x':'Ultra', unknown:'套餐未知'};
const periods = {'7d':'7 天','5h':'5 小时','fable/7d':'Fable 周'};
const statuses = {auth:'需登录',missing:'暂无数据',estimated:'估算',stale:'读数过期',partial:'部分缺失'};
let selected = 'claude';
let left = false;
const value = n => known(n) ? Math.round(n) + '%' : '—';
const pct = (n, estimated = false) => !known(n) ? '—' : (estimated ? '≈' : '') + value(left ? 100 - n : n);
const two = n => String(n).padStart(2, '0');
const clock = d => `${two(d.getHours())}:${two(d.getMinutes())}`;
function stamp(iso, short = false) {
  if (!iso || !Number.isFinite(Date.parse(iso))) return '—';
  const d = new Date(iso), today = new Date(), tomorrow = new Date();
  tomorrow.setDate(today.getDate() + 1);
  if (d.toDateString() === today.toDateString()) return (short ? '' : '今天 ') + clock(d);
  return (d.toDateString() === tomorrow.toDateString() ? '明天' : `${d.getMonth() + 1}/${d.getDate()}`) + ' ' + clock(d);
}
function el(tag, cls, ...children) {
  const node = document.createElement(tag);
  if (cls) node.className = cls;
  for (const child of children) if (child != null) node.append(child);
  return node;
}
const span = (cls, ...children) => el('span', cls, ...children);
function logo(id) {
  const img = el('img', 'logo ' + id);
  if (['claude','codex','gemini'].includes(id)) img.src = `/${id}.png`; img.alt = '';
  return img;
}
function track(used, tick, cap) {
  const bar = span('track');
  const label = ['原始已用 ' + value(used)];
  function part(name, x) {
    if (!known(x)) return;
    const mark = span(name);
    mark.dataset.at = String(x);
    mark.style.setProperty('--at', Math.max(0,Math.min(100, x)) + '%');
    bar.append(mark);
  }
  part('fill', used); part('tick', tick);
  if (known(tick)) label.push('匀速 ' + value(tick));
  if (known(cap) && cap < 100) { part('cap', cap); label.push('上限 ' + value(cap)); }
  bar.title = label.join(' · ');
  bar.setAttribute('role', 'img'); bar.setAttribute('aria-label', bar.title);
  return bar;
}
function pace(n) {
  if (!known(n)) return span('pace', '—');
  const amount = Math.round(Math.abs(n));
  if (!amount) return span('pace', '±0%');
  const sign = (n > 0) === left ? '−' : '+';
  const badge = span('pace ' + (n > 0 ? 'fast' : 'slow'), `${sign}${amount}%`);
  badge.title = `较匀速预期${n > 0 ? '多用' : '少用'} ${amount} 个百分点`;
  return badge;
}
function button(cls, action, ...children) {
  const node = el('button', cls, ...children);
  node.type = 'button';
  node.onclick = action;
  return node;
}
const planName = plan => (Object.hasOwn(plans, plan) ? plans[plan] : plan) || '套餐未知';
const perspective = () => left ? '剩余' : '已用';
const credits = w => known(w.credits) ? w.credits.toLocaleString('zh-CN', {minimumFractionDigits:2, maximumFractionDigits:2}) : '—';
function pool(p, d, select, view, counts) {
  const node = el(d ? 'button' : 'div', 'pool');
  node.dataset.provider = p.id;
  const reset = p.nextResetAt ? stamp(p.nextResetAt) + ' 重置' : '暂无重置预测';
  const name = span('name', logo(p.id), p.label, d ? span('chev') : null);
  if (d && counts) name.append(span('count', `${d.accounts.length} 个账号`));
  node.append(
    span('line', name, span('pct',pct(p.usedPct, p.estimated))),
    track(p.usedPct, p.expectedUsedPct),
    span('meta', pace(p.paceUsedPp), span('read',stamp(p.observedAt,true) + ' 实测'),
      span('upcoming', reset, known(p.afterUsedPct) ? span('after',' → ', el('strong','',pct(p.afterUsedPct))) : null))
  );
  if (p.status !== 'ok') node.append(span('warning', (d ? statuses[p.status] : p.reason) || '待确认'));
  const block = el('div','block',node);
  if (!d) return block;
  const active = p.id === selected && view !== 'forecast';
  node.setAttribute('aria-pressed', active && view !== 'fable');
  node.setAttribute('aria-controls','accounts');
  node.onclick = () => select(p.id);
  block.classList.toggle('selected', active);
  const f = d.fable;
  if (p.id === 'claude' && (f || known(d.usableFablePct) || d.accounts.some(a => a.windows.some(w => w.period === 'fable/7d')))) {
    const sub = button('submeter', () => select(p.id, 'fable'), 'Fable');
    sub.id = 'fable';
    sub.setAttribute('aria-pressed', view === 'fable');
    if (f) sub.append(track(f.usedPct, f.expectedUsedPct), pace(f.paceUsedPp), el('strong','',pct(f.usedPct, f.estimated)));
    sub.append(span('usable','可用 ' + value(d.usableFablePct)));
    block.append(sub);
  }
  const w = d.wallet;
  if (w) block.append(button('wallet-link', () => select(p.id,'wallet'),
    `${credits(w)} 积分`, span('',`${w.expiries.length} 张重置卡`), span('chev')));
  return block;
}
function windowTrack(w) {
  const tick = known(w?.capPct) && known(w.expectedUsedPct) ? w.capPct * w.expectedUsedPct / 100 : null;
  return track(w?.rawUsedPct, tick, w?.capPct);
}
function account(a, period) {
  const week = a.windows.find(w => w.period === period);
  const plan = planName(a.plan);
  const tier = known(week?.weight) ? `${plan} · ${week.weight}×` : plan;
  const row = el('details','entry',el('summary','columns',
    el('strong','owner',a.label), span('tier',tier),
    span('measurement',windowTrack(week),el('strong','amount',pct(week?.usedPct,week?.estimated))),
    span('when',stamp(week?.resetAt)),span('chev')));
  const more = el('div','expanded',span('read', stamp(a.observedAt,true) + ' 实测'));
  if (!week) more.append(span('warning', '暂无周额度读数'));
  for (const w of a.windows) {
    const line = el('div','window',span('period',periods[w.period] || w.period),windowTrack(w),
      el('strong','amount',pct(w.usedPct, w.estimated)),span('when', w.resetAt ? stamp(w.resetAt) : '重置时间未知'));
    const hints = [];
    if (w.estimated) hints.push('重置后估算');
    if (known(w.capPct) && w.capPct < 100) hints.push(`原始已用 ${value(w.rawUsedPct)} · 上限 ${w.capPct}%`);
    if (known(w.weight) && w.weight !== week?.weight) hints.push(`${w.weight}×`);
    if (hints.length) line.append(span('hint',hints.join(' · ')));
    more.append(line);
  }
  row.append(more);
  return row;
}
function wallet(w) {
  const box = el('details','wallet',el('summary','line',`${credits(w)} 积分`,span('quiet',`重置卡 ${w.expiries.length} 张`,span('chev'))));
  box.id = 'wallet';
  if (w.partial) box.append(el('p','warning','部分账号的积分或卡片信息不完整。'));
  w.expiries.forEach((expiry,i) => box.append(el('div','line',span('',`重置卡 ${i+1}`),span('',expiry ? stamp(expiry) + ' 到期' : '到期时间未知'))));
  return box;
}
function svg(tag, attrs, text) {
  const node = document.createElementNS('http://www.w3.org/2000/svg', tag);
  for (const [key,val] of Object.entries(attrs)) node.setAttribute(key,val);
  if (text) node.textContent = text;
  return node;
}
function trend(p, forecast, open) {
  const title = button('', open, '七天重置预测',span('chev'));
  const head = el('div','line',title);
  const box = el('section','',head);
  box.id = 'trend';
  const start = Date.parse(forecast.generatedAt);
  const day = 86400000;
  const events = forecast.events.filter(e => e.id === p.id);
  if (!known(p.usedPct) || !known(start) || !events.length || events.some(e => !known(e.afterUsedPct) || !known(Date.parse(e.at)))) {
    head.append(span('read','暂无完整预测'));
    return box;
  }
  const end = events[events.length-1].afterUsedPct;
  const range = `${perspective()} · ${pct(p.usedPct,p.estimated)} → ${pct(end)}`;
  head.append(span('read', range));
  const graph = svg('svg',{viewBox:'0 0 650 88', role:'img','aria-label':`${p.label} 七天重置预测，${range}`});
  const y = n => 80 - (left ? 100 - n : n) * .68;
  const x = time => 22 + 604 * (time - start) / (7 * day);
  let path = `M22 ${y(p.usedPct)}`;
  const dots = [];
  for (const e of events) {
    const cx = x(Date.parse(e.at)), cy = y(e.afterUsedPct);
    path += `H${cx}V${cy}`;
    const dot = svg('circle',{cx,cy,r:3.2});
    dot.append(svg('title',{},`${stamp(e.at)} · ${pct(e.afterUsedPct)}`));
    dots.push(dot);
  }
  path += 'H626';
  graph.append(svg('path',{d:path+'V80H22Z',class:'area'}),svg('path',{d:'M22 46H626M22 80H626',class:'guide'}),svg('path',{d:path}),...dots);
  const labels = el('div','line axis');
  for (let i=0; i<=7; i++) {
    const date = new Date(start + i * day);
    labels.append(span('', i ? `${date.getMonth()+1}/${date.getDate()}` : '现在'));
  }
  box.append(graph,labels);
  return box;
}
function showAccounts(d,p,view,forecast,select,preserve,manage) {
  const target = $('accounts');
  target.hidden = !d || view === 'forecast';
  const opened = new Set(preserve ? [...target.querySelectorAll('.entry[open] .owner')].map(n => n.textContent) : []);
  const cards = preserve ? $('wallet')?.open : view === 'wallet';
  target.replaceChildren();
  if (target.hidden) return;
  const fable = view === 'fable';
  const title = el('h2','name',logo(d.id),fable ? 'Fable' : d.label,span('count',fable ? '周额度' : '账号明细'));
  const heading = el('div','line section-title',title);
  if (manage) heading.append(button('quiet', () => manage(d.id),'管理账号'));
  target.append(heading);
  if (d.reason) target.append(el('p','warning',d.reason));
  if (fable) {
    const f = d.fable;
    const info = el('div','expanded',el('strong','','Fable 可用 ' + value(d.usableFablePct)));
    if (f) info.append(el('div','line',span('',`${perspective()} ${pct(f.usedPct,f.estimated)}`),pace(f.paceUsedPp),
      span('read',f.nextResetAt ? `${stamp(f.nextResetAt)} 重置 → ${pct(f.afterUsedPct)}` : '暂无重置预测')));
    target.append(info);
  }
  if (d.wallet) {const item = wallet(d.wallet); item.open = !!cards; target.append(item);}
  const period = fable ? 'fable/7d' : '7d';
  const entries = d.accounts.filter(a => !fable || a.windows.some(w => w.period === period));
  if (entries.length) target.append(el('div','columns labels',span('','账号'),span('','套餐 · 倍率'),span('','周额度'+perspective()),span('when','下次重置')));
  for (const a of entries) {
    const row = account(a,period);
    row.open = opened.has(a.label);
    target.append(row);
  }
  if (!entries.length && !d.reason) target.append(el('p','empty','暂无账号读数'));
  if (!fable) target.append(trend(p,forecast,() => select(selected,'forecast')));
}
function timeline(data, select, all) {
  const pools = new Map(data.summary.pools.map(p => [p.id,p]));
  const before = new Map(data.summary.pools.map(p => [p.id,p.usedPct]));
  $('recent').replaceChildren();
  $('forecast').hidden = !all;
  $('forecast').replaceChildren(el('div','line section-title',el('h2','','七天重置预测'),span('read','按当前用量')));
  if (!data.forecast.events.length) {
    for (const id of ['recent','forecast']) $(id).append(el('p','empty','暂无可预测的重置'));
  }
  for (const e of data.forecast.events) {
    const pool = pools.get(e.id);
    if (!pool) continue;
    for (const id of ['recent','forecast']) {
      if ((id === 'forecast' && !all) || (id === 'recent' && $('recent').childElementCount >= 3)) continue;
      const row = el(data.details[e.id] ? 'button' : 'div','event',el('time','',stamp(e.at)),
        span('vendor',logo(e.id),pool.label),span('jump',pct(before.get(e.id)),' → ',el('strong','',pct(e.afterUsedPct))));
      row.dataset.provider = e.id;
      row.querySelector('time').dateTime = e.at;
      if (data.details[e.id]) row.onclick = () => select(e.id);
      $(id).append(row);
    }
    before.set(e.id,e.afterUsedPct);
  }
}
export function updateNavigation() {
  const active = !$('options').hidden ? 'mobile-settings' :
    $('panels').dataset.view === 'forecast' ? 'calendar' : 'home';
  for (const item of $('navigation').querySelectorAll('button')) {
    item.setAttribute('aria-pressed', item.id === active);
  }
}
export function dashboard(data, mode, lastSync, counts, manage) {
  left = mode === 'left';
  $('last-sync').classList.toggle('off',!!$('notice').textContent);
  $('last-sync').textContent = clock(new Date(lastSync)) + ' 同步';
  for (const b of document.querySelectorAll('[data-mode]')) b.setAttribute('aria-pressed', b.dataset.mode === mode);
  const detail = data.scopes.includes('detail');
  const pools = data.summary.pools;
  if (!data.details[selected]) selected = pools.find(p => data.details[p.id])?.id || 'claude';
  const select = (id, view = 'accounts', preserve = false) => {
    selected = id;
    $('panels').dataset.view = view;
    const calendar = view === 'forecast';
    updateNavigation();
    $('pools').replaceChildren(...pools.map(p => pool(p,data.details[p.id],select,view,counts)));
    const d = data.details[selected];
    showAccounts(d,pools.find(p => p.id === selected),view,data.forecast,select,preserve,data.scopes.includes('manage') ? manage : null);
    timeline(data,select,calendar || !d);
    if (!preserve) $('stage').scrollTop = 0;
  };
  $('home').onclick = $('back').onclick = () => select(selected,'overview');
  $('calendar').onclick = $('more').onclick = () => select(selected,'forecast');
  select(selected,$('panels').dataset.view,true);
  const scope = data.scopes.includes('wallet') ? '明细、积分和重置卡' : detail ? '概览和明细' : '仅概览与预测';
  const info = (key,val) => el('div','line setting',span('',key),span('',val));
  $('device-info').replaceChildren(info('此浏览器',data.device),info('读取权限',scope),info('概览计算',stamp(data.summary.generatedAt)));
  for (const p of pools) $('device-info').append(info(p.label,`实测 ${stamp(p.observedAt,true)} · 检查 ${stamp(p.checkedAt,true)}`));
}

export { el, span, button, logo, planName, periods, stamp };

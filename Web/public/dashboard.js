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
function relative(d, past) {
  const now = new Date();
  if (past) {
    const minutes = Math.floor((now - d) / 60000);
    if (minutes < 1) return '刚刚';
    if (minutes < 60) return `${minutes} 分钟前`;
    if (minutes < 1440) return `${Math.floor(minutes/60)} 小时前`;
    return `${Math.floor(minutes/1440)} 天前`;
  }
  // Compare local calendar dates even when a daylight-saving change shortens a day.
  const midnight = date => Date.UTC(date.getFullYear(),date.getMonth(),date.getDate());
  const days = (midnight(d) - midnight(now)) / 86400000;
  const day = ['今天','明天','后天'][days] ||
    (days >= 3 && days <= 7 ? `${days} 天后` : `${d.getMonth()+1}/${d.getDate()}`);
  return `${day} ${d.getHours()}:${two(d.getMinutes())}`;
}
function moment(iso, past = false) {
  if (!iso || !known(Date.parse(iso))) return '—';
  const d = new Date(iso);
  const node = el('time',past ? 'age' : '',relative(d,past));
  node.dateTime = iso;
  node.title = `${d.getFullYear()}-${two(d.getMonth()+1)}-${two(d.getDate())} ` +
    `${two(d.getHours())}:${two(d.getMinutes())}:${two(d.getSeconds())}`;
  return node;
}
// Keep ages current between syncs without replacing open rows or focused controls.
setInterval(() => {
  if (document.hidden) return;
  for (const node of document.querySelectorAll('#board time, #last-sync time')) {
    const next = relative(new Date(node.dateTime),node.classList.contains('age'));
    if (node.textContent !== next) node.textContent = next;
  }
},60000);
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
  const sign = (n > 0) === left ? '-' : '+';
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
function recovery(n) {
  return known(n) ? (left ? '+' : '-') + value(n) : '—';
}
function upcoming(p) {
  if (!p.nextResetAt) return span('upcoming','暂无重置预测');
  return span('upcoming',moment(p.nextResetAt),' 重置',
    known(p.recoveryPp) ? el('strong','gain',' ' + recovery(p.recoveryPp)) : null);
}
function quota(p) {
  return span('quota',el('small','',perspective()),' ',span('pct',pct(p.usedPct,p.estimated)));
}
function fableMeter(target, d) {
  const f = d.fable;
  const name = span('name','Fable',span('usable','可用 ' + value(d.usableFablePct)));
  target.append(span('line',name,f ? quota(f) : null));
  if (f) target.append(track(f.usedPct,f.expectedUsedPct),span('meta',pace(f.paceUsedPp),upcoming(f)));
  return target;
}
function pool(p, d, select, view, counts) {
  const node = el(d ? 'button' : 'div', 'pool');
  node.dataset.provider = p.id;
  const name = span('name', logo(p.id), p.label, d ? span('chev') : null);
  if (d && counts) name.append(span('count', `${d.accounts.length} 个账号`));
  node.append(
    span('line',name,quota(p)),
    track(p.usedPct, p.expectedUsedPct),
    span('meta', pace(p.paceUsedPp), span('read',moment(p.observedAt,true),' 实测'),
      upcoming(p))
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
    const sub = button('submeter', () => select(p.id, 'fable'));
    sub.id = 'fable';
    sub.setAttribute('aria-pressed', view === 'fable');
    block.append(fableMeter(sub,d));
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
const owner = a => a.email?.trim() || a.label;
function account(a, period) {
  const week = a.windows.find(w => w.period === period);
  const plan = planName(a.plan);
  const tier = known(week?.weight) ? `${plan} · ${week.weight}×` : plan;
  const row = el('details','entry',el('summary','columns',
    el('strong','owner',owner(a)), span('tier',tier),
    span('measurement',windowTrack(week),el('strong','amount',pct(week?.usedPct,week?.estimated))),
    span('when',moment(week?.resetAt)),span('chev')));
  const more = el('div','expanded',span('read', moment(a.observedAt,true),' 实测'));
  if (!week) more.append(span('warning', '暂无周额度读数'));
  for (const w of a.windows) {
    const line = el('div','window',span('period',periods[w.period] || w.period),windowTrack(w),
      el('strong','amount',pct(w.usedPct, w.estimated)),span('when', w.resetAt ? moment(w.resetAt) : '重置时间未知'));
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
  w.expiries.forEach((expiry,i) => box.append(el('div','line',span('',`重置卡 ${i+1}`),expiry ? span('',moment(expiry),' 到期') : '到期时间未知')));
  return box;
}
function showAccounts(d,view,preserve) {
  const target = $('accounts');
  target.hidden = !d || view === 'forecast';
  const opened = new Set(preserve ? [...target.querySelectorAll('.entry[open] .owner')].map(n => n.textContent) : []);
  const cards = preserve ? $('wallet')?.open : view === 'wallet';
  target.replaceChildren();
  if (target.hidden) return;
  const fable = view === 'fable';
  const title = el('h2','name',logo(d.id),fable ? 'Fable' : d.label,span('count',fable ? '周额度' : '账号明细'));
  target.append(el('div','line section-title',title));
  if (d.reason) target.append(el('p','warning',d.reason));
  if (fable) target.append(fableMeter(el('div','submeter expanded'),d));
  if (d.wallet) {const item = wallet(d.wallet); item.open = !!cards; target.append(item);}
  const period = fable ? 'fable/7d' : '7d';
  const entries = d.accounts.filter(a => !fable || a.windows.some(w => w.period === period));
  if (entries.length) target.append(el('div','columns labels',span('','账号 · 套餐'),span('','周额度'+perspective()),span('when','下次重置')));
  for (const a of entries) {
    const row = account(a,period);
    row.open = opened.has(owner(a));
    target.append(row);
  }
  if (!entries.length && !d.reason) target.append(el('p','empty','暂无账号读数'));
}
function timeline(data, select, all) {
  const pools = new Map(data.summary.pools.map(p => [p.id,p]));
  function populate(target, events) {
    if (!events.length) return target.append(el('p','empty','暂无可预测的重置'));
    const list = el('ol','events');
    for (const event of events) {
      const pool = pools.get(event.id);
      if (!pool) continue;
      const row = data.details[event.id] ? button('event',() => select(event.id)) : el('div','event');
      row.append(moment(event.at),span('vendor',logo(event.id),pool.label),
        el('strong','gain',recovery(event.recoveryPp)));
      list.append(el('li','',row));
    }
    target.append(list);
  }
  const events = data.forecast.events;
  $('recent').replaceChildren();
  populate($('recent'),events.slice(0,3));
  $('forecast').hidden = !all;
  $('forecast').replaceChildren();
  if (all) {
    $('forecast').append(el('div','line section-title',el('h2','','七天重置预测'),span('read','按当前用量')));
    populate($('forecast'),events);
  }
}
export function updateNavigation() {
  const active = !$('options').hidden ? 'mobile-settings' :
    $('panels').dataset.view === 'forecast' ? 'calendar' : 'home';
  for (const item of $('navigation').querySelectorAll('button')) {
    item.setAttribute('aria-pressed', item.id === active);
  }
}
export function dashboard(data, mode, lastSync, counts) {
  left = mode === 'left';
  $('last-sync').classList.toggle('off',!!$('notice').textContent);
  $('last-sync').replaceChildren(moment(new Date(lastSync).toISOString(),true),' 同步');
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
    showAccounts(d,view,preserve);
    timeline(data,select,calendar || !d);
    if (!preserve) $('stage').scrollTop = 0;
  };
  $('home').onclick = $('back').onclick = () => select(selected,'overview');
  $('calendar').onclick = $('more').onclick = () => select(selected,'forecast');
  select(selected,$('panels').dataset.view,true);
  const scope = data.scopes.includes('wallet') ? '明细、积分和重置卡' : detail ? '概览和明细' : '仅概览与预测';
  const info = (key,...val) => el('div','line setting',span('',key),span('',...val));
  $('device-info').replaceChildren(info('此浏览器',data.device),info('读取权限',scope),info('概览计算',moment(data.summary.generatedAt,true)));
  for (const p of pools) $('device-info').append(info(p.label,'实测 ',moment(p.observedAt,true),' · 检查 ',moment(p.checkedAt,true)));
}

export { el, span, button, logo };

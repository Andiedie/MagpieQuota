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
  if (!iso) return '—';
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
  img.src = `/${id}.png`; img.alt = '';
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
  if (!known(n)) return span('pace', '配速未知');
  const amount = Math.round(Math.abs(n));
  if (!amount) return span('pace', '匀速');
  const sign = (n > 0) === left ? '−' : '+';
  const text = n > 0 ? '偏快' : '富余';
  const badge = span('pace ' + (n > 0 ? 'fast' : 'slow'), `${text} ${sign}${amount}`);
  badge.title = `较匀速预期${n > 0 ? '多用' : '少用'} ${amount} 个百分点`;
  return badge;
}
function pool(p, interactive, select) {
  const node = el(interactive ? 'button' : 'div', 'pool panel');
  node.dataset.provider = p.id;
  const reset = p.nextResetAt ? `${stamp(p.nextResetAt)} 重置` : '暂无重置预测';
  node.append(
    span('line', span('name', logo(p.id), p.label), p.status !== 'ok' ? span('flag', statuses[p.status] || '待确认') : span('read', stamp(p.observedAt,true) + ' 实测')),
    span('metric', span('pct',pct(p.usedPct, p.estimated)),pace(p.paceUsedPp)),
    track(p.usedPct, p.expectedUsedPct),
    span('line upcoming',span('',reset),known(p.afterUsedPct) ? span('after','→ ' + pct(p.afterUsedPct)) : null)
  );
  if (interactive) {
    node.setAttribute('aria-pressed', p.id === selected);
    node.setAttribute('aria-controls','accounts');
    node.onclick = () => select(p.id);
  } else if (p.reason) node.append(span('warning',p.reason));
  return node;
}
function account(a) {
  const week = a.windows.find(w => w.period === '7d');
  const plan = (Object.hasOwn(plans, a.plan) ? plans[a.plan] : a.plan) || '套餐未知';
  const tier = known(week?.weight) ? `${plan} · ${week.weight}×` : plan;
  const row = el('article','entry',el('div','line',el('div','id',el('strong','',a.label),span('tier',tier)),span('read',stamp(a.observedAt,true)+' 实测')));
  if (!a.windows.length) row.append(span('muted','暂无额度窗口'));
  for (const w of a.windows) {
    const tick = known(w.capPct) && known(w.expectedUsedPct) ? w.capPct * w.expectedUsedPct / 100 : null;
    const name = periods[w.period] || w.period;
    const line = el('div','window',span('period',name),track(w.rawUsedPct, tick, w.capPct),
      el('strong','amount',pct(w.usedPct, w.estimated)),span('when', w.resetAt ? stamp(w.resetAt) + ' 重置' : '重置时间未知'));
    const hints = [];
    if (w.estimated) hints.push('重置后估算');
    if (known(w.capPct) && w.capPct < 100) hints.push(`原始已用 ${value(w.rawUsedPct)} · 上限 ${value(w.capPct)}`);
    if (w.period === 'fable/7d' && known(w.weight)) hints.push(`Fable ${w.weight}×`);
    row.append(line);
    if (hints.length) row.append(el('div','hint', hints.join(' · ')));
  }
  return row;
}
function wallet(w) {
  const amounts = known(w.credits) ? w.credits.toLocaleString('zh-CN',{maximumFractionDigits:2}) : '—';
  const box = el('details','wallet',el('summary','',`积分 ${amounts}　重置卡 ${w.expiries.length} 张`));
  box.id = 'wallet';
  if (w.partial) box.append(el('p','warning','部分账号的积分或卡片信息不完整。'));
  w.expiries.forEach((expiry,i) => box.append(el('div','line',span('',`重置卡 ${i+1}`),span('',expiry ? stamp(expiry) + ' 到期' : '到期时间未知'))));
  return box;
}
function showAccounts(d, preserve) {
  const target = $('accounts');
  target.hidden = !d;
  if (!d) { target.replaceChildren(); return; }
  const walletOpen = preserve && $('wallet')?.open;
  const title = el('div','line section-title', el('h2','',d.label + ' 账号'),span('count',`${d.accounts.length} 个账号`));
  target.replaceChildren(title);
  if (d.reason) target.append(el('p','warning note',d.reason));
  if (known(d.usableFablePct)) target.append(el('p','note','Fable 实际可用 ' + value(d.usableFablePct) + '，已计入通用周额度限制。'));
  if (d.wallet) { const item = wallet(d.wallet); item.open = !!walletOpen; target.append(item); }
  if (d.accounts.length) {
    const hints = span('legend',span('marker','匀速'),span('marker limit','自设上限'));
    target.append(el('div','line labels',span('',left ? '剩余比例 · 进度条显示已用' : '已用比例'),hints));
    target.append(...d.accounts.map(account));
  }
  target.append(el('div','source',`最早实测 ${stamp(d.observedAt)}　采集检查 ${stamp(d.checkedAt)}`));
}
function forecast(data) {
  const timeline = $('forecast');
  const pools = new Map(data.summary.pools.map(p => [p.id,p]));
  const before = new Map(data.summary.pools.map(p => [p.id,p.usedPct]));
  const events = data.forecast.events;
  timeline.replaceChildren(el('div','line section-title',el('h2','','未来七天重置'),span('count',`${events.length} 次`)),el('p','caption',`假设没有新增消耗，预计${left ? '剩余' : '已用'}比例变化`));
  if (!events.length) timeline.append(el('p','empty','暂无可预测的重置。'));
  for (const e of events) {
    const after = span('jump',span('',pct(before.get(e.id))),span('arrow','→'),el('strong','',pct(e.afterUsedPct)));
    const row = el('div','event',span('vendor',logo(e.id),pools.get(e.id).label),el('time','',stamp(e.at)),after);
    row.dataset.provider = e.id;
    row.querySelector('time').dateTime = e.at;
    timeline.append(row);
    before.set(e.id,e.afterUsedPct);
  }
}
export function dashboard(data, mode, lastSync) {
  left = mode === 'left';
  $('last-sync').classList.toggle('off',!!$('notice').textContent);
  $('last-sync').textContent = clock(new Date(lastSync)) + ' 同步';
  for (const b of document.querySelectorAll('[data-mode]')) b.setAttribute('aria-pressed', b.dataset.mode === mode);
  const detail = data.scopes.includes('detail');
  $('panels').classList.toggle('summary', !detail);
  const select = id => {
    selected = id;
    for (const b of $('pools').children) b.setAttribute('aria-pressed',b.dataset.provider === id);
    showAccounts(data.details[id], false);
    if (matchMedia('(max-width: 760px)').matches) $('accounts').scrollIntoView({block:'start'});
  };
  $('pools').replaceChildren(...data.summary.pools.map(p => pool(p,detail,select)));
  showAccounts(data.details[selected],true);
  forecast(data);
  const scope = data.scopes.includes('wallet') ? '明细、积分和重置卡' : detail ? '概览和明细' : '仅概览与预测';
  const info = (key,val) => el('div','line setting',span('',key),span('',val));
  $('device-info').replaceChildren(info('此浏览器',data.device),info('读取权限',scope),info('概览计算',stamp(data.summary.generatedAt)));
  for (const p of data.summary.pools) $('device-info').append(info(p.label,`实测 ${stamp(p.observedAt,true)} · 检查 ${stamp(p.checkedAt,true)}`));
}

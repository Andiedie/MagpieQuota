import { dashboard } from './dashboard.js';

const $ = id => document.getElementById(id);
const all = selector => document.querySelectorAll(selector);
if ('serviceWorker' in navigator) {
  navigator.serviceWorker.register('/sw.js').catch(() => {
    $('install-guide').querySelector('.muted').textContent = '浏览器暂时无法安装离线界面，仍可联网使用。';
  });
}
const systemTheme = matchMedia('(prefers-color-scheme: dark)');
function pref(key, fallback) {
  try { return localStorage.getItem('qp.' + key) || fallback; } catch { return fallback; }
}
function remember(key, value) {
  try { localStorage.setItem('qp.' + key, value); } catch { /* Private mode may block storage. */ }
}
let theme = pref('theme', 'auto');
let mode = pref('mode', 'used');
let data, lastSync, next, pending, installPrompt;
const channel = window.BroadcastChannel ? new BroadcastChannel('qp-session') : null;
if (matchMedia('(display-mode: standalone)').matches || navigator.standalone) {
  for (const b of all('.install-help')) b.hidden = true;
}

function applyTheme() {
  const dark = theme === 'dark' || (theme === 'auto' && systemTheme.matches);
  document.documentElement.classList.toggle('dark', dark);
  document.querySelector('meta[name="theme-color"]').content = dark ? '#101a20' : '#f3f6f6';
  for (const b of all('[data-theme]')) b.setAttribute('aria-pressed', b.dataset.theme === theme);
}
applyTheme();
systemTheme.addEventListener('change', applyTheme);
for (const b of all('[data-theme]')) b.onclick = () => {
  theme = b.dataset.theme;
  remember('theme', theme);
  applyTheme();
};

// The pairing panel uses the same mint markers as the app icon.
function drawLines() {
  const svg = $('waves');
  for (let i = 0; i < 40; i++) {
    const line = document.createElementNS(svg.namespaceURI, 'path');
    const y = 89 + i * 4.7;
    line.setAttribute('d', `M-50 ${y} C70 ${y + 90} 122 ${y - 28} 202 ${y - 55} S317 ${y + 35 - i * 3.5} 420 ${y - 61 - i * 2.25}`);
    line.setAttribute('fill', 'none');
    line.setAttribute('stroke', '#85ebd7');
    line.setAttribute('stroke-opacity', i % 14 === 4 ? '0.98' : String(0.12 + 0.3 * Math.sin(Math.PI * i / 40)));
    line.setAttribute('stroke-width', i % 14 === 4 ? '1.8' : '0.85');
    svg.append(line);
    if (i % 14 === 4) {
      const p = line.getPointAtLength(line.getTotalLength() * (i === 4 ? .53 : i === 18 ? .33 : .69));
      const dot = document.createElementNS(svg.namespaceURI, 'circle');
      dot.setAttribute('cx', p.x); dot.setAttribute('cy', p.y); dot.setAttribute('r', 5);
      dot.setAttribute('stroke', '#183440'); dot.setAttribute('stroke-width', 2);
      dot.setAttribute('fill', '#acf8e8'); svg.append(dot);
    }
  }
}
function show(id) {
  for (const name of ['pair', 'loading', 'board']) $(name).hidden = name !== id;
  if (id === 'pair' && !$('waves').firstChild) drawLines();
}
$('server').value = location.origin;
const device = /iPad/.test(navigator.userAgent) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1) ? 'Web iPad' : /iPhone/.test(navigator.userAgent) ? 'Web iPhone' : /Android/.test(navigator.userAgent) ? 'Web Android' : /Mac/.test(navigator.platform) ? 'Web Mac' : 'Web 浏览器';

async function request(path, body, controller = new AbortController()) {
  const deadline = setTimeout(() => controller.abort(), 18000);
  try {
    const options = {headers:{'X-QuotaPace':'web'}, credentials:'same-origin', redirect:'error', cache:'no-store', signal:controller.signal};
    if (body) {
      options.method = 'POST';
      options.headers['Content-Type'] = 'application/json';
      options.body = JSON.stringify(body);
    }
    const res = await fetch('/web/' + path, options);
    if (!res.ok) throw Object.assign(new Error('HTTP ' + res.status), {status:res.status});
    return await res.json();
  } finally { clearTimeout(deadline); }
}
function reset(message = '') {
  pending?.abort(); pending = null; clearTimeout(next);
  data = null; lastSync = null;
  for (const id of ['pools','accounts','forecast','device-info','notice','exit-error','last-sync']) $(id).replaceChildren();
  for (const dlg of all('dialog[open]')) dlg.close();
  $('token').value = ''; $('pair-error').textContent = message;
  $('refresh').disabled = false;
  show('pair');
}
async function sync(paired = false) {
  if (pending) return;
  const controller = new AbortController();
  pending = controller;
  $('refresh').disabled = true;
  clearTimeout(next);
  try {
    const result = await request('data', null, controller);
    if (controller !== pending) return;
    if (result.summary?.schemaVersion !== 1 || !Array.isArray(result.summary.pools) || !Array.isArray(result.forecast?.events)) throw Error('Invalid snapshot');
    data = result; lastSync = Date.now();
    $('notice').textContent = '';
    render(); show('board');
  } catch (error) {
    if (controller !== pending) return;
    if (error.status === 401) {
      reset(paired ? '无法保持登录，请允许此网站使用 Cookie。' : data ? '此浏览器的授权已失效，请重新连接。' : '');
    } else if (data) {
      $('notice').textContent = '暂时无法同步，当前显示上次成功读取的额度。';
      $('last-sync').classList.add('off');
    } else {
      reset('暂时无法连接，恢复网络后请重新加载。');
      $('connect').textContent = '重新连接'; $('connect').dataset.retry = 'yes';
    }
  } finally {
    if (controller === pending) {
      pending = null; $('refresh').disabled = false;
      if (data) schedule();
    }
  }
}
$('pair-form').onsubmit = async event => {
  event.preventDefault();
  if ($('connect').dataset.retry) { location.reload(); return; }
  const fail = msg => { $('pair-error').textContent = msg; };
  const address = $('server').value.trim();
  let url;
  try { url = new URL(address); } catch {}
  if (!url || !/^https:\/\/[^/\\?#@\s]+\/?$/i.test(address) || url.protocol !== 'https:' || url.username || url.password) {
    return fail('请输入 HTTPS 服务器根地址，如 https://quota.example.com');
  }
  if (url.origin !== location.origin) {
    // Each installation owns its login cookie. Never forward a secret between sites.
    $('token').value = '';
    const link = document.createElement('a');
    link.href = url.origin + '/';
    link.textContent = url.host;
    link.rel = 'noreferrer';
    $('pair-error').replaceChildren('请打开 ', link, ' 并在该站输入 Token。');
    return;
  }
  const token = $('token').value.trim();
  if (!/^[!-~]{1,256}$/.test(token)) return fail('请粘贴完整的 Token，检查是否含有空格。');
  fail(''); $('connect').disabled = true;
  try {
    $('token').value = '';
    await request('pair', {token, device});
    await sync(true);
    channel?.postMessage('changed');
  } catch (error) {
    if (error.status === 409) await sync();
    else fail(error.status === 401 ? 'Token 无效，请检查大小写或联系服务器管理员。' : '连接未完成，请检查网络后重试。');
  } finally { $('connect').disabled = false; }
};
$('settings').onclick = () => $('options').showModal();
$('refresh').onclick = () => sync();
for (const b of all('.dismiss')) b.onclick = () => b.closest('dialog').close();
for (const b of all('.install-help')) b.onclick = () => $('install-guide').showModal();
window.addEventListener('beforeinstallprompt', event => {
  event.preventDefault(); installPrompt = event; $('install-app').hidden = false;
});
$('install-app').onclick = async () => {
  if (installPrompt) await installPrompt.prompt();
  installPrompt = null; $('install-app').hidden = true;
};
$('logout').onclick = async () => {
  $('logout').disabled = true;
  try {
    await request('logout', {deviceId:data.deviceId});
    reset(); channel?.postMessage('logout');
  } catch (error) {
    if (error.status === 409) { reset(); await sync(); }
    else $('exit-error').textContent = '无法撤销授权，请联网后再试。';
  } finally { $('logout').disabled = false; }
};
if (channel) channel.onmessage = event => {
  reset();
  if (event.data === 'changed') sync();
};
function render() {
  dashboard(data, mode, lastSync);
}
for (const b of all('[data-mode]')) b.onclick = () => {
  mode = b.dataset.mode;
  remember('mode',mode);
  render();
};
function schedule() {
  clearTimeout(next);
  if (document.hidden) return;
  const failed = !!$('notice').textContent;
  const times = data.forecast.events.map(e => Date.parse(e.at));
  for (const d of Object.values(data.details)) for (const a of d.accounts) {
    for (const w of a.windows) if (w.resetAt) times.push(Date.parse(w.resetAt));
  }
  const first = Math.min(...times.filter(t => t > Date.parse(data.summary.generatedAt)));
  const untilReset = first - Date.parse(data.summary.generatedAt) + 2000;
  next = setTimeout(() => sync(), failed ? 60000 : Math.max(3000, Math.min(600000, untilReset)));
}
document.addEventListener('visibilitychange', () => {
  if (document.hidden) clearTimeout(next);
  else if (data) sync();
});
window.addEventListener('online', () => { if (data) sync(); else if ($('connect').dataset.retry) location.reload(); });
window.addEventListener('pageshow', e => { if (e.persisted) { reset(); sync(); } });
sync();

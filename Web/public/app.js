import { dashboard, resetNavigation } from './dashboard.js';
import { settings } from './settings.js';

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
$('counts').checked = pref('showCount','true') !== 'false';
const pollTime = 10 * 60000;
$('host').textContent = location.origin;
let data, lastSync, next, pending, installPrompt;
const channel = window.BroadcastChannel ? new BroadcastChannel('qp-session') : null;
if (matchMedia('(display-mode: standalone)').matches || navigator.standalone) {
  for (const b of all('.install-help')) b.hidden = true;
}

function applyTheme() {
  const dark = theme === 'dark' || (theme === 'auto' && systemTheme.matches);
  document.documentElement.classList.toggle('dark', dark);
  document.querySelector('meta[name="theme-color"]').content = dark ? '#1c1d20' : '#ffffff';
  for (const b of all('[data-theme]')) b.setAttribute('aria-pressed', b.dataset.theme === theme);
}
applyTheme();
systemTheme.addEventListener('change', applyTheme);
for (const b of all('[data-theme]')) b.onclick = () => {
  theme = b.dataset.theme;
  remember('theme', theme);
  applyTheme();
};

function show(id) {
  for (const name of ['pair', 'board']) $(name).hidden = name !== id;
  $('loading').setAttribute('aria-hidden', id !== 'loading');
  $('tools').hidden = id !== 'board' || !$('options').hidden;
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
    if (res.status === 403) {
      // Only recognized error codes affect copy. Never display raw server errors.
      const code = (await res.json().catch(() => null))?.error;
      const message = code === 'same_origin_required' ? '服务器拒绝了网页请求，请核对站点地址和同源配置。' :
        path === 'settings' && code === 'read_only' ? '此连接只读，可更改本机显示。' :
        path === 'settings' ? '此连接没有管理权限，可更改本机显示。' :
        path === 'data' ? '此连接没有查看额度的权限，请联系服务器管理员。' :
        '没有执行此操作的权限，请联系服务器管理员。';
      throw Object.assign(new Error(message), {status:403});
    }
    if (!res.ok) throw Object.assign(new Error('HTTP ' + res.status), {status:res.status});
    return await res.json();
  } finally { clearTimeout(deadline); }
}
function reset(message = '', screen = 'pair') {
  pending?.abort(); pending = null; clearTimeout(next);
  options.close();
  data = null; lastSync = null;
  resetNavigation();
  $('panels').dataset.view = 'overview';
  $('home').onclick = $('calendar').onclick = $('more').onclick = $('back').onclick = null;
  for (const id of ['pools','accounts','forecast','recent','notice','exit-error','last-sync']) $(id).replaceChildren();
  for (const dlg of all('dialog[open]')) dlg.close();
  $('token').value = ''; $('pair-error').textContent = message;
  $('refresh').disabled = false;
  if ($('connect').dataset.retry) {
    delete $('connect').dataset.retry;
    $('connect').querySelector('span').textContent = '连接服务器';
  }
  show(screen);
}
// Clear the previous account before revalidating a restored or replaced session.
function reconnect() {
  reset('', 'loading');
  return sync();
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
    if (data && data.deviceId !== result.deviceId) return reconnect();
    data = result; lastSync = Date.now();
    $('notice').textContent = '';
    render(); show('board');
  } catch (error) {
    if (controller !== pending) return;
    if (error.status === 401) {
      reset(paired ? '无法保持登录，请允许此网站使用 Cookie。' : data ? '此浏览器的授权已失效，请重新连接。' : '');
    } else if (error.status === 403) {
      reset(error.message);
    } else if (data) {
      $('notice').replaceChildren('暂时无法同步，沿用上次成功读取的额度（',
        $('last-sync').querySelector('time').cloneNode(true),'）。');
      $('last-sync').classList.add('off');
    } else {
      reset('暂时无法连接，恢复网络后请重新加载。');
      $('connect').querySelector('span').textContent = '重新连接'; $('connect').dataset.retry = 'yes';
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
  $('connect').setAttribute('aria-busy', 'true');
  try {
    $('token').value = '';
    await request('pair', {token, device});
    await sync(true);
    channel?.postMessage('changed');
  } catch (error) {
    if (error.status === 409) await sync();
    else if (error.status === 403) fail(error.message);
    else fail(error.status === 401 ? 'Token 无效，请检查大小写或联系服务器管理员。' : '连接未完成，请检查网络后重试。');
  } finally {
    $('connect').disabled = false;
    $('connect').removeAttribute('aria-busy');
  }
};
function syncAfterSave() {
  // A previous snapshot can predate a completed edit. Only its replacement may render.
  pending?.abort();
  pending = null;
  return sync();
}
const options = settings(request,reset,syncAfterSave,() => data);
$('mobile-settings').onclick = $('settings').onclick = () => options.open();
const closeSettings = $('close-settings');
closeSettings.onclick = () => {
  options.close();
  ($('settings').offsetWidth ? $('settings') : $('mobile-settings')).focus();
};
document.addEventListener('keydown', event => {
  if (event.key !== 'Escape' || event.isComposing || event.defaultPrevented ||
      closeSettings.hidden || closeSettings.disabled || document.querySelector('dialog[open]')) return;
  event.preventDefault();
  closeSettings.click();
});
$('counts').onchange = () => {
  remember('showCount', String($('counts').checked));
  render();
};
$('refresh').onclick = () => sync();
for (const b of all('.dismiss')) b.onclick = () => b.closest('dialog').close();
for (const b of all('.install-help')) b.onclick = () => $('install-guide').showModal();
for (const b of all('.about')) b.onclick = () => $('about').showModal();
window.addEventListener('beforeinstallprompt', event => {
  event.preventDefault(); installPrompt = event; $('install-app').hidden = false;
});
$('install-app').onclick = async () => {
  if (installPrompt) await installPrompt.prompt();
  installPrompt = null; $('install-app').hidden = true;
};
const logoutDialog = $('logout-dialog');
const confirmLogout = $('confirm-logout');
const cancelLogout = logoutDialog.querySelector('.dismiss');
$('logout').onclick = () => {
  $('exit-error').textContent = '';
  logoutDialog.showModal();
};
logoutDialog.oncancel = event => {
  if (confirmLogout.disabled) event.preventDefault();
};
confirmLogout.onclick = async () => {
  const deviceId = data.deviceId;
  confirmLogout.disabled = cancelLogout.disabled = true;
  $('exit-error').textContent = '';
  try {
    const result = await request('logout', {deviceId});
    if (data?.deviceId !== deviceId) return;
    if (result.disconnected !== true) throw Error('Logout not confirmed');
    reset(); channel?.postMessage('logout');
  } catch (error) {
    if (data?.deviceId !== deviceId) return;
    if (error.status === 409) await reconnect();
    else if (error.status === 401) reset('此浏览器的授权已失效，请重新连接。');
    else $('exit-error').textContent = error.status === 403 ? error.message : '未能确认退出，请检查网络后重试。';
  } finally {
    confirmLogout.disabled = cancelLogout.disabled = false;
    if (logoutDialog.open) cancelLogout.focus();
  }
};
if (channel) channel.onmessage = event => {
  if (event.data === 'changed') reconnect();
  else reset();
};
function render() {
  dashboard(data, mode, lastSync, $('counts').checked);
  for (const id of ['calendar','home']) {
    const navigate = $(id).onclick;
    $(id).onclick = () => { options.close(); navigate(); };
  }
}
const perspectives = all('#device [data-mode]');
for (const b of perspectives) {
  b.setAttribute('aria-pressed', b.dataset.mode === mode);
  b.onclick = () => {
    mode = b.dataset.mode;
    remember('mode',mode);
    for (const item of perspectives) item.setAttribute('aria-pressed', item === b);
    render();
  };
}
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
  next = setTimeout(() => sync(), failed ? 60000 : Math.max(3000, Math.min(pollTime, untilReset)));
}
document.addEventListener('visibilitychange', () => {
  if (document.hidden) clearTimeout(next);
  else if (data) sync();
});
window.addEventListener('online', () => { if (data) sync(); else if ($('connect').dataset.retry) location.reload(); });
window.addEventListener('pageshow', e => { if (e.persisted) reconnect(); });
sync();

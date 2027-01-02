// Internal-page tests. Each page runs in a frame of its own: its real HTML,
// page module and client, with the native bridge replaced by a handler that
// each test supplies. Real WebKit loading of origami:// pages, their CSP and
// the bridge's authorization are covered by the native tests.
import { test, assert, afterEach, watch } from '/test/harness.js';
import { settingsFixture, historyItem, extensionFixture, extensionsFixture } from './fixtures.js';

const tick = () => new Promise(resolve => setTimeout(resolve, 0));
const list = elements => [...elements];
/** A click with Shift held, which checks or unchecks the range up to it. */
const shiftClick = element => element.dispatchEvent(new MouseEvent('click', { shiftKey: true, bubbles: true, cancelable: true }));

const frames = [];
const setups = new WeakMap();
afterEach(() => { for (const frame of frames.splice(0)) frame.remove(); });
// Each frame calls this before its modules run.
window.frameSetup = frameWindow => setups.get(frameWindow.frameElement)(frameWindow);

/**
 * The page as Origami serves it from origami://<page>/: its absolute paths
 * point under res/internal/ here, by rewriting the HTML and, for module
 * imports, by an import map.
 */
async function source(page) {
  const setup = '<script type="importmap">{"imports":{"/shared/":"/res/internal/shared/"}}</script><script>parent.frameSetup(window)</script>';
  if (!page) return `<!doctype html><head>${setup}</head>`;
  const html = await (await fetch(`/res/internal/${page}/index.html`)).text();
  return html.replace('<head>', `<head>${setup}`)
    .replace('src="/page.js"', `src="/res/internal/${page}/page.js"`)
    .replaceAll('href="/shared/', 'href="/res/internal/shared/');
}

/**
 * Loads `page` (or, for null, only the client) with `handler` as the native
 * bridge: it receives each message and returns the reply or a promise of it.
 * Without a handler there is no bridge at all, as in an ordinary browser.
 */
async function environment(page, handler) {
  const frame = document.createElement('iframe');
  frames.push(frame);
  setups.set(frame, frameWindow => {
    watch(frameWindow);
    frameWindow.__origamiDocument = 'fixture-document';
    if (handler) frameWindow.webkit = { messageHandlers: { origami: { postMessage: handler } } };
    // Scrolling is recorded rather than done, so position checks do not depend on layout.
    for (const name of ['scrollX', 'scrollY']) Object.defineProperty(frameWindow, name, { value: 0, writable: true, configurable: true });
    frameWindow.scrollTo = (x, y) => { frameWindow.scrollX = x; frameWindow.scrollY = y; };
    // WebKit fires pageshow when the page first loads too, and the pages
    // refresh on it, which would add a request or two to every count below.
    // Only the tests' own pageshow events, standing for a return to the page, get through.
    frameWindow.addEventListener('pageshow', event => { if (event.isTrusted) event.stopImmediatePropagation(); });
  });
  const loaded = new Promise(resolve => frame.addEventListener('load', resolve, { once: true }));
  frame.srcdoc = await source(page);
  document.body.append(frame);
  await loaded;
  const context = frame.contentWindow;
  const client = await context.eval('import("/res/internal/shared/client.js")');
  await tick();
  return { document: context.document, context, client, events: context, get: id => context.document.getElementById(id) };
}
function reply(message, result) { return Promise.resolve({ id: message.id, result }); }

test('bridge reports missing native host; never falls back to mock data', async () => {
  const env = await environment('settings');
  assert.match(env.get('error').textContent, /inside Origami/);
  assert.equal(env.get('settings').hidden, true);
  assert.equal(env.get('retry').hidden, false);
});
test('bridge sends version, document and IDs, unwraps results and errors', async () => {
  const messages = [];
  const env = await environment(null, message => { messages.push(message); return reply(message, { value: 42 }); });
  assert.equal((await env.client.request('settings.get')).value, 42);
  assert.equal(messages[0].version, 1);
  assert.equal(messages[0].document, 'fixture-document');
  assert.equal(typeof messages[0].id, 'string');
  env.context.webkit.messageHandlers.origami.postMessage = message => ({ id: message.id, error: { code: 'denied', message: 'Access denied.' } });
  await assert.rejects(env.client.request('history.query'), { code: 'denied', message: 'Access denied.' });
  env.context.webkit.messageHandlers.origami.postMessage = () => ({ id: 'wrong', result: {} });
  await assert.rejects(env.client.request('settings.get'), { code: 'invalid_reply' });
});
test('bridge bounds payload and outstanding work; timeout, abort and pagehide release slots', async () => {
  const env = await environment(null, () => new Promise(() => {}));
  await assert.rejects(env.client.request('history.query', { query: 'é'.repeat(40000) }), { code: 'too_large' });
  await assert.rejects(env.client.request('settings.get', {}, { timeout: 5 }), { code: 'timeout' });
  const controller = new AbortController();
  const cancelled = env.client.request('settings.get', {}, { signal: controller.signal });
  controller.abort();
  await assert.rejects(cancelled, { code: 'cancelled' });
  const pending = Array.from({ length: 32 }, () => env.client.request('settings.get').catch(error => error.code));
  await assert.rejects(env.client.request('settings.get'), { code: 'busy' });
  env.events.dispatchEvent(new Event('pagehide'));
  assert.deepEqual(await Promise.all(pending), Array(32).fill('cancelled'));
  env.context.webkit.messageHandlers.origami.postMessage = message => reply(message, true);
  assert.equal(await env.client.request('settings.get'), true);
});
test('settings patches existing focused controls and renders hostile origins as text', async () => {
  const data = settingsFixture();
  const hostileOrigin = '<script>window.hacked=true</script>';
  data.values['zoom.sites'] = { [hostileOrigin]: 1.25 };
  const messages = [];
  const env = await environment('settings', message => { messages.push(message); return reply(message, data); });
  const zoom = env.get('default-zoom');
  zoom.focus(); env.context.scrollTo(0, 300);
  data.values['zoom.default'] = 1.5; data.status.private = true;
  env.context.__origamiChanged({ kind: 'settings' }); await tick();
  assert.equal(env.document.activeElement, zoom);
  assert.equal(env.get('default-zoom'), zoom);
  assert.equal(env.context.scrollY, 300);
  assert.equal(zoom.value, '1.5');
  assert.equal(env.get('profile-reveal').disabled, true);
  assert.match(env.get('scope').textContent, /Private session/);
  assert.equal(env.get('site-zoom').children[0].children[0].textContent, hostileOrigin);
  assert.equal(env.get('site-zoom').children[0].children[0].children.length, 0);
  zoom.value = '1.25'; zoom.dispatchEvent(new Event('change')); await tick();
  const mutation = messages.find(message => message.method === 'settings.patch');
  assert.deepEqual(JSON.parse(JSON.stringify(mutation.params)), { 'zoom.default': 1.25 });
});
test('settings confirms local saves in one timed toast without moving the form', async () => {
  const data = settingsFixture();
  const env = await environment('settings', message => {
    if (message.method === 'settings.get') return reply(message, data);
    if (message.method === 'settings.patch') Object.assign(data.values, message.params);
    return reply(message, {});
  });
  const toast = env.get('settings-toast');
  const formTop = env.get('settings').getBoundingClientRect().top;
  assert.ok(toast.hidden);
  env.get('system-privacy').click(); await tick();
  assert.ok(toast.hidden);

  // Only the toast timer should remain after the bridge replies.
  const timers = new Map();
  env.context.setTimeout = (callback, delay) => { timers.set(callback, delay); return callback; };
  env.context.clearTimeout = callback => timers.delete(callback);
  env.get('high-refresh-rate').click(); await tick();
  assert.equal(toast.hidden, false);
  assert.equal(env.get('status').textContent, 'Settings saved');
  assert.equal(env.context.getComputedStyle(toast).position, 'fixed');
  assert.equal(env.get('settings').getBoundingClientRect().top, formTop);
  const [first] = timers.keys();
  assert.ok(first);
  env.get('vertical-tabs').click(); await tick();
  assert.equal(timers.has(first), false);
  assert.equal(timers.size, 1);
  const [[dismiss, delay]] = timers;
  assert.ok(delay >= 2000 && delay <= 4000);
  dismiss();
  assert.ok(toast.hidden);
  env.context.__origamiChanged({ kind: 'settings' }); await tick();
  assert.ok(toast.hidden);
});
test('settings settles picker cancellation and mutation failures without disabling controls', async () => {
  const env = await environment('settings', message => {
    if (message.method === 'settings.get') return reply(message, settingsFixture());
    if (message.method === 'commands.execute' && message.params.command === 'downloads.chooseDirectory') return reply(message, { cancelled: true });
    return { id: message.id, error: { code: 'failed', message: 'System action failed.' } };
  });
  env.get('download-choose').click(); await tick();
  assert.equal(env.get('download-choose').disabled, false);
  assert.equal(env.get('status').textContent, 'No changes made.');
  assert.equal(env.get('settings-toast').classList.contains('saved'), false);
  env.get('system-privacy').click(); await tick();
  assert.equal(env.get('system-privacy').disabled, false);
  assert.ok(env.get('settings-toast').hidden);
  assert.equal(env.get('error').textContent, 'System action failed.');
});
test('history pages beyond 100 visits, retains 64-bit visit IDs and treats titles as text', async () => {
  const messages = [];
  const env = await environment('history', message => {
    messages.push(message);
    if (message.method === 'history.open') return reply(message, {});
    const items = message.params.cursor ? [historyItem()] : Array.from({ length: 100 }, (_, index) => historyItem(String(index + 1)));
    return reply(message, { items, cursor: message.params.cursor ? null : 'opaque-cursor', private: true });
  });
  assert.equal(env.get('history').children.length, 100);
  env.get('load-more').click(); await tick();
  assert.equal(env.get('history').children.length, 101);
  assert.equal(env.get('load-more').hidden, true);
  const button = env.get('history').children[100].querySelector('button');
  assert.equal(button.textContent, historyItem().title);
  assert.equal(button.children.length, 0);
  button.click(); await tick();
  assert.equal(messages.at(-1).method, 'history.open');
  assert.equal(messages.at(-1).params.id, '9223372036854775806');
  assert.match(env.get('scope').textContent, /Private session/);
});
test('history rejects older replies immediately while a Unicode query is debouncing', async () => {
  const calls = [];
  const env = await environment('history', message => new Promise(resolve => calls.push({ message, resolve })));
  env.get('search').value = '日本語 café';
  env.get('search').dispatchEvent(new Event('input'));
  calls[0].resolve({ id: calls[0].message.id, result: { items: [historyItem('1')], cursor: null, private: false } });
  await tick();
  assert.equal(env.get('history').children.length, 0);
  await new Promise(resolve => setTimeout(resolve, 200));
  assert.equal(calls[1].message.params.query, '日本語 café');
  assert.equal(calls[1].message.params.cursor, null);
  calls[1].resolve({ id: calls[1].message.id, result: { items: [historyItem('2')], cursor: null, private: false } });
  await tick();
  assert.equal(env.get('history').children.length, 1);
  assert.equal(env.get('status').textContent, '1 visit');
});

test('history refresh preserves expanded pages and focused visit controls', async () => {
  let queryCount = 0;
  const env = await environment('history', message => {
    queryCount++;
    const items = message.params.cursor ? [historyItem()] : Array.from({ length: 100 }, (_, index) => historyItem(String(index + 1)));
    return reply(message, { items, cursor: message.params.cursor ? null : 'page-two', private: false });
  });
  env.get('load-more').click(); await tick();
  const focused = env.get('history').children[100].querySelector('button');
  focused.focus();
  env.context.__origamiChanged({ kind: 'settings' }); await tick();
  assert.equal(queryCount, 2, 'unrelated settings changes do not reload history');
  env.context.__origamiChanged({ kind: 'history' }); await tick();
  assert.equal(queryCount, 4, 'refresh revalidates both displayed pages');
  assert.equal(env.get('history').children.length, 101);
  assert.equal(env.get('history').children[100].querySelector('button'), focused);
  assert.equal(env.document.activeElement, focused);
});

test('history keeps newest-first order when Load More follows a new visit and refresh', async () => {
  const visit = id => ({ ...historyItem(String(id)), title: `Visit ${id}` });
  const visits = Array.from({ length: 100 }, (_, index) => visit(100 - index));
  const env = await environment('history', message => {
    const start = message.params.cursor ? visits.findIndex(item => item.id === message.params.cursor) : 0;
    return reply(message, { items: visits.slice(start, start + 100), cursor: visits[start + 100]?.id || null, private: false });
  });
  const focused = env.get('history').children[50].querySelector('button');
  focused.focus();
  visits.unshift(visit(101));
  env.context.__origamiChanged({ kind: 'history' }); await tick();
  assert.equal(env.get('history').children[0].querySelector('button').textContent, 'Visit 101');
  env.get('load-more').click(); await tick();
  assert.deepEqual(list(env.get('history').children).map(root => root.querySelector('button').textContent),
    visits.map(item => item.title));
  assert.equal(env.get('history').children[51].querySelector('button'), focused);
  assert.equal(env.document.activeElement, focused);
});

test('settings client forwards dotted-key patches and null resets without merging snapshots', async () => {
  const messages = [];
  const env = await environment(null, message => {
    messages.push(message);
    return reply(message, message.method === 'settings.get' ? settingsFixture() : {});
  });
  const current = await env.client.settings.get();
  assert.equal(current.values['zoom.default'], 1);
  const patch = {
    'zoom.default': null,
    'zoom.sites': { 'https://example.com': null, 'https://other.test': 1.5 },
    'permissions.camera': null,
    'permissions.sites': { 'https://example.com': { camera: null }, 'https://other.test': null },
    'adblock.enabled': false,
  };
  await env.client.settings.patch(patch);
  assert.equal(messages[0].method, 'settings.get');
  assert.equal(messages[1].method, 'settings.patch');
  assert.deepEqual(messages[1].params, patch);
  assert.equal(Object.hasOwn(messages[1].params, 'downloads.directory'), false);
  const controller = new AbortController();
  controller.abort();
  await assert.rejects(env.client.settings.patch({ 'zoom.default': 1.5 }, { signal: controller.signal }), { code: 'cancelled' });
  assert.equal(messages.length, 2);
});

test('settings controls send only changed dotted keys, scoped map entries and reset markers', async () => {
  const messages = [];
  const env = await environment('settings', message => {
    messages.push(message);
    return reply(message, message.method === 'settings.get' ? settingsFixture() : {});
  });
  const change = async (control, value) => { control.value = value; control.dispatchEvent(new Event('change')); await tick(); };
  await change(env.get('default-permissions').children[0].children[1], 'block');
  const site = env.get('site-permissions').children[0];
  assert.equal(site.children[1].children[1].value, 'ask', 'missing per-site value inherits the default');
  await change(site.children[3].children[1], 'block');
  site.children[0].children[1].click(); await tick();
  const zoom = env.get('site-zoom').children[0].children[1];
  await change(zoom.children[0], '1.5');
  zoom.children[1].click(); await tick();
  env.get('adblock-enabled').checked = false;
  env.get('adblock-enabled').dispatchEvent(new Event('change')); await tick();
  assert.equal(env.get('high-refresh-rate').checked, false);
  env.get('high-refresh-rate').checked = true;
  env.get('high-refresh-rate').dispatchEvent(new Event('change')); await tick();
  assert.equal(env.get('vertical-tabs').checked, true);
  assert.equal(env.get('trails').checked, false);
  env.get('trails').checked = true;
  env.get('trails').dispatchEvent(new Event('change')); await tick();
  assert.equal(env.get('sidebar-cut').checked, false);
  env.get('sidebar-cut').checked = true;
  env.get('sidebar-cut').dispatchEvent(new Event('change')); await tick();
  const patches = messages.filter(message => message.method === 'settings.patch').map(message => JSON.parse(JSON.stringify(message.params)));
  assert.deepEqual(patches, [
    { 'permissions.location': 'block' },
    { 'permissions.sites': { 'https://example.com': { camera: 'block' } } },
    { 'permissions.sites': { 'https://example.com': null } },
    { 'zoom.sites': { 'https://example.com': 1.5 } },
    { 'zoom.sites': { 'https://example.com': null } },
    { 'adblock.enabled': false },
    { 'display.highRefreshRate': true },
    { 'tabs.trails': true },
    { 'tabs.sidebarCut': true },
  ]);
  assert.deepEqual([...new Set(messages.map(message => message.method))].sort(), ['settings.get', 'settings.patch']);
});

test('navigation controls remember reload when hiding the address bar and mirror the tab menu', async () => {
  const data = settingsFixture();
  data.values['tabs.vertical'] = false;
  const patches = [];
  const env = await environment('settings', message => {
    if (message.method === 'settings.get') return reply(message, data);
    patches.push({ ...message.params });
    Object.assign(data.values, message.params);
    return reply(message, {});
  });
  const address = env.get('address-bar'), navigation = env.get('navigation-buttons'), reload = env.get('reload-button');
  assert.ok(address.checked && navigation.checked && reload.checked);
  address.click(); await tick();
  assert.ok(reload.checked && reload.disabled);
  navigation.click(); await tick();
  assert.equal(navigation.checked, false);
  data.values['tabs.addressBar'] = true;
  env.context.__origamiChanged({ kind: 'settings' }); await tick();
  assert.ok(address.checked && reload.checked && !reload.disabled);
  reload.click(); await tick();
  assert.deepEqual(patches, [{ 'tabs.addressBar': false }, { 'tabs.navigationButtons': false }, { 'tabs.reloadButton': false }]);
  assert.equal(env.get('vertical-tabs').checked, false);
});

test('settings select one app icon independently of window presets and follow changes in other windows', async () => {
  const current = settingsFixture();
  const patches = [];
  const env = await environment('settings', message => {
    if (message.method === 'settings.get') return reply(message, current);
    patches.push({ ...message.params });
    Object.assign(current.values, message.params);
    return reply(message, {});
  });
  const picker = env.get('app-icons');
  const choices = list(picker.querySelectorAll('input[type="radio"]'));
  const selected = () => picker.querySelector('input:checked').value;
  assert.deepEqual(choices.map(input => input.value), ['classic', 'koi', 'aurora', 'liquid', 'lotus', 'breaker', 'fuji', 'jade', 'moonrise', 'butterfly']);
  await Promise.all(list(picker.querySelectorAll('img')).map(image => image.decode()));
  assert.equal(selected(), 'classic');
  choices[1].focus();
  choices[1].click(); await tick();
  assert.deepEqual(patches, [{ 'appearance.appIcon': 'koi' }]);
  assert.equal(selected(), 'koi');
  assert.equal(env.get('settings-toast').hidden, false);
  assert.equal(env.get('status').textContent, 'Settings saved');
  assert.equal(env.document.activeElement, choices[1]);
  assert.equal(env.get('appearance-reset').disabled, true);
  env.get('appearance-presets').children[1].click(); await tick();
  env.get('appearance-reset').click(); await tick();
  assert.equal(selected(), 'koi');
  current.values['appearance.appIcon'] = 'moonrise';
  env.context.__origamiChanged({ kind: 'settings' }); await tick();
  assert.equal(selected(), 'moonrise');
  choices[0].click(); await tick();
  assert.equal(selected(), 'classic');
});

test('settings appearance knobs patch live, coalesce drags and apply whole presets', async () => {
  const messages = [];
  let current = settingsFixture();
  let release;
  const env = await environment('settings', message => {
    messages.push(message);
    if (message.method === 'settings.get') return reply(message, current);
    // Hold the first live patch so later drag positions must coalesce.
    if (!release) return new Promise(resolve => { release = () => resolve({ id: message.id, result: {} }); });
    return reply(message, {});
  });
  const patches = () => messages.filter(message => message.method === 'settings.patch').map(message => JSON.parse(JSON.stringify(message.params)));
  assert.equal(env.get('appearance-frost-value').textContent, '100%');
  assert.equal(env.get('appearance-frame-padding-value').textContent, '3 pt');
  assert.equal(env.get('appearance-tint-strength').disabled, true, 'tint knobs wait for a tint');
  assert.equal(env.get('appearance-presets').children[0].getAttribute('aria-pressed'), 'true');
  assert.equal(env.get('appearance-reset').disabled, true);
  const frost = env.get('appearance-frost');
  assert.equal(env.get('appearance-glass').value, 'regular');
  assert.equal(frost.disabled, false);
  for (const position of ['0.9', '0.8', '0.7']) { frost.value = position; frost.dispatchEvent(new Event('input')); await tick(); }
  assert.equal(frost.disabled, false, 'a dragged slider stays enabled');
  assert.equal(env.get('appearance-frost-value').textContent, '70%');
  frost.value = '0.6'; frost.dispatchEvent(new Event('change')); await tick();
  assert.ok(env.get('settings-toast').hidden);
  release(); await tick(); await tick();
  assert.equal(env.get('settings-toast').hidden, false);
  assert.deepEqual(patches(), [{ 'appearance.frost': 0.9 }, { 'appearance.frost': 0.6 }]);
  env.get('appearance-tint-enabled').checked = true;
  env.get('appearance-tint-enabled').dispatchEvent(new Event('change')); await tick();
  assert.deepEqual(patches().at(-1), { 'appearance.tint': '#6d5dfc' });
  env.get('appearance-frame-border').value = 'gradient';
  env.get('appearance-frame-border').dispatchEvent(new Event('change')); await tick();
  assert.deepEqual(patches().at(-1), { 'appearance.frameBorder': 'gradient' });
  const aurora = env.get('appearance-presets').children[1];
  aurora.click(); await tick();
  const applied = patches().at(-1);
  assert.equal(Object.keys(applied).length, 12, 'a preset sets every knob');
  assert.equal(applied['appearance.frameCorners'], 'window');
  assert.equal(applied['appearance.glass'], 'regular');
  assert.equal(applied['appearance.tint'], '#6d5dfc');
  current = { ...current, values: { ...current.values, ...applied } };
  env.events.dispatchEvent(new Event('pageshow')); await tick(); await tick();
  assert.equal(aurora.getAttribute('aria-pressed'), 'true');
  assert.equal(env.get('appearance-tint-strength').disabled, false);
  current.values['appearance.glass'] = 'none';
  env.events.dispatchEvent(new Event('pageshow')); await tick(); await tick();
  assert.equal(frost.disabled, true, 'solid windows have no desktop blur');
  assert.equal(env.get('appearance-reset').disabled, false);
  env.get('appearance-reset').click(); await tick();
  assert.ok(Object.values(patches().at(-1)).every(value => value === null));
});

test('a failed live change dismisses the previous confirmation and restores the saved icon', async () => {
  const data = settingsFixture();
  const env = await environment('settings', message => {
    if (message.method === 'settings.get') return reply(message, data);
    if (message.params['appearance.appIcon'] === 'koi') return { id: message.id, error: { code: 'storage', message: 'Save failed.' } };
    Object.assign(data.values, message.params);
    return reply(message, {});
  });
  const picker = env.get('app-icons');
  picker.querySelector('[value=jade]').click(); await tick();
  assert.equal(env.get('settings-toast').hidden, false);
  picker.querySelector('[value=koi]').click(); await tick();
  assert.ok(env.get('settings-toast').hidden);
  assert.equal(env.get('error').textContent, 'Save failed.');
  assert.equal(picker.querySelector(':checked').value, 'jade');
});

test('page corners match the window radius by default and remember the custom radius', async () => {
  const current = settingsFixture();
  current.values['appearance.frameRadius'] = 12;
  const env = await environment('settings', message => {
    if (message.method === 'settings.get') return reply(message, current);
    Object.assign(current.values, message.params);
    return reply(message, {});
  });
  const corners = env.get('appearance-frame-corners');
  const row = env.get('appearance-frame-radius-row');
  assert.equal(corners.value, 'window');
  assert.equal(row.hidden, true);
  for (const mode of ['custom', 'window', 'custom', 'concentric']) {
    corners.value = mode;
    corners.dispatchEvent(new Event('change')); await tick(); await tick();
    assert.equal(current.values['appearance.frameCorners'], mode);
    assert.equal(row.hidden, mode !== 'custom');
    assert.equal(env.get('appearance-frame-radius-value').textContent, '12 pt');
    assert.equal(env.get('appearance-frame-corners-hint').hidden, mode !== 'concentric');
  }
});

test('settings list sites allowed to open apps and remove one scheme at a time', async () => {
  const messages = [];
  let data = settingsFixture();
  const env = await environment('settings', message => {
    messages.push(message);
    return reply(message, message.method === 'settings.get' ? data : {});
  });
  const rows = env.get('app-links').children;
  assert.equal(rows.length, 2);
  assert.equal(env.get('app-links-empty').hidden, true);
  assert.equal(rows[0].children[0].textContent, 'https://example.com opens magnet: links in Transmission (default app)');
  assert.equal(rows[1].children[0].textContent, 'https://example.com opens zoommtg: links in an app that is no longer installed');
  data = settingsFixture();
  data.values['links.sites'] = {};
  rows[0].children[1].click(); await tick();
  const patches = messages.filter(message => message.method === 'settings.patch').map(message => JSON.parse(JSON.stringify(message.params)));
  assert.deepEqual(patches, [{ 'links.sites': { 'https://example.com': { magnet: null } } }]);
  assert.equal(env.get('app-links').children.length, 0);
  assert.equal(env.get('app-links-empty').hidden, false);
});

test('settings selects the search engine, agent and default independently', async () => {
  const patches = [];
  const data = settingsFixture();
  data.status.agents.push({ id: 'fixture', name: 'Fixture Agent', available: true });
  const env = await environment('settings', message => {
    if (message.method === 'settings.patch') {
      patches.push(JSON.parse(JSON.stringify(message.params)));
      Object.assign(data.values, message.params);
    }
    return reply(message, message.method === 'settings.get' ? data : {});
  });
  const engine = env.get('search-engine'), agent = env.get('search-agent');
  const searchDefault = env.get('search-default'), hint = env.get('search-agent-status');
  assert.deepEqual(list(engine.options).map(o => o.textContent), ['DuckDuckGo', 'Brave Search', 'Kagi', 'Ecosia', 'Google']);
  assert.deepEqual(list(agent.options).map(o => o.textContent), ['None', 'Codex', 'Fixture Agent']);
  assert.equal(agent.value, '');
  assert.equal(searchDefault.value, 'engine');
  assert.equal(searchDefault.options[1].disabled, true);
  engine.value = 'brave'; engine.dispatchEvent(new Event('change')); await tick();
  agent.value = 'fixture'; agent.dispatchEvent(new Event('change')); await tick();
  assert.match(hint.textContent, /second search result to ask Fixture Agent/);
  assert.equal(searchDefault.options[1].disabled, false);
  searchDefault.value = 'agent'; searchDefault.dispatchEvent(new Event('change')); await tick();
  assert.equal(searchDefault.value, 'agent');
  assert.match(hint.textContent, /Return to ask Fixture Agent/);
  data.status.agents[1].available = false;
  env.context.__origamiChanged({ kind: 'settings' }); await tick();
  assert.equal(agent.value, 'fixture');
  assert.equal(agent.options[2].textContent, 'Fixture Agent (not installed)');
  assert.equal(searchDefault.value, 'agent');
  assert.equal(searchDefault.options[1].disabled, true);
  assert.match(hint.textContent, /uses your search engine/);
  agent.value = ''; agent.dispatchEvent(new Event('change')); await tick();
  assert.equal(engine.value, 'brave');
  assert.deepEqual(list(agent.options).map(o => o.textContent), ['None', 'Codex']);
  assert.equal(searchDefault.value, 'agent');
  assert.equal(searchDefault.disabled, false);
  assert.match(hint.textContent, /uses your search engine until you choose an agent/);
  searchDefault.value = 'engine'; searchDefault.dispatchEvent(new Event('change')); await tick();
  assert.deepEqual(patches, [{ 'search.engine': 'brave' }, { 'search.agent': 'fixture' }, { 'search.default': 'agent' }, { 'search.agent': null }, { 'search.default': 'engine' }]);
});

test('search hints reflect private windows and matching Duck.ai choices', async () => {
  const data = settingsFixture();
  data.status.private = true;
  data.status.engines.push({ id: 'duckai', name: 'Duck.ai' });
  data.status.agents.push({ id: 'duckai', name: 'Duck.ai', available: true });
  data.values['search.agent'] = 'codex';
  data.values['search.default'] = 'agent';
  const env = await environment('settings', message => reply(message, data));
  const hint = env.get('search-agent-status');
  assert.match(hint.textContent, /Private windows use your search engine/);
  data.values['search.agent'] = 'duckai';
  env.context.__origamiChanged({ kind: 'settings' }); await tick();
  assert.match(hint.textContent, /Return to ask Duck\.ai/);
  data.values['search.engine'] = 'duckai';
  env.context.__origamiChanged({ kind: 'settings' }); await tick();
  assert.match(hint.textContent, /appears once/);
});

test('settings native actions use the command enum independently of writable settings', async () => {
  const messages = [];
  const env = await environment('settings', message => {
    messages.push(message);
    return reply(message, message.method === 'settings.get' ? settingsFixture() : {});
  });
  for (const id of ['default-browser', 'adblock-update', 'system-privacy', 'download-choose', 'profile-reveal']) {
    env.get(id).click(); await tick();
  }
  assert.deepEqual(messages.filter(message => message.method !== 'settings.get').map(message => ({ method: message.method, params: JSON.parse(JSON.stringify(message.params)) })), [
    { method: 'commands.execute', params: { command: 'browser.setDefault' } },
    { method: 'commands.execute', params: { command: 'adblock.update' } },
    { method: 'commands.execute', params: { command: 'system.openPrivacy' } },
    { method: 'commands.execute', params: { command: 'downloads.chooseDirectory' } },
    { method: 'commands.execute', params: { command: 'profile.reveal' } },
  ]);
});

test('settings origin keys remain own data properties, including hostile prototype names', async () => {
  const data = settingsFixture();
  data.values['zoom.sites'] = JSON.parse('{"__proto__":1.25}');
  const messages = [];
  const env = await environment('settings', message => {
    messages.push(message);
    return reply(message, message.method === 'settings.get' ? data : {});
  });
  const control = env.get('site-zoom').children[0].children[1].children[0];
  control.value = '1.5'; control.dispatchEvent(new Event('change')); await tick();
  const sites = messages.find(message => message.method === 'settings.patch').params['zoom.sites'];
  assert.equal(Object.hasOwn(sites, '__proto__'), true);
  assert.equal(sites.__proto__, 1.5);
  assert.equal(Object.getPrototypeOf(sites).polluted, undefined);
  assert.deepEqual(JSON.parse(JSON.stringify(sites)), JSON.parse('{"__proto__":1.5}'));
});

test('native patch validation errors restore the saved control value and keep the page usable', async () => {
  let failPatch;
  const env = await environment('settings', message => {
    if (message.method === 'settings.get') return reply(message, settingsFixture());
    return new Promise(resolve => { failPatch = () => resolve({ id: message.id, error: { code: 'invalid_settings', message: 'Zoom must be between 50% and 300%.' } }); });
  });
  const control = env.get('default-zoom');
  env.context.scrollTo(0, 300);
  control.value = '4'; control.dispatchEvent(new Event('change'));
  assert.equal(control.disabled, true);
  failPatch(); await tick();
  assert.equal(env.get('default-zoom'), control);
  assert.equal(control.disabled, false);
  assert.equal(control.value, '1');
  assert.equal(env.context.scrollY, 300);
  assert.equal(env.get('error').textContent, 'Zoom must be between 50% and 300%.');
  assert.ok(env.get('settings-toast').hidden);
});

test('settings search shows the settings that match under their headings and marks the words found', async () => {
  const data = settingsFixture();
  const env = await environment('settings', message => reply(message, data));
  const search = async query => { env.get('search').value = query; env.get('search').dispatchEvent(new Event('input')); await tick(); };
  const shown = element => element.getClientRects().length > 0;
  const settings = () => list(env.document.querySelectorAll('#settings .setting')).filter(shown);
  const headings = () => list(env.document.querySelectorAll('#settings h2, #settings .subheading')).filter(shown).map(heading => heading.textContent);
  const marked = () => list(env.context.CSS.highlights.get('found')).map(String);
  const everything = settings().length;
  assert.equal(headings().length, 16);
  assert.equal(shown(env.get('appearance-frame-radius-row')), false, 'only custom corners have a radius');

  await search('icon koi');
  assert.deepEqual(headings(), ['App Icon']);
  assert.deepEqual(settings(), [env.get('app-icons').closest('.setting')]);

  await search('navigation reload');
  assert.deepEqual(headings(), ['Tabs', 'Navigation controls']);
  assert.deepEqual(settings(), [env.get('reload-button').closest('.setting')]);

  await search('grain');
  assert.deepEqual(headings(), ['Appearance', 'Window']);
  assert.deepEqual(settings(), [env.get('appearance-grain').closest('.setting')]);
  assert.deepEqual(marked(), ['Grain']);
  assert.equal(env.get('search-empty').textContent, '');

  // A section's or group's name finds everything in it, and narrows with more words.
  await search('APPEARANCE');
  assert.deepEqual(headings(), ['Appearance', 'Window', 'Page frame']);
  assert.equal(settings().length, 12);
  assert.equal(marked()[0], 'Appearance');
  await search('page frame');
  assert.deepEqual(headings(), ['Appearance', 'Page frame']);
  assert.deepEqual(settings().map(setting => setting.querySelector('label').textContent), ['Padding', 'Corners', 'Border', 'Shadow']);
  await search('  appearance   border ');
  assert.deepEqual(settings(), [env.get('appearance-frame-border').closest('.setting')]);
  await search('default zoom');
  assert.deepEqual(headings(), ['Zoom']);
  assert.deepEqual(settings(), [env.get('default-zoom').closest('.setting')]);
  assert.deepEqual(marked(), ['Zoom', 'Default', 'zoom', 'zoom', 'zoom']);

  // A choice in a menu finds its setting, and a website everything kept for it.
  await search('kagi');
  assert.deepEqual(settings(), [env.get('search-engine').closest('.setting')]);
  await search('default search');
  assert.deepEqual(settings(), [env.get('search-default').closest('.setting')]);
  assert.ok(shown(env.get('search-agent')), 'the agent choice stays visible with its default setting');
  await search('example.com');
  assert.deepEqual(headings(), ['Zoom', 'Links to Apps', 'Website Permissions']);
  assert.deepEqual(settings(), [env.get('site-zoom').children[0], ...env.get('app-links').children, env.get('site-permissions').children[0]]);
  assert.equal(shown(env.get('default-permissions')), false);

  // The search still holds when the settings change under it.
  await search('corner radius');
  assert.deepEqual(settings(), [env.get('appearance-frame-corners').closest('.setting')]);
  data.values['appearance.frameCorners'] = 'custom';
  env.context.__origamiChanged({ kind: 'settings' }); await tick();
  assert.deepEqual(settings(), [env.get('appearance-frame-corners').closest('.setting'), env.get('appearance-frame-radius-row')]);
  assert.deepEqual(marked().filter(word => word !== 'radius'), ['Corner', 'Corner']);

  // The query is plain text, whatever it holds.
  for (const query of ['.*', '(?:)', '[a-z', '\\']) {
    await search(query);
    assert.deepEqual(headings(), [], query);
    assert.equal(env.get('search-empty').textContent, 'No settings match your search.');
    assert.deepEqual(marked(), []);
  }
  await search(' ');
  assert.equal(settings().length, everything + 1);
  assert.equal(env.get('search-empty').textContent, '');
  assert.deepEqual(marked(), []);
});
test('extensions require explicit permission-review consent and open the store without accepting source input', async () => {
  const data = extensionsFixture();
  data.pending = { ...extensionFixture(), token: 'review-token' };
  const messages = [];
  const env = await environment('extensions', message => {
    messages.push(message);
    if (message.method === 'extensions.install') { data.items = [extensionFixture()]; data.pending = null; }
    return reply(message, message.method === 'extensions.get' ? data : {});
  });
  assert.equal(env.get('review').hidden, false);
  assert.equal(env.get('review-name').textContent, 'Reading Helper');
  assert.deepEqual(list(env.get('review-permissions').children).map(child => child.textContent), ['storage', 'activeTab']);
  assert.equal(messages.some(message => message.method === 'extensions.install' || message.method === 'extensions.setEnabled'), false);
  env.get('install').click(); await tick();
  const install = messages.find(message => message.method === 'extensions.install');
  assert.deepEqual(JSON.parse(JSON.stringify(install.params)), { token: 'review-token' });
  assert.equal(env.get('review').hidden, true);
  assert.equal(env.get('installed').children.length, 1);
  env.get('browse-store').click(); await tick();
  assert.ok(messages.some(message => message.method === 'extensions.openStore'));
  assert.equal(messages.some(message => message.method === 'extensions.prepare'), false);
  assert.equal(env.get('source'), null);
  env.events.dispatchEvent(new Event('pagehide')); await tick();
});

test('extensions render hostile package metadata literally and never load remote or SVG icons', async () => {
  const data = extensionsFixture();
  const item = extensionFixture();
  item.name = '<img src=x onerror=alert(1)>';
  item.description = '<script>alert(1)</script>';
  item.icon = 'https://tracking.example/icon.png';
  item.warnings = ['<svg onload=alert(1)>'];
  data.items = [item];
  data.pending = { ...item, token: 'hostile-review', icon: 'data:image/svg+xml;base64,PHN2Zz4=' };
  const env = await environment('extensions', message => reply(message, message.method === 'extensions.get' ? data : {}));
  assert.equal(env.get('review-name').textContent, item.name);
  assert.equal(env.get('review-name').children.length, 0);
  assert.equal(env.get('review-icon').hidden, true);
  const card = env.get('installed').children[0];
  assert.equal(card.children[0].children[0].hidden, true);
  assert.equal(card.children[1].textContent, item.description);
  assert.equal(card.children[1].children.length, 0);
  assert.equal(card.children[2].children[0].textContent, item.warnings[0]);
  env.events.dispatchEvent(new Event('pagehide')); await tick();
});

test('extensions cancel a review only explicitly without activating it', async () => {
  const data = extensionsFixture();
  data.pending = { ...extensionFixture(), token: 'cancel-me' };
  const messages = [];
  const env = await environment('extensions', message => {
    messages.push(message);
    if (message.method === 'extensions.cancel') data.pending = null;
    return reply(message, message.method === 'extensions.get' ? data : {});
  });
  env.get('cancel').click(); await tick();
  assert.equal(env.get('review').hidden, true);
  assert.equal(env.get('status').textContent, 'Installation cancelled.');
  data.pending = { ...extensionFixture(), token: 'close-me' };
  env.context.__origamiChanged({ kind: 'extensions' }); await tick();
  env.events.dispatchEvent(new Event('pagehide')); await tick();
  assert.deepEqual(messages.filter(message => message.method === 'extensions.cancel').map(message => message.params.token), ['cancel-me']);
  assert.equal(messages.some(message => message.method === 'extensions.install'), false);
});

test('extensions show native install failures and keep the review available for cancellation', async () => {
  const data = extensionsFixture();
  data.pending = { ...extensionFixture(), token: 'failed-install' };
  const env = await environment('extensions', message => message.method === 'extensions.install'
    ? { id: message.id, error: { code: 'unsupported', message: 'This extension requires an unavailable API.' } }
    : reply(message, message.method === 'extensions.get' ? data : {}));
  env.get('install').click(); await tick();
  assert.equal(env.get('error').textContent, 'This extension requires an unavailable API.');
  assert.equal(env.get('review').hidden, false);
  assert.equal(env.get('install').disabled, false);
  assert.equal(env.get('cancel').disabled, false);
  env.events.dispatchEvent(new Event('pagehide')); await tick();
});

test('private extension pages expose no installed metadata or activation controls', async () => {
  const data = extensionsFixture();
  data.private = true;
  data.items = [extensionFixture()];
  data.pending = { ...extensionFixture(), token: 'private-invalid' };
  const messages = [];
  const env = await environment('extensions', message => { messages.push(message); return reply(message, data); });
  assert.match(env.get('scope').textContent, /disabled in private/);
  assert.equal(env.get('store').hidden, true);
  assert.equal(env.get('review').hidden, true);
  assert.equal(env.get('installed').children.length, 0);
  assert.equal(env.get('logs').hidden, true);
  assert.equal(env.get('log-path').textContent, '');
  assert.equal(env.get('reveal-log').disabled, true);
  env.get('browse-store').click(); env.get('install').click(); env.get('reveal-log').click(); await tick();
  assert.deepEqual(messages.map(message => message.method), ['extensions.get']);
  env.events.dispatchEvent(new Event('pagehide')); await tick();
});

test('extension controls send stable IDs and keep focused cards during live refresh', async () => {
  const data = extensionsFixture();
  data.items = [extensionFixture()];
  const messages = [];
  const env = await environment('extensions', message => {
    messages.push(message);
    if (message.method === 'extensions.setEnabled') data.items[0].enabled = message.params.enabled;
    if (message.method === 'extensions.remove') data.items = [];
    return reply(message, message.method === 'extensions.get' ? data : {});
  });
  const card = env.get('installed').children[0];
  const controls = card.children[6];
  const enabled = controls.children[0].children[0];
  const [options, remove] = controls.children[1].children;
  options.focus(); env.context.scrollTo(0, 300);
  env.context.__origamiChanged({ kind: 'extensions' }); await tick();
  assert.equal(env.document.activeElement, options);
  assert.equal(env.context.scrollY, 300);
  assert.equal(env.get('installed').children[0], card);
  enabled.checked = false; enabled.dispatchEvent(new Event('change')); await tick();
  assert.equal(enabled.checked, false);
  options.click(); await tick();
  remove.click(); await tick();
  const actions = messages.filter(message => message.method !== 'extensions.get');
  assert.deepEqual(actions.map(message => message.method), ['extensions.setEnabled', 'extensions.options', 'extensions.remove']);
  for (const action of actions) assert.equal(action.params.id, extensionFixture().id);
  assert.equal(env.get('installed').children.length, 0);
  env.events.dispatchEvent(new Event('pagehide')); await tick();
});

test('extensions ignore superseded snapshots and expose native preparation errors', async () => {
  const calls = [];
  const env = await environment('extensions', message => new Promise(resolve => calls.push({ message, resolve })));
  env.context.__origamiChanged({ kind: 'extensions' });
  calls[1].resolve({ id: calls[1].message.id, result: { ...extensionsFixture(), installError: 'The store package could not be downloaded.' } });
  await tick();
  calls[0].resolve({ id: calls[0].message.id, result: { ...extensionsFixture(), pending: { ...extensionFixture(), token: 'stale' } } });
  await tick();
  assert.equal(env.get('review').hidden, true);
  assert.equal(env.get('error').textContent, 'The store package could not be downloaded.');
  env.events.dispatchEvent(new Event('pagehide')); await tick();
});

test('extensions without a native bridge fail clearly and reveal no management controls', async () => {
  const env = await environment('extensions');
  assert.match(env.get('error').textContent, /inside Origami/);
  assert.equal(env.get('store').hidden, true);
  assert.equal(env.get('review').hidden, true);
  assert.equal(env.get('installed-section').hidden, true);
  assert.equal(env.get('retry').hidden, false);
  env.events.dispatchEvent(new Event('pagehide')); await tick();
});

test('closing and restoring one Extensions page preserves another page shared review', async () => {
  const data = extensionsFixture();
  data.pending = { ...extensionFixture(), token: 'shared-review' };
  const messages = [];
  const handler = message => {
    messages.push(message);
    if (message.method === 'extensions.install') { data.items = [extensionFixture()]; data.pending = null; }
    return reply(message, message.method === 'extensions.get' ? data : {});
  };
  const first = await environment('extensions', handler);
  const second = await environment('extensions', handler);
  first.events.dispatchEvent(new Event('pagehide')); await tick();
  assert.equal(messages.some(message => message.method === 'extensions.cancel'), false);
  assert.equal(second.get('review').hidden, false);
  assert.equal(second.get('install').disabled, false);
  data.pending = { ...data.pending, description: 'Updated review metadata.' };
  first.events.dispatchEvent(new Event('pageshow')); await tick();
  assert.equal(first.get('review-description').textContent, 'Updated review metadata.');
  assert.equal(first.get('review').hidden, false);
  first.events.dispatchEvent(new Event('pagehide')); await tick();
  second.get('install').click(); await tick();
  assert.equal(messages.find(message => message.method === 'extensions.install').params.token, 'shared-review');
  assert.equal(messages.some(message => message.method === 'extensions.cancel'), false);
  first.events.dispatchEvent(new Event('pageshow')); await tick();
  assert.equal(first.get('review').hidden, true);
  assert.equal(first.get('installed').children.length, 1);
  first.events.dispatchEvent(new Event('pagehide'));
  second.events.dispatchEvent(new Event('pagehide')); await tick();
});

test('extension logs display literal paths and reveal only native identifiers, never displayed paths', async () => {
  const data = extensionsFixture();
  data.logPath = '/tmp/<img src=x onerror=alert(1)>/manager.log';
  data.items = [extensionFixture()];
  data.items[0].logPath = '/tmp/<script>alert(1)</script>/extension.log';
  const messages = [];
  const env = await environment('extensions', message => {
    messages.push(message);
    return reply(message, message.method === 'extensions.get' ? data : {});
  });
  const card = env.get('installed').children[0];
  const [, path, reveal] = card.children[8].children;
  assert.equal(env.get('logs').hidden, false);
  assert.equal(env.get('log-path').textContent, data.logPath);
  assert.equal(env.get('log-path').children.length, 0);
  assert.equal(path.textContent, data.items[0].logPath);
  assert.equal(path.children.length, 0);
  env.get('log-path').textContent = '/private/spoofed-manager.log';
  env.get('reveal-log').click(); await tick();
  path.textContent = '/private/spoofed-extension.log';
  reveal.click(); await tick();
  assert.deepEqual(messages.filter(message => message.method === 'extensions.revealLog')
    .map(message => JSON.parse(JSON.stringify(message.params))), [{}, { id: data.items[0].id }]);
  reveal.focus(); env.context.scrollTo(0, 300);
  data.items[0].logPath = '/tmp/new-extension.log';
  data.items[0].error = 'Worker failed: <script>alert(1)</script>';
  env.context.__origamiChanged({ kind: 'extensions' }); await tick();
  assert.equal(path.textContent, data.items[0].logPath);
  assert.equal(env.document.activeElement, reveal);
  assert.equal(env.context.scrollY, 300);
  assert.equal(card.children[3].textContent, data.items[0].error);
  assert.equal(card.children[3].children.length, 0);
  assert.equal(card.children[3].getAttribute('role'), 'status');
  env.events.dispatchEvent(new Event('pagehide')); await tick();
});

test('extension logs handle unavailable paths and Finder failures without stale disabled controls', async () => {
  const data = extensionsFixture();
  data.logPath = null;
  data.items = [{ ...extensionFixture(), logPath: null }];
  const messages = [];
  const env = await environment('extensions', message => {
    messages.push(message);
    return message.method === 'extensions.revealLog'
      ? { id: message.id, error: { code: 'failed', message: 'The log file could not be shown in Finder.' } }
      : reply(message, data);
  });
  const [, path, reveal] = env.get('installed').children[0].children[8].children;
  assert.equal(env.get('log-path').textContent, 'Log file is unavailable.');
  assert.equal(path.textContent, 'Log file is unavailable.');
  assert.equal(env.get('reveal-log').disabled, true);
  assert.equal(reveal.disabled, true);
  env.get('reveal-log').click(); reveal.click(); await tick();
  assert.deepEqual(messages.map(message => message.method), ['extensions.get']);
  data.logPath = '/tmp/manager.log';
  data.items[0].logPath = '/tmp/extension.log';
  env.context.__origamiChanged({ kind: 'extensions' }); await tick();
  env.get('reveal-log').click(); await tick();
  assert.equal(env.get('error').textContent, 'The log file could not be shown in Finder.');
  assert.equal(env.get('error').getAttribute('role'), 'alert');
  assert.equal(env.get('reveal-log').disabled, false);
  assert.equal(reveal.disabled, false);
  env.events.dispatchEvent(new Event('pagehide')); await tick();
});

test('re-enabling an extension shows restart pending, disables Options and allows cancellation', async () => {
  const data = extensionsFixture();
  data.items = [{ ...extensionFixture(), enabled: false, active: false }];
  const messages = [];
  const env = await environment('extensions', message => {
    messages.push(message);
    if (message.method === 'extensions.setEnabled') {
      data.items[0].enabled = message.params.enabled;
      data.items[0].restartRequired = message.params.enabled;
    }
    return reply(message, message.method === 'extensions.get' ? data : {});
  });
  const card = env.get('installed').children[0];
  const [enabled, state] = card.children[6].children[0].children;
  const [options, remove] = card.children[6].children[1].children;
  const restart = card.children[7];
  assert.equal(restart.hidden, true);
  enabled.focus(); enabled.checked = true; enabled.dispatchEvent(new Event('change')); await tick();
  assert.equal(enabled.checked, true);
  assert.equal(state.textContent, 'Enabled after restart');
  assert.equal(restart.hidden, false);
  assert.match(restart.textContent, /Restart Origami to enable/);
  assert.equal(restart.getAttribute('role'), 'status');
  assert.equal(enabled.getAttribute('aria-describedby'), restart.id);
  assert.equal(options.disabled, true);
  assert.equal(remove.disabled, false);
  assert.equal(env.document.activeElement, enabled);
  options.click(); await tick();
  assert.equal(messages.some(message => message.method === 'extensions.options'), false);
  env.context.__origamiChanged({ kind: 'extensions' }); await tick();
  assert.equal(enabled.checked, true);
  assert.equal(restart.hidden, false);
  enabled.checked = false; enabled.dispatchEvent(new Event('change')); await tick();
  assert.equal(state.textContent, 'Disabled');
  assert.equal(restart.hidden, true);
  assert.deepEqual(messages.filter(message => message.method === 'extensions.setEnabled').map(message => message.params.enabled), [true, false]);
  env.events.dispatchEvent(new Event('pagehide')); await tick();
});

test('extension manager offers no quota bypass even when an older snapshot contains it', async () => {
  const data = extensionsFixture();
  data.items = [{ ...extensionFixture(), storageQuotaUnlimited: true }];
  const messages = [];
  const env = await environment('extensions', message => {
    messages.push(message);
    return reply(message, message.method === 'extensions.get' ? data : {});
  });
  const card = env.get('installed').children[0];
  assert.doesNotMatch(card.textContent, /Unlimited local storage|Removes the local storage size limit/);
  assert.equal(card.querySelectorAll('input').length, 1); // Only enable/disable.
  assert.equal(messages.some(message => message.method === 'extensions.setStorageQuotaUnlimited'), false);
  env.events.dispatchEvent(new Event('pagehide')); await tick();
});

test('an extension card offers permissions that became available after its review', async () => {
  const data = extensionsFixture();
  data.items = [
    { ...extensionFixture(), permissions: ['storage', 'identity', 'offscreen'], newPermissions: ['identity', 'offscreen'] },
    { ...extensionFixture(), id: 'ponmlkjihgfedcbaponmlkjihgfedcba', name: 'Nothing New' },
  ];
  const messages = [];
  const env = await environment('extensions', message => {
    messages.push(message);
    if (message.method === 'extensions.allowPermissions') data.items[0].newPermissions = [];
    return reply(message, message.method === 'extensions.get' ? data : {});
  });
  const [card, plain] = env.get('installed').children;
  const added = card.children[4];
  assert.equal(added.hidden, false);
  assert.deepEqual(list(added.querySelectorAll('li')).map(item => item.textContent), ['identity', 'offscreen']);
  assert.equal(plain.children[4].hidden, true);
  const allow = added.querySelector('button');
  assert.equal(allow.getAttribute('aria-label'), 'Allow new permissions for Reading Helper');
  allow.click(); await tick();
  const actions = messages.filter(message => message.method !== 'extensions.get');
  assert.deepEqual(actions.map(message => message.method), ['extensions.allowPermissions']);
  // The page names the extension and nothing else; Origami knows what is waiting.
  assert.deepEqual(Object.keys(actions[0].params), ['id']);
  assert.equal(actions[0].params.id, extensionFixture().id);
  assert.equal(added.hidden, true);
  assert.equal(env.get('status').textContent, 'Permissions allowed.');
  env.events.dispatchEvent(new Event('pagehide')); await tick();
});

test('an extension card keeps new permissions off and still lets them be allowed', async () => {
  const data = extensionsFixture();
  data.items = [{ ...extensionFixture(), permissions: ['storage', 'identity'], newPermissions: ['identity'], declinedPermissions: [] }];
  const messages = [];
  const env = await environment('extensions', message => {
    messages.push(message);
    if (message.method === 'extensions.declinePermissions') { data.items[0].newPermissions = []; data.items[0].declinedPermissions = ['identity']; }
    if (message.method === 'extensions.allowPermissions') data.items[0].declinedPermissions = [];
    return reply(message, message.method === 'extensions.get' ? data : {});
  });
  const added = env.get('installed').children[0].children[4];
  const [allow, keepOff] = list(added.querySelectorAll('button'));
  assert.equal(added.querySelector('h3').textContent, 'New permissions');
  assert.equal(added.classList.contains('answered'), false);
  assert.equal(keepOff.textContent, 'Keep Off');
  assert.equal(keepOff.hidden, false);
  assert.equal(keepOff.getAttribute('aria-label'), 'Keep new permissions off for Reading Helper');
  keepOff.click(); await tick();
  // The answer stays on the card, without the emphasis, and can be changed.
  assert.equal(env.get('status').textContent, 'Permissions kept off.');
  assert.equal(added.hidden, false);
  assert.equal(added.classList.contains('answered'), true);
  assert.equal(added.querySelector('h3').textContent, 'Permissions kept off');
  assert.deepEqual(list(added.querySelectorAll('li')).map(item => item.textContent), ['identity']);
  assert.equal(keepOff.hidden, true);
  assert.equal(allow.getAttribute('aria-label'), 'Allow the permissions kept off for Reading Helper');
  allow.click(); await tick();
  assert.equal(added.hidden, true);
  const actions = messages.filter(message => message.method !== 'extensions.get');
  // Both answers name the extension and nothing else.
  assert.deepEqual(actions.map(message => [message.method, Object.keys(message.params).join()]), [['extensions.declinePermissions', 'id'], ['extensions.allowPermissions', 'id']]);
  env.events.dispatchEvent(new Event('pagehide')); await tick();
});

test('history Shift-click checks and unchecks inclusive ranges in either direction across pages', async () => {
  const visits = Array.from({ length: 105 }, (_, i) => historyItem(String(i + 1)));
  const env = await environment('history', message => reply(message, {
    items: message.params.cursor ? visits.slice(100) : visits.slice(0, 100),
    cursor: message.params.cursor ? null : 'next', private: false,
  }));
  const box = i => env.get('history').children[i].querySelector('input');
  const checked = () => list(env.get('history').children).flatMap((row, i) => row.querySelector('input').checked ? [i] : []);
  assert.equal(env.get('delete-selected').disabled, true);
  shiftClick(box(0)); // No anchor: a normal toggle.
  box(98).click();
  env.get('load-more').click(); await tick();
  shiftClick(box(102));
  assert.deepEqual(checked(), [0, 98, 99, 100, 101, 102]);
  shiftClick(box(100));
  assert.deepEqual(checked(), [0, 98, 99]);
  shiftClick(box(96));
  assert.deepEqual(checked(), [0, 96, 97, 98, 99, 100]);
  box(96).click();
  shiftClick(box(100));
  assert.deepEqual(checked(), [0]);
  assert.equal(env.get('selection-status').textContent, '1 selected');
  box(0).click();
  assert.equal(env.get('delete-selected').disabled, true);
});

test('history selection follows IDs through refresh and resets its anchor after removal or search', async () => {
  let visits = ['1', '2', '3', '4'].map(historyItem);
  const env = await environment('history', message => reply(message, { items: visits, cursor: null, private: false }));
  const box = i => env.get('history').children[i].querySelector('input');
  box(1).click();
  visits.unshift(historyItem('5'));
  env.context.__origamiChanged({ kind: 'history' }); await tick();
  assert.equal(box(2).checked, true);
  shiftClick(box(4));
  assert.equal(env.get('selection-status').textContent, '3 selected');
  visits = visits.filter(item => item.id !== '4');
  env.context.__origamiChanged({ kind: 'history' }); await tick();
  shiftClick(box(0));
  assert.equal(box(1).checked, false, 'removed anchor must not select unrelated rows');
  env.get('search').value = 'new';
  env.get('search').dispatchEvent(new Event('input'));
  assert.equal(env.get('delete-selected').disabled, true);
  await new Promise(resolve => setTimeout(resolve, 200));
  shiftClick(box(3));
  assert.equal(env.get('selection-status').textContent, '1 selected');
});

test('history deletion sends exact selected IDs, prevents duplicates, keeps failed selections and drops stale replies', async () => {
  let visits = [historyItem(), historyItem('2'), historyItem('3')];
  const calls = [];
  let heldQuery;
  let hold = false;
  const env = await environment('history', message => {
    if (message.method === 'history.delete') return new Promise(resolve => calls.push({ message, resolve }));
    if (hold) return new Promise(resolve => { heldQuery = { message, resolve }; });
    return reply(message, { items: visits, cursor: null, private: false });
  });
  env.get('history').children[0].querySelector('input').click();
  const remove = env.get('delete-selected');
  remove.click(); remove.click();
  assert.equal(calls.length, 1);
  assert.deepEqual(Array.from(calls[0].message.params.ids), ['9223372036854775806']);
  assert.equal(env.get('history').children[0].querySelector('input').disabled, true);
  calls[0].resolve({ id: calls[0].message.id, error: { code: 'failed', message: 'Delete failed.' } });
  await tick();
  assert.equal(env.get('error').textContent, 'Delete failed.');
  assert.equal(remove.disabled, false);
  assert.equal(env.get('history').children[0].querySelector('input').checked, true);
  hold = true;
  env.context.__origamiChanged({ kind: 'history' }); await tick();
  remove.click();
  const oldVisits = visits;
  visits = visits.slice(1); hold = false;
  env.context.__origamiChanged({ kind: 'history' }); // Native invalidation during deletion.
  calls[1].resolve({ id: calls[1].message.id, result: {} }); await tick();
  heldQuery.resolve({ id: heldQuery.message.id, result: { items: oldVisits, cursor: null, private: false } }); await tick();
  assert.equal(env.get('history').children.length, 2);
  assert.equal(env.get('status').textContent, '2 visits');
  assert.equal(remove.disabled, true);
  assert.equal(env.get('selection-status').textContent, '');
});

const plain = value => JSON.parse(JSON.stringify(value));
function bookmarksFixture() {
  return { private: false, items: [
    { id: '1', type: 'group', title: 'Work', url: null, parentId: null },
    { id: '3', type: 'link', title: '', url: 'https://plain.test/<b>', parentId: null },
    { id: '2', type: 'link', title: 'Tracker', url: 'https://tracker.test/', parentId: '1' },
  ] };
}
test('bookmarks list groups, open and move links by ID and treat titles as text', async () => {
  const messages = [];
  const env = await environment('bookmarks', message => { messages.push(message); return reply(message, message.method === 'bookmarks.get' ? bookmarksFixture() : {}); });
  const [ungrouped, work] = env.get('bookmarks').children;
  assert.equal(env.get('bookmarks').children.length, 2);
  assert.equal(ungrouped.children[0].textContent, 'No Group');
  assert.equal(work.children[0].children[0].textContent, 'Work');
  const [info, actions] = ungrouped.children[1].children[0].children;
  assert.equal(info.children[0].textContent, 'https://plain.test/<b>');
  assert.equal(info.children[0].children.length, 0);
  assert.equal(env.get('status').textContent, '2 bookmarks');
  info.children[0].click(); await tick();
  assert.deepEqual(plain([messages.at(-1).method, messages.at(-1).params]), ['bookmarks.open', { id: '3' }]);
  const group = actions.children[0];
  assert.deepEqual(plain(list(group.options).map(option => option.textContent)), ['No Group', 'Work']);
  group.value = '1';
  group.dispatchEvent(new Event('change')); await tick();
  assert.deepEqual(plain(messages.at(-2).params), { id: '3', parentId: '1' });
  assert.equal(messages.at(-1).method, 'bookmarks.get');
  env.get('search').value = 'WORK';
  env.get('search').dispatchEvent(new Event('input'));
  assert.equal(env.get('bookmarks').children.length, 1);
  assert.equal(env.get('status').textContent, '1 of 2 bookmarks');
});
test('bookmarks confirm deleting a group with links, rename on Return and add groups', async () => {
  const messages = [];
  const env = await environment('bookmarks', message => { messages.push(message); return reply(message, message.method === 'bookmarks.get' ? bookmarksFixture() : message.method === 'bookmarks.createGroup' ? { id: '9' } : {}); });
  const work = env.get('bookmarks').children[1];
  const [rename, remove] = work.children[0].children[1].children;
  remove.click(); await tick();
  assert.equal(messages.length, 1);
  assert.match(remove.textContent, /Delete 1 Bookmark Too/);
  remove.click(); await tick();
  assert.deepEqual(plain([messages[1].method, messages[1].params]), ['bookmarks.delete', { ids: ['1'] }]);
  rename.click();
  const input = work.children[0].children[0];
  assert.equal(input.tagName, 'INPUT');
  input.value = 'Projects';
  const enter = new Event('keydown'); enter.key = 'Enter'; enter.preventDefault = () => {};
  input.dispatchEvent(enter); await tick();
  assert.deepEqual(plain(messages.find(message => message.method === 'bookmarks.update').params), { id: '1', title: 'Projects' });
  env.get('group-name').value = '  Reading  ';
  env.get('group-name').dispatchEvent(new Event('input'));
  assert.equal(env.get('add-group').disabled, false);
  env.get('add-group').click(); await tick();
  assert.deepEqual(plain(messages.find(message => message.method === 'bookmarks.createGroup').params), { title: 'Reading' });
  assert.equal(env.get('group-name').value, '');
});

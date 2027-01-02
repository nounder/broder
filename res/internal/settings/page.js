import { request, settings, subscribe } from '/shared/client.js';

const element = id => document.getElementById(id);
const busy = new Set();
const zoomRows = new Map();
const permissionRows = new Map();
const appLinkRows = new Map();
const permissionNames = { location: 'Location', microphone: 'Microphone', camera: 'Camera' };
const tabOptions = {
  'vertical-tabs': 'tabs.vertical',
  'trails': 'tabs.trails',
  'sidebar-cut': 'tabs.sidebarCut',
  'navigation-buttons': 'tabs.navigationButtons',
  'address-bar': 'tabs.addressBar',
  'reload-button': 'tabs.reloadButton',
};
let snapshot;
let refreshController;
let controlID = 0;

function node(tag, text, className) {
  const result = document.createElement(tag);
  if (text !== undefined) result.textContent = text;
  if (className) result.className = className;
  return result;
}
function disabled(control, value = false) { control.disabled = value || busy.has(control); }
function value(control, next) { if (!busy.has(control)) control.value = String(next); }
function zoomOptions(select, level) {
  if (!select.options.length) {
    for (const percent of [50, 67, 75, 80, 90, 100, 110, 125, 150, 175, 200, 250, 300]) {
      const option = node('option', `${percent}%`);
      option.value = String(percent / 100);
      select.append(option);
    }
  }
  if (![...select.options].some(option => Number(option.value) === level)) {
    const option = node('option', `${Math.round(level * 100)}%`);
    option.value = String(level);
    select.append(option);
  }
  value(select, level);
  disabled(select);
}

// Keep a single confirmation on screen while the user makes successive changes.
const toast = element('settings-toast');
const toastLabel = element('status');
let toastTimer;
function showSaveToast(saved = true) {
  if (element('error').textContent) return;
  clearTimeout(toastTimer);
  const message = saved ? 'Settings saved' : 'No changes made.';
  if (toastLabel.textContent !== message) toastLabel.textContent = message;
  toast.classList.toggle('saved', saved);
  toast.hidden = false;
  toastTimer = setTimeout(() => { toast.hidden = true; }, 2500);
}
function showError(error) {
  clearTimeout(toastTimer);
  toast.hidden = true;
  if (error.code !== 'cancelled') element('error').textContent = error.message;
}

async function perform(control, operation) {
  if (busy.has(control)) return;
  busy.add(control);
  control.disabled = true;
  control.setAttribute('aria-busy', 'true');
  element('error').textContent = '';
  try {
    await operation();
  } catch (error) {
    showError(error);
  } finally {
    busy.delete(control);
    control.removeAttribute('aria-busy');
    if (snapshot) render(snapshot);
    await refresh();
  }
}

function patch(control, values) {
  return perform(control, async () => {
    await settings.patch(values);
    showSaveToast();
  });
}

function reconcile(container, entries, rows, create, update) {
  const seen = new Set();
  for (const entry of entries) {
    const key = entry.key ?? entry.origin;
    seen.add(key);
    let row = rows.get(key);
    if (!row) {
      row = create(entry.origin, entry);
      rows.set(key, row);
      container.append(row.root);
    }
    update(row, entry);
  }
  for (const [origin, row] of rows) if (!seen.has(origin)) {
    // Keep an active control mounted until its operation has settled.
    if (row.controls.some(control => busy.has(control))) continue;
    if (row.root.contains(document.activeElement)) {
      const heading = container.closest('section')?.querySelector('h2');
      heading?.setAttribute('tabindex', '-1');
      heading?.focus({ preventScroll: true });
    }
    row.root.remove();
    rows.delete(origin);
  }
}

function createZoomRow(origin) {
  const root = node('div', undefined, 'row site setting');
  const label = node('label', origin, 'origin');
  const select = node('select');
  select.id = `zoom-${++controlID}`;
  label.htmlFor = select.id;
  select.addEventListener('change', () => patch(select, { 'zoom.sites': { [origin]: Number(select.value) } }));
  const reset = node('button', 'Reset');
  reset.type = 'button';
  reset.setAttribute('aria-label', `Reset zoom for ${origin}`);
  reset.addEventListener('click', () => patch(reset, { 'zoom.sites': { [origin]: null } }));
  const actions = node('div', undefined, 'actions');
  actions.append(select, reset);
  root.append(label, actions);
  return { root, select, reset, controls: [select, reset] };
}

function permissionControl(container, origin, kind) {
  const row = node('div', undefined, origin === null ? 'row setting' : 'row');
  const label = node('label', permissionNames[kind]);
  const select = node('select');
  select.id = `permission-${++controlID}`;
  label.htmlFor = select.id;
  if (origin) select.setAttribute('aria-label', `${permissionNames[kind]} for ${origin}`);
  for (const decision of ['ask', 'allow', 'block']) {
    const option = node('option', decision[0].toUpperCase() + decision.slice(1));
    option.value = decision;
    select.append(option);
  }
  select.addEventListener('change', () => patch(select, origin === null
    ? { [`permissions.${kind}`]: select.value }
    : { 'permissions.sites': { [origin]: { [kind]: select.value } } }));
  row.append(label, select);
  container.append(row);
  return select;
}

const defaults = Object.fromEntries(Object.keys(permissionNames).map(kind => [kind, permissionControl(element('default-permissions'), null, kind)]));
function createPermissionRow(origin) {
  const root = node('div', undefined, 'site setting');
  const heading = node('div', undefined, 'row');
  const reset = node('button', 'Reset');
  reset.type = 'button';
  reset.setAttribute('aria-label', `Reset permissions for ${origin}`);
  reset.addEventListener('click', () => patch(reset, { 'permissions.sites': { [origin]: null } }));
  heading.append(node('h3', origin), reset);
  root.append(heading);
  const selects = Object.fromEntries(Object.keys(permissionNames).map(kind => [kind, permissionControl(root, origin, kind)]));
  return { root, reset, selects, controls: [reset, ...Object.values(selects)] };
}

// The icon is independent of window presets and Reset Appearance.
const iconPicker = element('app-icons');
const iconChoices = ['Classic', 'Koi', 'Aurora', 'Liquid', 'Lotus', 'Breaker', 'Fuji', 'Jade', 'Moonrise', 'Butterfly'].map(name => {
  const label = node('label');
  const radio = node('input');
  radio.type = 'radio';
  radio.name = 'app-icon';
  radio.value = name.toLowerCase();
  const image = node('img');
  image.src = new URL(`icons/${radio.value}.webp`, import.meta.url);
  image.alt = '';
  label.append(radio, image, node('span', name));
  iconPicker.append(label);
  radio.addEventListener('change', () => livePatch(iconPicker, { 'appearance.appIcon': radio.value }, true));
  return radio;
});

// Keep one request in flight per control and only the newest value waiting,
// even when dragging a slider or navigating the icon picker with arrow keys.
const dragging = new Set();
const live = new Map();
const appearanceDefaults = {
  'appearance.glass': 'regular', 'appearance.frost': 1, 'appearance.tint': null, 'appearance.tintSecondary': null,
  'appearance.tintStrength': 0.4, 'appearance.gradientAngle': 135, 'appearance.grain': 0,
  'appearance.framePadding': 3, 'appearance.frameCorners': 'window', 'appearance.frameRadius': 10, 'appearance.frameBorder': 'subtle', 'appearance.frameShadow': 0,
};
const presets = [
  { name: 'Classic', values: {} },
  { name: 'Aurora', values: { 'appearance.tint': '#6d5dfc', 'appearance.tintSecondary': '#f472b6', 'appearance.tintStrength': 0.55, 'appearance.grain': 0.35, 'appearance.framePadding': 8, 'appearance.frameBorder': 'gradient', 'appearance.frameShadow': 0.45 } },
  { name: 'Mist', values: { 'appearance.glass': 'clear', 'appearance.tint': '#dbe4f3', 'appearance.tintSecondary': '#efe4fb', 'appearance.tintStrength': 0.5, 'appearance.gradientAngle': 160, 'appearance.grain': 0.15, 'appearance.framePadding': 7, 'appearance.frameRadius': 14, 'appearance.frameBorder': 'gradient', 'appearance.frameShadow': 0.3 } },
  { name: 'Liquid', values: { 'appearance.glass': 'clear', 'appearance.frost': 0.55, 'appearance.framePadding': 10, 'appearance.frameRadius': 18, 'appearance.frameBorder': 'gradient', 'appearance.frameShadow': 0.25 } },
  { name: 'Dusk', values: { 'appearance.tint': '#f97316', 'appearance.tintSecondary': '#7c3aed', 'appearance.tintStrength': 0.5, 'appearance.gradientAngle': 120, 'appearance.grain': 0.3, 'appearance.framePadding': 8, 'appearance.frameRadius': 12, 'appearance.frameBorder': 'gradient', 'appearance.frameShadow': 0.4 } },
].map(preset => ({ ...preset, values: { ...appearanceDefaults, ...preset.values } }));
const ranges = {
  'appearance-frost': ['appearance.frost', n => `${Math.round(n * 100)}%`],
  'appearance-tint-strength': ['appearance.tintStrength', n => `${Math.round(n * 100)}%`],
  'appearance-gradient-angle': ['appearance.gradientAngle', n => `${Math.round(n)}°`],
  'appearance-grain': ['appearance.grain', n => `${Math.round(n * 100)}%`],
  'appearance-frame-padding': ['appearance.framePadding', n => `${Math.round(n)} pt`],
  'appearance-frame-radius': ['appearance.frameRadius', n => `${Math.round(n)} pt`],
  'appearance-frame-shadow': ['appearance.frameShadow', n => `${Math.round(n * 100)}%`],
};
// Color inputs remember the last chosen color while the tint is switched off.
element('appearance-tint').value = '#6d5dfc';
element('appearance-tint-secondary').value = '#f472b6';
const presetButtons = presets.map(preset => {
  const button = node('button', undefined, 'preset');
  button.type = 'button';
  button.setAttribute('aria-pressed', 'false');
  const swatch = node('span', undefined, 'preset-swatch');
  swatch.setAttribute('aria-hidden', 'true');
  const v = preset.values;
  if (swatch.style && v['appearance.tint']) swatch.style.background = `linear-gradient(${v['appearance.gradientAngle']}deg, ${v['appearance.tint']}, ${v['appearance.tintSecondary'] || v['appearance.tint']})`;
  button.append(swatch, node('span', preset.name));
  button.addEventListener('click', () => patch(button, preset.values));
  element('appearance-presets').append(button);
  return { button, preset };
});

function livePatch(control, values, final = false) {
  let state = live.get(control);
  if (!state) live.set(control, state = { pending: null, running: false, final: false });
  dragging.add(control);
  state.pending = values;
  state.final ||= final;
  if (!state.running) pump(control, state);
}
async function pump(control, state) {
  state.running = true;
  while (state.pending) {
    const values = state.pending;
    state.pending = null;
    element('error').textContent = '';
    try {
      await settings.patch(values);
      if (state.final && !state.pending) showSaveToast();
    } catch (error) { showError(error); }
  }
  state.running = false;
  if (state.final) {
    live.delete(control);
    dragging.delete(control);
    await refresh();
  }
}

function renderAppearance(values) {
  if (!live.has(iconPicker)) {
    for (const radio of iconChoices) radio.checked = radio.value === values['appearance.appIcon'];
  }
  for (const [id, [key, format]] of Object.entries(ranges)) {
    if (!dragging.has(element(id))) element(id).value = String(values[key]);
    element(`${id}-value`).textContent = format(Number(element(id).value));
  }
  value(element('appearance-glass'), values['appearance.glass']);
  disabled(element('appearance-glass'));
  disabled(element('appearance-frost'), values['appearance.glass'] === 'none');
  const corners = element('appearance-frame-corners');
  value(corners, values['appearance.frameCorners']);
  disabled(corners);
  element('appearance-frame-corners-hint').hidden = corners.value !== 'concentric';
  element('appearance-frame-radius-row').hidden = corners.value !== 'custom';
  value(element('appearance-frame-border'), values['appearance.frameBorder']);
  disabled(element('appearance-frame-border'));
  const tint = values['appearance.tint'];
  const secondary = values['appearance.tintSecondary'];
  if (!dragging.has(element('appearance-tint'))) element('appearance-tint').value = tint || element('appearance-tint').value;
  if (!dragging.has(element('appearance-tint-secondary'))) element('appearance-tint-secondary').value = secondary || element('appearance-tint-secondary').value;
  if (!busy.has(element('appearance-tint-enabled'))) element('appearance-tint-enabled').checked = tint !== null;
  if (!busy.has(element('appearance-gradient-enabled'))) element('appearance-gradient-enabled').checked = secondary !== null;
  disabled(element('appearance-tint-enabled'));
  element('appearance-tint').disabled = tint === null;
  disabled(element('appearance-gradient-enabled'), tint === null);
  element('appearance-tint-secondary').disabled = tint === null || secondary === null;
  element('appearance-tint-strength').disabled = tint === null;
  element('appearance-gradient-angle').disabled = tint === null || secondary === null;
  for (const { button, preset } of presetButtons) {
    const active = Object.entries(preset.values).every(([key, expected]) => values[key] === expected);
    button.setAttribute('aria-pressed', String(active));
    disabled(button);
  }
  disabled(element('appearance-reset'), Object.entries(appearanceDefaults).every(([key, expected]) => values[key] === expected));
}

for (const [id, [key]] of Object.entries(ranges)) {
  const control = element(id);
  control.addEventListener('input', () => {
    element(`${id}-value`).textContent = ranges[id][1](Number(control.value));
    livePatch(control, { [key]: Number(control.value) });
  });
  control.addEventListener('change', () => livePatch(control, { [key]: Number(control.value) }, true));
}
for (const [id, key] of [['appearance-tint', 'appearance.tint'], ['appearance-tint-secondary', 'appearance.tintSecondary']]) {
  const control = element(id);
  control.addEventListener('input', () => livePatch(control, { [key]: control.value.toLowerCase() }));
  control.addEventListener('change', () => livePatch(control, { [key]: control.value.toLowerCase() }, true));
}
element('appearance-tint-enabled').addEventListener('change', event => patch(event.target, { 'appearance.tint': event.target.checked ? element('appearance-tint').value.toLowerCase() : null }));
element('appearance-gradient-enabled').addEventListener('change', event => patch(event.target, { 'appearance.tintSecondary': event.target.checked ? element('appearance-tint-secondary').value.toLowerCase() : null }));
element('appearance-glass').addEventListener('change', event => patch(event.target, { 'appearance.glass': event.target.value }));
element('appearance-frame-corners').addEventListener('change', event => patch(event.target, { 'appearance.frameCorners': event.target.value }));
element('appearance-frame-border').addEventListener('change', event => patch(event.target, { 'appearance.frameBorder': event.target.value }));
element('appearance-reset').addEventListener('click', () => patch(element('appearance-reset'), Object.fromEntries(Object.keys(appearanceDefaults).map(key => [key, null]))));
function searchOptions(select, choices, current) {
  const signature = JSON.stringify(choices);
  if (select.getAttribute('data-choices') !== signature) {
    select.replaceChildren(...choices.map(([id, label]) => {
      const option = node('option', label);
      option.value = id;
      return option;
    }));
    select.setAttribute('data-choices', signature);
  }
  value(select, current);
  disabled(select);
}

function renderSearch(values, status) {
  searchOptions(element('search-engine'), status.engines.map(engine => [engine.id, engine.name]), values['search.engine']);
  const current = values['search.agent'];
  const choices = status.agents.filter(agent => agent.available || agent.id === current)
    .map(agent => [agent.id, agent.available ? agent.name : `${agent.name} (not installed)`]);
  searchOptions(element('search-agent'), [['', 'None'], ...choices], current ?? '');
  const chosen = status.agents.find(agent => agent.id === current);
  const searchDefault = element('search-default');
  value(searchDefault, values['search.default']);
  disabled(searchDefault);
  searchDefault.querySelector('[value="agent"]').disabled = !chosen?.available;
  const hint = element('search-agent-status');
  if (!chosen) {
    hint.textContent = values['search.default'] === 'agent'
      ? 'Origami uses your search engine until you choose an agent.'
      : 'Choose a search agent before making it the default.';
  } else if (!chosen.available) {
    hint.textContent = `${chosen.name} is not installed. Origami uses your search engine.`;
  } else if (current === values['search.engine']) {
    hint.textContent = `${chosen.name} appears once because it is both your engine and your agent.`;
  } else if (status.private && current !== 'duckai') {
    hint.textContent = `Private windows use your search engine. You can ask ${chosen.name} in regular windows.`;
  } else if (values['search.default'] === 'agent') {
    hint.textContent = `Press Return to ask ${chosen.name}. Choose the second search result to use your search engine.`;
  } else {
    hint.textContent = `Choose the second search result to ask ${chosen.name}.`;
  }
}
function createAppLinkRow(origin, { scheme }) {
  const root = node('div', undefined, 'row site setting');
  const label = node('p');
  const remove = node('button', 'Remove');
  remove.type = 'button';
  remove.setAttribute('aria-label', `Stop allowing ${origin} to open ${scheme}: links without asking`);
  remove.addEventListener('click', () => patch(remove, { 'links.sites': { [origin]: { [scheme]: null } } }));
  root.append(label, remove);
  return { root, label, remove, controls: [remove] };
}

// Search shows the settings whose text has every word of the query. The
// headings above a setting count as its text, so a section's name finds all of
// it. Each `.setting` is shown or left out as one, and a section or `.group`
// shows while any of its settings do.
function* shownText(root) {
  const walker = document.createTreeWalker(root, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT, child =>
    child.nodeType === Node.TEXT_NODE ? NodeFilter.FILTER_ACCEPT
      : child.hidden || child.classList.contains('unmatched') ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_SKIP);
  while (walker.nextNode()) yield walker.currentNode;
}
function findSettings() {
  const words = element('search').value.toLowerCase().split(/\s+/).filter(Boolean);
  const root = element('settings');
  const text = part => part ? Array.from(shownText(part), child => child.data).join('\n').toLowerCase() : '';
  for (const setting of root.querySelectorAll('.setting')) {
    const all = [setting.closest('section').querySelector('h2'), setting.closest('.group')?.firstElementChild, setting].map(text).join('\n');
    setting.classList.toggle('unmatched', setting.hidden || !words.every(word => all.includes(word)));
  }
  for (const group of root.querySelectorAll('.section, .group')) group.classList.toggle('unmatched', !group.querySelector('.setting:not(.unmatched)'));
  element('search-empty').textContent = root.querySelector('.section:not(.unmatched)') ? '' : 'No settings match your search.';
  const found = new Highlight();
  if (words.length) {
    const pattern = new RegExp(words.map(RegExp.escape).join('|'), 'giu');
    for (const child of shownText(root)) for (const match of child.data.matchAll(pattern)) {
      const range = new Range();
      range.setStart(child, match.index);
      range.setEnd(child, match.index + match[0].length);
      found.add(range);
    }
  }
  CSS.highlights.set('found', found);
}

function render(data) {
  // Snapshot patches can change section heights. Keep the viewport where the
  // user left it rather than letting browser scroll anchoring follow a row.
  const scrollX = globalThis.scrollX;
  const scrollY = globalThis.scrollY;
  snapshot = data;
  const { values, status } = data;
  element('settings').hidden = false;
  element('scope').textContent = status.private ? 'Private session · Preferences are temporary unless marked as applying across all windows.' : 'Preferences for your browsing on this Mac.';
  const browser = status.defaultBrowser;
  element('default-browser-status').textContent = browser.error || (browser.pending ? 'Waiting for macOS to confirm…' : browser.isDefault ? 'Origami opens web links by default.' : 'Make Origami the app that opens web links.');
  element('default-browser-status').className = browser.error ? 'error' : 'secondary';
  element('default-browser').textContent = browser.isDefault ? 'Default Browser' : 'Set as Default Browser';
  disabled(element('default-browser'), browser.isDefault || browser.pending);
  element('passkeys-status').textContent = status.passkeysAvailable ? 'Use phone passkeys by scanning a QR code when a website asks you to sign in.' : 'Phone passkeys are unavailable on this Mac.';
  zoomOptions(element('default-zoom'), values['zoom.default']);
  reconcile(element('site-zoom'), Object.entries(values['zoom.sites']).map(([origin, level]) => ({ origin, level })), zoomRows, createZoomRow, (row, entry) => {
    zoomOptions(row.select, entry.level);
    disabled(row.reset);
  });
  renderSearch(values, status);
  renderAppearance(values);
  if (!busy.has(element('high-refresh-rate'))) element('high-refresh-rate').checked = values['display.highRefreshRate'];
  disabled(element('high-refresh-rate'));
  for (const [id, key] of Object.entries(tabOptions)) {
    if (!busy.has(element(id))) element(id).checked = values[key];
    disabled(element(id), id === 'reload-button' && !values['tabs.addressBar']);
  }
  const adblock = status.adblock;
  if (!busy.has(element('adblock-enabled'))) element('adblock-enabled').checked = values['adblock.enabled'];
  disabled(element('adblock-enabled'), !adblock.installed);
  element('adblock-update').textContent = adblock.updating ? 'Updating…' : adblock.installed ? 'Update EasyList' : 'Install EasyList';
  disabled(element('adblock-update'), adblock.updating);
  element('adblock-status').textContent = adblock.status;
  element('adblock-status').className = adblock.status && !adblock.updating ? 'error' : 'secondary';
  element('adblock-summary').textContent = adblock.summary;
  for (const kind of Object.keys(permissionNames)) { value(defaults[kind], values[`permissions.${kind}`]); disabled(defaults[kind]); }
  reconcile(element('site-permissions'), Object.entries(values['permissions.sites']).map(([origin, decisions]) => ({ origin, decisions })), permissionRows, createPermissionRow, (row, entry) => {
    for (const kind of Object.keys(permissionNames)) { value(row.selects[kind], Object.hasOwn(entry.decisions, kind) ? entry.decisions[kind] : values[`permissions.${kind}`]); disabled(row.selects[kind]); }
    disabled(row.reset);
  });
  const appLinks = Object.entries(values['links.sites']).flatMap(([origin, schemes]) =>
    Object.entries(schemes).map(([scheme, link]) => ({ key: `${origin} ${scheme}`, origin, scheme, link })));
  element('app-links-empty').hidden = appLinks.length > 0;
  reconcile(element('app-links'), appLinks, appLinkRows, createAppLinkRow, (row, entry) => {
    const app = entry.link.app || 'an app that is no longer installed';
    row.label.textContent = `${entry.origin} opens ${entry.scheme}: links in ${app}${entry.link.default && entry.link.app ? ' (default app)' : ''}`;
    disabled(row.remove);
  });
  element('download-directory').textContent = values['downloads.directory'];
  element('data-status').textContent = status.private ? 'History, permissions, and download records in this private session are temporary. Downloaded files remain on disk.' : 'History, permissions, and download records are saved on this Mac.';
  disabled(element('profile-reveal'), status.private);
  disabled(element('download-choose'));
  disabled(element('system-privacy'));
  findSettings();
  globalThis.scrollTo(scrollX, scrollY);
}

async function refresh() {
  refreshController?.abort();
  const controller = new AbortController();
  refreshController = controller;
  try {
    const data = await settings.get({ signal: controller.signal });
    if (controller.signal.aborted) return;
    render(data);
    element('retry').hidden = true;
  } catch (error) {
    if (error.code === 'cancelled' || controller.signal.aborted) return;
    showError(error);
    element('retry').hidden = false;
  } finally {
    if (!controller.signal.aborted) element('loading').hidden = true;
  }
}

const actions = {
  'default-browser': ['browser.setDefault', 180000],
  'adblock-update': ['adblock.update', 15000],
  'system-privacy': ['system.openPrivacy', 15000],
  'download-choose': ['downloads.chooseDirectory', 300000],
  'profile-reveal': ['profile.reveal', 15000],
};
for (const [id, [command, timeout]] of Object.entries(actions)) {
  element(id).addEventListener('click', () => perform(element(id), async () => {
    const result = await request('commands.execute', { command }, { timeout });
    if (command === 'downloads.chooseDirectory') showSaveToast(!result.cancelled);
  }));
}
element('default-zoom').addEventListener('change', event => patch(event.target, { 'zoom.default': Number(event.target.value) }));
element('high-refresh-rate').addEventListener('change', event => patch(event.target, { 'display.highRefreshRate': event.target.checked }));
for (const [id, key] of Object.entries(tabOptions)) {
  element(id).addEventListener('change', event => patch(event.target, { [key]: event.target.checked }));
}
element('search-engine').addEventListener('change', event => patch(event.target, { 'search.engine': event.target.value }));
element('search-agent').addEventListener('change', event => patch(event.target, { 'search.agent': event.target.value || null }));
element('search-default').addEventListener('change', event => patch(event.target, { 'search.default': event.target.value }));
element('adblock-enabled').addEventListener('change', event => patch(event.target, { 'adblock.enabled': event.target.checked }));
element('search').addEventListener('input', findSettings);
element('retry').addEventListener('click', () => { element('error').textContent = ''; refresh(); });
subscribe('settings', refresh);
refresh();

import { request, subscribe } from '/shared/client.js';

const element = id => document.getElementById(id);
const rows = new Map();
let snapshot;
let refreshController;
let operation = false;
let closed = false;
let reviewToken = null;
let message = '';
let failure = '';

function node(tag, text, className) {
  const result = document.createElement(tag);
  if (text !== undefined) result.textContent = text;
  if (className) result.className = className;
  return result;
}
function icon(target, value) {
  // Package metadata cannot cause network requests or inject active SVG content.
  const valid = typeof value === 'string' && /^data:image\/(?:png|jpeg|gif|webp);base64,[A-Za-z0-9+/=\s]+$/.test(value);
  target.hidden = !valid;
  if (valid) target.src = value; else target.removeAttribute('src');
}
function list(target, values, empty) {
  target.replaceChildren(...(values?.length ? values : [empty]).map(value => node('li', value)));
}
function busy() { return !snapshot || snapshot.private || snapshot.busy || operation; }
function logPath(target, control, value) {
  const available = typeof value === 'string' && value.length > 0;
  target.textContent = available ? value : 'Log file is unavailable.';
  control.disabled = busy() || !available;
}
function button(text, label, method, params) {
  const control = node('button', text);
  control.type = 'button';
  control.setAttribute('aria-label', label);
  control.addEventListener('click', () => perform(method, params));
  return control;
}
function createRow(item) {
  const root = node('article', undefined, 'section extension-card');
  const image = node('img', undefined, 'extension-icon');
  image.alt = '';
  const name = node('h3');
  const version = node('p', undefined, 'hint');
  const identity = node('div');
  identity.append(name, version);
  const heading = node('div', undefined, 'extension-heading');
  heading.append(image, identity);
  const description = node('p', undefined, 'secondary');
  const error = node('p', undefined, 'error');
  error.setAttribute('role', 'status');
  error.setAttribute('aria-atomic', 'true');
  const warnings = node('ul', undefined, 'extension-details hint');
  // Permissions Origami could not provide at the review wait here for an answer.
  // Those the user keeps off stay listed, without the emphasis, and can still be allowed.
  const added = node('div', undefined, 'extension-added');
  const addedTitle = node('h3');
  const addedText = node('p', undefined, 'secondary');
  const addedList = node('ul', undefined, 'extension-details');
  const allow = node('button', 'Allow');
  allow.type = 'button';
  allow.addEventListener('click', () => perform('extensions.allowPermissions', { id: item.id }, 'Permissions allowed.'));
  const keepOff = node('button', 'Keep Off');
  keepOff.type = 'button';
  keepOff.addEventListener('click', () => perform('extensions.declinePermissions', { id: item.id }, 'Permissions kept off.'));
  const answers = node('div', undefined, 'extension-answers');
  answers.append(allow, keepOff);
  added.append(addedTitle, addedText, addedList, answers);
  const details = node('details');
  const summary = node('summary', 'Permissions and website access');
  const permissions = node('ul', undefined, 'extension-details');
  const origins = node('ul', undefined, 'extension-details');
  details.append(summary, node('p', 'Permissions', 'hint'), permissions, node('p', 'Website access', 'hint'), origins);
  const enabled = node('input');
  enabled.type = 'checkbox';
  const state = node('span');
  const label = node('label');
  label.append(enabled, state);
  enabled.addEventListener('change', () => perform('extensions.setEnabled', { id: item.id, enabled: enabled.checked }));
  const options = button('Options', `Options for ${item.name}`, 'extensions.options', { id: item.id });
  const remove = button('Remove', `Remove ${item.name}`, 'extensions.remove', { id: item.id });
  const actions = node('div', undefined, 'actions');
  actions.append(options, remove);
  const controls = node('div', undefined, 'row');
  controls.append(label, actions);
  const path = node('p', undefined, 'extension-log-path hint');
  const revealLog = button('Show in Finder', `Show log for ${item.name} in Finder`, 'extensions.revealLog', { id: item.id });
  const logs = node('div', undefined, 'extension-logs');
  logs.append(node('h3', 'Extension Log'), path, revealLog);
  const restart = node('p', 'Restart Origami to enable this extension. Turn it off to cancel.', 'hint');
  restart.id = `restart-${item.id}`;
  restart.setAttribute('role', 'status');
  enabled.setAttribute('aria-describedby', restart.id);
  root.append(heading, description, warnings, error, added, details, controls, restart, logs);
  return { root, image, name, version, description, warnings, error, added, addedTitle, addedText, addedList, allow, keepOff, permissions, origins, enabled, state, options, remove, path, revealLog, restart };
}

function render(data) {
  const x = globalThis.scrollX;
  const y = globalThis.scrollY;
  snapshot = data;
  element('scope').textContent = data.private ? 'Extensions are disabled in private windows.' : 'Manage extensions for your regular browsing.';
  element('store').hidden = data.private;
  element('installed-section').hidden = data.private;
  element('logs').hidden = data.private;
  logPath(element('log-path'), element('reveal-log'), data.private ? null : data.logPath);
  if (data.private) element('log-path').textContent = '';
  element('browse-store').disabled = busy();
  element('status').textContent = data.busy ? 'Preparing extension…' : operation ? 'Working…' : message;
  element('error').textContent = failure || data.installError || '';
  const pending = data.private ? null : data.pending;
  element('review').hidden = !pending;
  if (pending) {
    element('review-name').textContent = pending.name;
    element('review-version').textContent = `Version ${pending.version}`;
    element('review-description').textContent = pending.description || '';
    icon(element('review-icon'), pending.icon);
    list(element('review-permissions'), pending.permissions, 'No additional permissions requested.');
    list(element('review-origins'), pending.origins, 'No website access requested.');
    list(element('review-warnings'), pending.warnings, '');
    element('review-warnings-group').hidden = !pending.warnings?.length;
    element('install').disabled = busy();
    element('cancel').disabled = operation;
  }
  // Review state belongs to the native manager and is shared across windows.
  // Only explicit Cancel consumes it; native code owns its expiry.
  reviewToken = pending?.token || null;
  const items = data.private ? [] : data.items;
  const ids = new Set(items.map(item => item.id));
  for (const [id, row] of rows) if (!ids.has(id)) {
    if (row.root.contains(document.activeElement)) element('installed-heading').focus({ preventScroll: true });
    row.root.remove(); rows.delete(id);
  }
  for (const item of items) {
    let row = rows.get(item.id);
    if (!row) { row = createRow(item); rows.set(item.id, row); element('installed').append(row.root); }
    row.name.textContent = item.name;
    row.version.textContent = `Version ${item.version}`;
    row.description.textContent = item.description || '';
    row.error.textContent = item.error || '';
    row.error.hidden = !item.error;
    icon(row.image, item.icon);
    list(row.warnings, item.warnings, '');
    row.warnings.hidden = !item.warnings?.length;
    const waiting = item.newPermissions?.length > 0;
    const kept = !waiting && item.declinedPermissions?.length > 0;
    list(row.addedList, waiting ? item.newPermissions : kept ? item.declinedPermissions : [], '');
    row.added.hidden = !waiting && !kept;
    row.added.classList.toggle('answered', kept);
    row.addedTitle.textContent = kept ? 'Permissions kept off' : 'New permissions';
    row.addedText.textContent = kept
      ? 'You chose to keep these off. You can allow them at any time.'
      : 'This extension asked for these when you installed it, and Origami could not provide them then. It can now. They stay off until you allow them.';
    row.keepOff.hidden = !waiting;
    list(row.permissions, item.permissions, 'No additional permissions.');
    list(row.origins, item.origins, 'No website access.');
    if (!operation) row.enabled.checked = item.enabled;
    row.state.textContent = item.restartRequired ? 'Enabled after restart' : item.enabled ? 'Enabled' : 'Disabled';
    row.restart.hidden = !item.restartRequired;
    row.enabled.setAttribute('aria-label', `Enable ${item.name}`);
    row.options.setAttribute('aria-label', `Options for ${item.name}`);
    row.remove.setAttribute('aria-label', `Remove ${item.name}`);
    row.allow.setAttribute('aria-label', kept ? `Allow the permissions kept off for ${item.name}` : `Allow new permissions for ${item.name}`);
    row.keepOff.setAttribute('aria-label', `Keep new permissions off for ${item.name}`);
    row.revealLog.setAttribute('aria-label', `Show log for ${item.name} in Finder`);
    logPath(row.path, row.revealLog, item.logPath);
    for (const control of [row.enabled, row.options, row.remove, row.allow, row.keepOff]) control.disabled = busy();
    row.options.disabled ||= Boolean(item.restartRequired);
  }
  element('empty').hidden = items.length !== 0;
  globalThis.scrollTo(x, y);
}

async function refresh() {
  if (closed) return;
  refreshController?.abort();
  const controller = new AbortController();
  refreshController = controller;
  try {
    const data = await request('extensions.get', {}, { signal: controller.signal });
    if (closed || controller.signal.aborted) return;
    render(data);
    element('retry').hidden = true;
  } catch (error) {
    if (closed || controller.signal.aborted || error.code === 'cancelled') return;
    element('error').textContent = error.message;
    element('status').textContent = '';
    element('retry').hidden = false;
  }
}
async function perform(method, params = {}, success = '') {
  if (operation || closed || snapshot?.private) return;
  operation = true; failure = ''; message = '';
  if (snapshot) render(snapshot);
  try {
    await request(method, params, { timeout: method === 'extensions.install' ? 120000 : 15000 });
    message = success;
    if (method === 'extensions.install' || method === 'extensions.cancel') {
      reviewToken = null;
      if (snapshot) snapshot = { ...snapshot, pending: null };
      element('browse-store').focus({ preventScroll: true });
    }
  } catch (error) {
    if (error.code !== 'cancelled') failure = error.message;
  } finally {
    operation = false;
    if (!closed) { if (snapshot) render(snapshot); await refresh(); }
  }
}

element('browse-store').addEventListener('click', () => perform('extensions.openStore'));
element('reveal-log').addEventListener('click', () => perform('extensions.revealLog'));
element('install').addEventListener('click', () => { if (reviewToken && !busy()) perform('extensions.install', { token: reviewToken }, 'Extension installed.'); });
element('cancel').addEventListener('click', () => { if (reviewToken) perform('extensions.cancel', { token: reviewToken }, 'Installation cancelled.'); });
element('retry').addEventListener('click', () => { failure = ''; refresh(); });
subscribe('extensions', refresh);
globalThis.addEventListener('pagehide', () => {
  closed = true;
  refreshController?.abort();
  reviewToken = null;
});
globalThis.addEventListener('pageshow', () => { closed = false; refresh(); });
refresh();

// The chat page of an agent tab. It mirrors one server-side transcript: a
// snapshot first, then `item`, `delta` and `state` events as the agent works.
import { ApiError, createApi } from './api.js';
import { anchor, offeredImage, renderMarkdown } from './markdown.js';

const element = id => document.getElementById(id);
const scroller = element('scroller');
const thread = element('thread');
const notice = element('notice');
const input = element('input');
const sendButton = element('send');
const latest = element('latest');
const modelButton = element('model');
const picker = element('models');
const modelSelect = element('model-select');
const effortRange = element('effort');
const effortValue = element('effort-value');
// This page lives at /<agent>/threads/<chat>.
const [, agent = '', , opened = ''] = location.pathname.split('/');
let chat = opened;
let api = createApi(chat);

const rows = new Map(); // item id → { item, root, … }
const stale = new Set(); // rows to draw again on the next flush
let active = false; // a turn is running
let ended = false; // the server no longer has this chat
let following = true; // keep the newest text in view
let timer = 0;

function node(tag, className, text) {
  const result = document.createElement(tag);
  if (className) result.className = className;
  if (text !== undefined) result.textContent = text;
  return result;
}
const pending = node('div', 'row pending', 'Working…');
pending.hidden = true;
thread.append(pending);

function create(item) {
  // A page that is not being shown draws no frames, so an entry transition
  // started there would leave the row invisible in previews and snapshots.
  const root = node('div', `row ${item.kind}${document.hidden ? '' : ' enter'}`);
  const row = { item, root };
  if (item.kind === 'user') root.append(row.body = node('div', 'bubble'));
  else if (item.kind === 'assistant') root.append(row.body = node('div', 'markdown'));
  else if (item.kind === 'activity') {
    row.label = node('span', 'label');
    row.detail = node('span', 'detail');
    row.details = node('details');
    row.summary = node('summary');
    row.body = node('div', 'markdown');
    row.details.append(row.summary, row.body);
    root.append(row.label, row.detail, row.details);
  } else root.setAttribute('role', 'alert');
  return row;
}

// An answer's images load only once the user asks for them (see markdown.js). These are the
// addresses asked for, and among them those that would not load: links from then on.
const chosenImages = new Set();
const brokenImages = new Set();
const imageAddress = shown => shown.dataset.href ?? shown.getAttribute('href');
/** Puts a link to an image in place of `shown`: its offer, or the image that would not load. */
function imageLink(shown, alt) {
  const link = anchor(document, imageAddress(shown));
  link.textContent = alt || imageAddress(shown);
  shown.replaceWith(link);
}
/**
 * Markdown is drawn afresh as it streams in. Images already on the page are
 * carried over into the new drawing, so they neither reload nor flicker, and
 * so are offers, so that one being clicked or holding the focus stays.
 */
function drawMarkdown(body, text, streaming) {
  const focused = body.contains(document.activeElement) ? document.activeElement : null;
  const drawn = new Map();
  for (const shown of body.querySelectorAll('button.image-offer, a.image')) if (!drawn.has(imageAddress(shown))) drawn.set(imageAddress(shown), shown);
  body.replaceChildren(...renderMarkdown(text, { streaming }));
  for (const offer of body.querySelectorAll('button.image-offer')) {
    const { href, alt } = offer.dataset;
    const before = drawn.get(href);
    drawn.delete(href);
    if (brokenImages.has(href)) imageLink(offer, alt);
    else if (chosenImages.has(href)) offer.replaceWith(before?.matches('a.image') ? before : offeredImage(offer));
    else if (before?.matches('button') && before.dataset.alt === alt) offer.replaceWith(before);
  }
  if (focused?.isConnected) focused.focus({ preventScroll: true });
}
/** The user asked for an image: it loads, here and wherever else the chat shows that address. */
function showImage(offer) {
  const { href } = offer.dataset;
  chosenImages.add(href);
  for (const other of thread.querySelectorAll('button.image-offer')) {
    if (other.dataset.href !== href) continue;
    const picture = offeredImage(other);
    other.replaceWith(picture);
    if (other === offer) picture.focus({ preventScroll: true });
  }
}

function draw(row) {
  const { item, root } = row;
  const text = item.text ?? '';
  if (item.kind === 'user') row.body.textContent = text;
  else if (item.kind === 'assistant') {
    const streaming = active && item.done === false;
    root.classList.toggle('streaming', streaming);
    root.classList.toggle('quiet', Boolean(item.quiet));
    root.hidden = !text.trim();
    drawMarkdown(row.body, text, streaming);
  } else if (item.kind === 'activity') {
    const running = active && item.done === false;
    const expandable = Boolean(text.trim());
    root.classList.toggle('running', running);
    // Finished work that left nothing to show, such as a thought without a summary.
    root.hidden = !running && !expandable && !item.detail;
    row.label.hidden = row.detail.hidden = expandable;
    row.details.hidden = !expandable;
    row.label.textContent = row.summary.textContent = item.label ?? '';
    row.detail.textContent = item.detail ?? '';
    if (expandable) drawMarkdown(row.body, text, running);
  } else root.textContent = text;
}

const nearBottom = () => scroller.scrollHeight - scroller.scrollTop - scroller.clientHeight < 64;
function flush() {
  clearTimeout(timer);
  timer = 0;
  for (const row of stale) draw(row);
  stale.clear();
  pending.hidden = !active || [...rows.values()].some(row => row.item.done === false);
  if (following) scroller.scrollTop = scroller.scrollHeight;
  latest.hidden = following || nearBottom();
}
// Deltas arrive faster than they are worth drawing: coalesce them per frame.
function schedule(row) {
  if (row) stale.add(row);
  timer ||= setTimeout(flush, 16);
}

function setActive(value) {
  active = value;
  for (const row of rows.values()) if (row.item.done === false) stale.add(row);
  thread.setAttribute('aria-busy', String(active));
  sendButton.classList.toggle('stop', active);
  sendButton.setAttribute('aria-label', active ? 'Stop' : 'Send');
  sendButton.disabled = ended || (!active && !input.value.trim());
  schedule();
}

/** The conversation's saved thread names it from here on: that address still works after a restart. */
function adopt(id) {
  if (!id || id === chat) return;
  chat = id;
  api = createApi(id);
  history.replaceState(null, '', `/${agent}/threads/${encodeURIComponent(id)}`);
}

function place(row, before) {
  if (row.root !== before) thread.insertBefore(row.root, before);
}
function apply(event) {
  if (event.type === 'snapshot') {
    const { chat: saved } = event;
    adopt(saved.thread);
    const kept = new Set();
    let previous = null;
    for (const item of saved.items) {
      let row = rows.get(item.id);
      if (!row) rows.set(item.id, row = create(item));
      row.item = item;
      kept.add(item.id);
      place(row, previous ? previous.root.nextSibling : thread.firstChild);
      previous = row;
      stale.add(row);
    }
    for (const [id, row] of rows) if (!kept.has(id)) { row.root.remove(); rows.delete(id); stale.delete(row); }
    const question = saved.items.find(item => item.kind === 'user')?.text.trim().replace(/\s+/g, ' ');
    document.title = question ? (question.length > 80 ? `${question.slice(0, 79)}…` : question) : saved.harness.name;
    setActive(saved.active);
  } else if (event.type === 'item') {
    let row = rows.get(event.item.id);
    if (row) row.item = { ...row.item, ...event.item };
    else if (event.item.kind) {
      rows.set(event.item.id, row = create({ text: '', ...event.item }));
      place(row, pending);
    } else return;
    schedule(row);
  } else if (event.type === 'delta') {
    const row = rows.get(event.id);
    if (!row) return;
    row.item.text = (row.item.text ?? '') + event.text;
    schedule(row);
  } else if (event.type === 'state') setActive(event.active);
  else if (event.type === 'thread') adopt(event.thread);
}

function showEnded(message) {
  ended = true;
  notice.textContent = message;
  notice.hidden = false;
  notice.classList.toggle('after', rows.size > 0);
  input.disabled = true;
  input.placeholder = 'Ask again from the address bar';
  setActive(false);
}

const delay = ms => new Promise(resolve => setTimeout(resolve, ms));
/** Follows the server's stream: on load, and again if a running turn's stream drops. */
async function follow() {
  for (let failures = 0; !ended;) {
    try {
      for await (const event of await api.stream()) apply(event);
      if (!active) return;
    } catch (error) {
      if (error instanceof ApiError && error.status === 404) return showEnded('This conversation has ended.');
      if (++failures > 3) return showEnded('The connection to the agent was lost. Reload to try again.');
    }
    await delay(300);
  }
}

async function submit() {
  const text = input.value.trim();
  if (!text || active || ended) return;
  input.value = '';
  resize();
  following = true;
  setActive(true);
  try {
    for await (const event of await api.message(text)) apply(event);
  } catch (error) {
    if (error instanceof ApiError) {
      if (error.status === 404) return showEnded('This conversation has ended.');
      // Refused before a turn began: hand the text back.
      input.value = text;
      resize();
      setActive(false);
      // Another page of this chat is mid-turn: watch that one instead.
      if (error.code === 'busy') return follow();
      return apply({ type: 'item', item: { id: 'refused', kind: 'error', text: error.message } });
    }
  }
  // A dropped stream leaves the turn running on the server: pick it up again.
  if (active) follow();
}

// The model picker. The server owns the choice; this page shows it and asks to change it.
let options = null; // { models: [{ id, name, efforts, defaultEffort }], model, effort }
const effortNames = { none: 'None', minimal: 'Minimal', low: 'Low', medium: 'Medium', high: 'High', xhigh: 'Extra High', max: 'Max', ultra: 'Ultra' };
const effortName = effort => effortNames[effort] ?? String(effort ?? '').replace(/^./, c => c.toUpperCase());
// Codex writes "GPT-6-Sol"; ChatGPT writes "GPT-6 Sol".
const modelName = name => name.replace(/-(?=[A-Z][a-z])/g, ' ');
const modelOf = id => options?.models.find(model => model.id === id);

function showOptions(next) {
  options = next;
  const model = modelOf(next.model);
  modelButton.hidden = !model;
  if (!model) { if (picker.matches(':popover-open')) picker.hidePopover(); return; }
  element('model-name').textContent = modelName(model.name);
  modelSelect.replaceChildren(...next.models.map(entry => new Option(modelName(entry.name), entry.id, false, entry === model)));
  element('effort-marks').replaceChildren(...model.efforts.map((effort, index) => new Option(effortName(effort), String(index))));
  effortRange.max = String(Math.max(0, model.efforts.length - 1));
  effortRange.disabled = model.efforts.length < 2;
  showEffort(next.effort);
}
function showEffort(effort) {
  const model = modelOf(options.model);
  effortRange.value = String(Math.max(0, model.efforts.indexOf(effort)));
  effortRange.setAttribute('aria-valuetext', effortName(effort));
  element('effort-name').textContent = effortValue.value = effortName(effort);
}
async function loadOptions() {
  try { showOptions(await api.options()); } catch { /* no agent, or no catalog: nothing to pick */ }
}
async function pick(model, effort) {
  // Shown at once; the server's answer then settles it.
  showOptions({ ...options, model, effort });
  try { showOptions(await api.configure({ model, effort })); } catch { loadOptions(); }
}
modelSelect.addEventListener('change', () => {
  const model = modelOf(modelSelect.value);
  if (!model) return;
  pick(model.id, model.efforts.includes(options.effort) ? options.effort : model.defaultEffort ?? model.efforts[0]);
});
effortRange.addEventListener('input', () => showEffort(modelOf(options.model).efforts[effortRange.valueAsNumber]));
effortRange.addEventListener('change', () => pick(options.model, modelOf(options.model).efforts[effortRange.valueAsNumber]));
// Another page of this chat may have picked since: refresh as the picker opens.
picker.addEventListener('beforetoggle', event => { if (event.newState === 'open') loadOptions(); });

function resize() {
  if (CSS.supports('field-sizing', 'content')) return;
  input.style.height = 'auto';
  input.style.height = `${input.scrollHeight}px`;
}

element('composer').addEventListener('submit', event => {
  event.preventDefault();
  if (active) api.interrupt().catch(() => {}); else submit();
});
input.addEventListener('input', () => {
  resize();
  sendButton.disabled = ended || (!active && !input.value.trim());
});
input.addEventListener('keydown', event => {
  if (event.key !== 'Enter' || event.shiftKey || event.isComposing) return;
  event.preventDefault();
  submit();
});
document.addEventListener('keydown', event => {
  if (event.key === 'Escape' && active) api.interrupt().catch(() => {});
});
scroller.addEventListener('scroll', () => {
  following = nearBottom();
  latest.hidden = following;
}, { passive: true });
latest.addEventListener('click', () => {
  following = true;
  scroller.scrollTo({ top: scroller.scrollHeight, behavior: 'smooth' });
});
// Load errors do not bubble: catch them on the way down.
thread.addEventListener('error', event => {
  const shown = event.target.tagName === 'IMG' && event.target.closest('a.image');
  if (!shown) return;
  brokenImages.add(imageAddress(shown));
  imageLink(shown, event.target.alt);
}, true);
// WebKit draws an image without a size of its own, such as an SVG with only a
// viewBox, zero wide inside the shrink-wrapped link: give it its natural width.
thread.addEventListener('load', event => {
  const image = event.target;
  if (image.tagName === 'IMG' && image.closest('a.image') && !image.offsetWidth && image.naturalWidth) image.width = image.naturalWidth;
}, true);
thread.addEventListener('click', async event => {
  const offer = event.target.closest?.('.image-offer');
  if (offer) {
    // An image that is itself a link's label is shown, not followed.
    event.preventDefault();
    return showImage(offer);
  }
  const button = event.target.closest?.('.copy');
  if (!button) return;
  const code = button.closest('.code')?.querySelector('pre')?.textContent ?? '';
  try {
    await navigator.clipboard.writeText(code);
    button.textContent = 'Copied';
  } catch {
    button.textContent = 'Copy failed';
  }
  setTimeout(() => { button.textContent = 'Copy'; }, 1500);
});
/** Coming back to the page means typing: the composer takes focus, unless something else should keep it. */
function refocus() {
  if (input.disabled || document.hidden || document.activeElement === input || picker.matches(':popover-open')) return;
  // Text the user selected, perhaps to copy, stays selected.
  if (getSelection()?.type === 'Range') return;
  input.focus({ preventScroll: true });
}
window.addEventListener('focus', refocus);
// A background tab draws lazily; catch up the moment it is shown.
document.addEventListener('visibilitychange', () => {
  if (document.hidden) return;
  flush();
  refocus();
});

input.focus();
follow();
loadOptions();

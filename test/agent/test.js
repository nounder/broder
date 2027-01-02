// Agent server and chat-page tests. The production modules run in the test
// page: the server against test/fixture.zig's fake Codex, through the same
// serialized messages the native bridge exchanges with the realm.
import { test, assert } from '/test/harness.js';
import { createBridge } from './bridge.js';
import { createRpc } from '/res/agent/server/jsonrpc.js';
import { createApi, events } from '/res/agent/ui/api.js';
import { offeredImage, renderMarkdown } from '/res/agent/ui/markdown.js';

const randomUUID = () => crypto.randomUUID();
const tick = () => new Promise(resolve => setTimeout(resolve, 0));
function fixture(t, harnesses = ['codex'], options = {}) {
  const bridge = createBridge({ harnesses, ...options });
  t.after(() => bridge.stop());
  return bridge;
}
async function until(condition, what) {
  for (let waited = 0; !condition(); waited += 5) {
    assert.ok(waited < 5000, `timed out waiting for ${what}`);
    await new Promise(resolve => setTimeout(resolve, 5));
  }
}
const spawns = bridge => bridge.posted.filter(message => message.op === 'process.spawn').length;
async function collect(response) {
  const all = [];
  for await (const event of response.events()) all.push(event);
  return all;
}
/** Applies events the way a chat page does, returning the final transcript. */
function transcript(all) {
  let items = [];
  let active = false;
  for (const event of all) {
    if (event.type === 'snapshot') { items = event.chat.items.map(item => ({ ...item })); active = event.chat.active; }
    else if (event.type === 'item') {
      const index = items.findIndex(item => item.id === event.item.id);
      if (index < 0) items.push({ text: '', ...event.item }); else items[index] = { ...items[index], ...event.item };
    } else if (event.type === 'delta') items.find(item => item.id === event.id).text += event.text;
    else if (event.type === 'state') active = event.active;
  }
  return { items, active };
}
/** Saves a thread in `workspace`, as another Codex client would have. */
async function seed(workspace, thread) {
  const response = await fetch(`/codex/thread?workspace=${workspace}&id=${thread.id}`, { method: 'PUT', body: JSON.stringify(thread) });
  assert.equal(response.status, 204);
}
// Markup as the expected strings below write it: every `"` escaped, in text too.
const escape = text => text.replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);
function html(nodes) {
  return nodes.map(node => {
    if (node.nodeType === Node.TEXT_NODE) return escape(node.data);
    const tag = node.tagName.toLowerCase();
    const attributes = [...node.attributes].map(({ name, value }) => ` ${name}="${escape(value)}"`).join('');
    return ['br', 'hr', 'img'].includes(tag) ? `<${tag}${attributes}>` : `<${tag}${attributes}>${html([...node.childNodes])}</${tag}>`;
  }).join('');
}
const render = (source, options) => html(renderMarkdown(source, { document, ...options }));

test('json-rpc frames lines, matches responses and answers the peer', async () => {
  const written = [];
  const notifications = [];
  const rpc = createRpc({
    write: line => written.push(JSON.parse(line)),
    onNotification: (method, params) => notifications.push([method, params]),
    onRequest: method => { if (method === 'ok') return { fine: true }; throw Object.assign(new Error('nope'), { code: -32601 }); },
  });
  const first = rpc.request('one', { a: 1 });
  const second = rpc.request('two');
  assert.deepEqual(written, [{ id: 1, method: 'one', params: { a: 1 } }, { id: 2, method: 'two' }]);
  // Output arrives in arbitrary pieces: only whole lines are handled.
  rpc.receive('{"id":2,"error":{"code":7,"message":"bad"}}\n{"id":1,"res');
  await assert.rejects(second, { name: 'RpcError', message: 'bad', code: 7 });
  rpc.receive('ult":{"x":"é"}}\nnot json\n{"method":"note","params":{"n":1}}\n{"id":"s1","method":"ok"}\n{"id":"s2","method":"other"}\n');
  assert.deepEqual(await first, { x: 'é' });
  assert.deepEqual(notifications, [['note', { n: 1 }]]);
  await tick();
  assert.deepEqual(written.slice(2).sort((a, b) => a.id.localeCompare(b.id)), [{ id: 's1', result: { fine: true } }, { id: 's2', error: { code: -32601, message: 'nope' } }]);
  const pending = rpc.request('three');
  rpc.close(new Error('gone'));
  await assert.rejects(pending, { message: 'gone' });
  await assert.rejects(rpc.request('four'), { message: 'gone' });
});

test('opening a chat asks the harness and streams the answer to a late page', async t => {
  const bridge = fixture(t);
  const id = randomUUID();
  bridge.open(id, 'why is the sky blue');
  const response = bridge.request('GET', `/api/chats/${id}/stream`);
  assert.deepEqual(await response.head, { status: 200, headers: { 'content-type': 'text/event-stream; charset=utf-8', 'cache-control': 'no-store' } });
  const all = await collect(response);
  assert.equal(all[0].type, 'snapshot');
  assert.deepEqual(all[0].chat.harness, { id: 'codex', name: 'Codex' });
  assert.equal(all[0].chat.active, true);
  assert.deepEqual(all.at(-1), { type: 'state', active: false });
  const { items, active } = transcript(all);
  assert.equal(active, false);
  assert.deepEqual(items.map(item => [item.kind, item.done, item.label ?? '', item.detail ?? '', item.text]), [
    ['user', undefined, '', '', 'why is the sky blue'],
    ['activity', true, 'Searched the web', 'why is the sky blue', ''],
    ['assistant', true, '', '', '**Echo:** why is the sky blue'],
  ]);
  // A page that loads after the turn gets the whole transcript, then the stream ends.
  const later = await collect(bridge.request('GET', `/api/chats/${id}/stream`));
  assert.equal(later.length, 1);
  assert.deepEqual(transcript(later).items, items);
});

test('the realm names a harness and nothing else when it starts a process', async t => {
  const bridge = fixture(t);
  const id = randomUUID();
  bridge.open(id, 'hello');
  await collect(bridge.request('GET', `/api/chats/${id}/stream`));
  assert.deepEqual(bridge.posted.filter(message => message.op === 'process.spawn'), [{ op: 'process.spawn', process: 1, harness: 'codex' }]);
  // Later chats share the one harness process.
  const next = randomUUID();
  bridge.open(next, 'again');
  await collect(bridge.request('GET', `/api/chats/${next}/stream`));
  assert.equal(spawns(bridge), 1);
  // One thread per chat, and a spare one started ahead of the next.
  const started = bridge.sent('thread/start');
  assert.equal(started.length, 3);
  for (const { params } of started) {
    assert.equal(params.sandbox, 'read-only');
    assert.equal(params.approvalPolicy, 'never');
    // Saved by Codex, so that the chat can be reopened.
    assert.equal('ephemeral' in params, false);
    assert.match(params.cwd, /origami-agent-/);
    // Only the model and web search: the user's MCP servers and plugins stay out of it.
    assert.equal(params.config.web_search, 'live');
    // Every server by name, in one table: a dotted key could not name the second.
    assert.deepEqual(params.config.mcp_servers, { 'fake-tools': { enabled: false }, 'odd.tools': { enabled: false } });
    assert.deepEqual(Object.keys(params.config).filter(key => key.startsWith('mcp_servers.')), []);
    assert.equal(params.config['features.plugins'], false);
  }
});

test('a question about to be asked finds the server running and a thread ready', async t => {
  const bridge = fixture(t);
  bridge.warm();
  bridge.warm();
  await until(() => bridge.sent('thread/start').length === 1, 'the spare thread');
  assert.equal(spawns(bridge), 1);
  assert.equal(bridge.sent('turn/start').length, 0);
  const id = randomUUID();
  bridge.open(id, 'hello');
  const all = await collect(bridge.request('GET', `/api/chats/${id}/stream`));
  assert.equal(transcript(all).items.at(-1).text, '**Echo:** hello');
  // The chat took the waiting thread, and another was started for the next one.
  await until(() => bridge.sent('thread/start').length === 2, 'the next spare thread');
  assert.equal(spawns(bridge), 1);
  // An agent that is not there is nothing to prepare.
  bridge.warm('unknown-agent');
  assert.equal(bridge.logs.filter(entry => entry.level === 'error').length, 0);
});

test('a spare thread waits for the next chat while the server runs', async t => {
  const bridge = fixture(t);
  assert.equal(spawns(bridge), 0);
  const id = randomUUID();
  bridge.open(id, 'hello');
  const all = await collect(bridge.request('GET', `/api/chats/${id}/stream`));
  assert.equal(transcript(all).items.at(-1).text, '**Echo:** hello');
  // The chat's own thread, and one started behind it.
  await until(() => bridge.sent('thread/start').length === 2, 'the spare thread');
  // Showing the chat again starts nothing new: its thread is already loaded.
  await collect(bridge.request('GET', `/api/chats/${id}/stream`));
  assert.equal(bridge.sent('thread/start').length, 2);
  assert.equal(bridge.sent('thread/resume').length, 0);
  assert.equal(spawns(bridge), 1);
});

test('a chat answers with Instant, or the last pick when it opened, until its page picks another model and effort', async t => {
  const bridge = fixture(t);
  const id = randomUUID();
  bridge.open(id, 'first');
  await collect(bridge.request('GET', `/api/chats/${id}/stream`));
  // ChatGPT's Instant, though Codex's own default is another model.
  assert.deepEqual(bridge.sent('turn/start').map(({ params }) => [params.model, params.effort]), [['gpt-6-sol', 'low']]);
  const options = bridge.request('GET', `/api/chats/${id}/model`);
  assert.equal((await options.head).status, 200);
  assert.deepEqual(JSON.parse(await options.text()), {
    model: 'gpt-6-sol',
    effort: 'low',
    models: [
      { id: 'gpt-6.1-sol', name: 'GPT-6.1-Sol', efforts: ['low', 'medium', 'high', 'xhigh', 'max'], defaultEffort: 'medium' },
      { id: 'gpt-6-sol', name: 'GPT-6-Sol', efforts: ['low', 'medium', 'high', 'xhigh'], defaultEffort: 'medium' },
      { id: 'gpt-6-luna', name: 'GPT-6-Luna', efforts: ['minimal', 'low', 'medium'], defaultEffort: 'low' },
    ],
  });
  // Pairs the catalog does not have are refused, and change nothing.
  for (const choice of [{ model: 'gpt-6-luna', effort: 'max' }, { model: 'gpt-secret', effort: 'low' }, {}]) {
    assert.equal((await bridge.request('POST', `/api/chats/${id}/model`, choice).head).status, 400, JSON.stringify(choice));
  }
  const picked = bridge.request('POST', `/api/chats/${id}/model`, { model: 'gpt-6.1-sol', effort: 'high' });
  assert.equal((await picked.head).status, 200);
  assert.deepEqual([JSON.parse(await picked.text())].map(({ model, effort }) => [model, effort]), [['gpt-6.1-sol', 'high']]);
  // The pick holds for this chat's follow-ups and for new chats.
  await collect(bridge.request('POST', `/api/chats/${id}/messages`, { text: 'second' }));
  const next = randomUUID();
  bridge.open(next, 'third');
  await collect(bridge.request('GET', `/api/chats/${next}/stream`));
  assert.deepEqual(bridge.sent('turn/start').slice(1).map(({ params }) => [params.model, params.effort]), [['gpt-6.1-sol', 'high'], ['gpt-6.1-sol', 'high']]);
  // A pick in one chat leaves the chats already open as they were.
  await bridge.request('POST', `/api/chats/${next}/model`, { model: 'gpt-6-luna', effort: 'minimal' }).text();
  const shown = async chat => [JSON.parse(await bridge.request('GET', `/api/chats/${chat}/model`).text())].map(({ model, effort }) => [model, effort])[0];
  assert.deepEqual([await shown(id), await shown(next)], [['gpt-6.1-sol', 'high'], ['gpt-6-luna', 'minimal']]);
  await collect(bridge.request('POST', `/api/chats/${id}/messages`, { text: 'fourth' }));
  await collect(bridge.request('POST', `/api/chats/${next}/messages`, { text: 'fifth' }));
  const last = randomUUID();
  bridge.open(last, 'sixth');
  await collect(bridge.request('GET', `/api/chats/${last}/stream`));
  assert.deepEqual(bridge.sent('turn/start').slice(3).map(({ params }) => [params.model, params.effort]), [['gpt-6.1-sol', 'high'], ['gpt-6-luna', 'minimal'], ['gpt-6-luna', 'minimal']]);
  // The catalog is read once, all its pages.
  assert.equal(bridge.sent('model/list').length, 3);
  assert.equal((await bridge.request('PUT', `/api/chats/${id}/model`, {}).head).status, 405);
});

test('a chat is its saved thread: it reopens after a restart and continues', async t => {
  const first = fixture(t);
  const id = randomUUID();
  first.open(id, 'one');
  const opened = await collect(first.request('GET', `/api/chats/${id}/stream`));
  // The page learns the thread, which is the address that outlives this server.
  const { thread } = opened.find(event => event.type === 'thread');
  assert.match(thread, /^[0-9a-f-]{36}$/);
  assert.notEqual(thread, id);
  assert.equal(first.sent('turn/start')[0].params.threadId, thread);
  await collect(first.request('POST', `/api/chats/${thread}/messages`, { text: 'two' }));
  await collect(first.request('POST', `/api/chats/${id}/messages`, { text: 'please fail' }));
  const before = await collect(first.request('GET', `/api/chats/${thread}/stream`));
  assert.equal(before[0].chat.thread, thread);
  assert.equal(before[0].chat.items.length, 9);
  first.stop();

  // A new server over the same profile, as after Origami restarts: it has no chats of its own.
  const second = fixture(t, undefined, { workspace: first.workspace });
  assert.equal((await second.request('GET', `/api/chats/${id}/stream`).head).status, 404);
  const [restored, twice] = await Promise.all([collect(second.request('GET', `/api/chats/${thread}/stream`)), collect(second.request('GET', `/api/chats/${thread}/stream`))]);
  assert.deepEqual(twice, restored);
  assert.equal(restored.length, 1);
  assert.equal(restored[0].chat.thread, thread);
  assert.equal(restored[0].chat.active, false);
  assert.deepEqual(restored[0].chat.items.map(item => [item.kind, item.label ?? '', item.text]), [
    ['user', '', 'one'], ['activity', 'Searched the web', ''], ['assistant', '', '**Echo:** one'],
    ['user', '', 'two'], ['activity', 'Searched the web', ''], ['assistant', '', '**Echo:** two'],
    ['user', '', 'please fail'], ['activity', 'Searched the web', ''], ['error', '', 'The fake agent failed.'],
  ]);
  assert.equal(second.sent('thread/read').length, 2);
  // Opening the tab resumes that thread, as restricted as a new one, ready for a follow-up.
  await until(() => second.sent('thread/resume').length === 1, 'the thread to resume');
  const { items } = transcript(await collect(second.request('POST', `/api/chats/${thread}/messages`, { text: 'three' })));
  assert.equal(items.length, 12);
  assert.equal(items.at(-1).text, '**Echo:** three');
  const [resumed] = second.sent('thread/resume');
  assert.equal(second.sent('thread/resume').length, 1);
  assert.deepEqual([resumed.params.threadId, resumed.params.sandbox, resumed.params.approvalPolicy], [thread, 'read-only', 'never']);
  assert.deepEqual(resumed.params.config.mcp_servers, { 'fake-tools': { enabled: false }, 'odd.tools': { enabled: false } });
  assert.equal(second.sent('turn/start')[0].params.threadId, thread);

  // Only conversations Origami started open here, not the user's other Codex threads.
  const foreign = randomUUID();
  await seed(second.workspace, { id: foreign, originator: 'codex_cli_rs', turns: [] });
  assert.equal((await second.request('GET', `/api/chats/${foreign}/stream`).head).status, 404);
  assert.equal((await second.request('POST', `/api/chats/${foreign}/messages`, { text: 'let me in' }).head).status, 404);
  assert.equal(second.sent('thread/resume').length, 1);
});

test('the idle server stops, and the next message starts one that resumes the thread', async t => {
  const bridge = fixture(t, undefined, { idle: 40 });
  const kills = () => bridge.posted.filter(message => message.op === 'process.kill').length;
  const id = randomUUID();
  // A turn longer than the idle time is not cut short.
  bridge.open(id, 'a slow one');
  const running = bridge.request('GET', `/api/chats/${id}/stream`);
  await new Promise(resolve => setTimeout(resolve, 150));
  assert.equal(kills(), 0);
  await bridge.request('POST', `/api/chats/${id}/interrupt`, {}).text();
  await collect(running);
  await until(() => kills() === 1, 'the idle server to stop');
  assert.equal(spawns(bridge), 1);

  // A message to the open chat starts a server, which resumes the chat's thread.
  const { items } = transcript(await collect(bridge.request('POST', `/api/chats/${id}/messages`, { text: 'still there' })));
  assert.equal(items.at(-1).text, '**Echo:** still there');
  assert.deepEqual(items.map(item => item.kind), ['user', 'activity', 'assistant', 'user', 'activity', 'assistant']);
  assert.equal(bridge.sent('thread/resume').length, 1);
  assert.equal(bridge.sent('turn/start').at(-1).params.threadId, bridge.sent('thread/resume')[0].params.threadId);
  assert.equal(spawns(bridge), 2);
  await until(() => kills() === 2, 'the second server to stop');
  // So does showing the chat in a tab again, before anything is sent.
  await collect(bridge.request('GET', `/api/chats/${id}/stream`));
  await until(() => bridge.sent('thread/resume').length === 2, 'the thread to resume');
  assert.equal(spawns(bridge), 3);
  assert.equal(bridge.sent('turn/start').length, 2);
});

test('closing the tab stops the answer, lets go of the thread and keeps the conversation', async t => {
  const bridge = fixture(t, undefined, { grace: 30 });
  const id = randomUUID();
  bridge.open(id, 'a slow one');
  const page = bridge.request('GET', `/api/chats/${id}/stream`);
  const seen = page.events();
  let thread = null;
  for (let event = (await seen.next()).value; ; event = (await seen.next()).value) {
    thread ??= event.type === 'thread' ? event.thread : event.chat?.thread;
    if (thread && event.type === 'delta') break;
  }
  // The tab closes: its stream drops, and the browser says the chat is no longer shown.
  page.abort();
  bridge.close(id);
  await until(() => bridge.sent('thread/unsubscribe').length === 1, 'the thread to be let go');
  const order = bridge.sent().map(message => message.method).filter(method => method === 'turn/interrupt' || method === 'thread/unsubscribe');
  assert.deepEqual(order, ['turn/interrupt', 'thread/unsubscribe']);
  assert.equal(bridge.sent('thread/unsubscribe')[0].params.threadId, thread);
  // The chat is gone from this server, and the conversation is where Codex saved it.
  assert.equal((await bridge.request('GET', `/api/chats/${id}/stream`).head).status, 404);
  const [reopened] = await collect(bridge.request('GET', `/api/chats/${thread}/stream`));
  assert.equal(reopened.chat.active, false);
  assert.deepEqual(reopened.chat.items.map(item => item.kind), ['user', 'activity', 'assistant']);
  assert.match(reopened.chat.items.at(-1).text, /^(tick ?)+$/);
  const { items } = transcript(await collect(bridge.request('POST', `/api/chats/${thread}/messages`, { text: 'still here' })));
  assert.equal(items.at(-1).text, '**Echo:** still here');
  assert.equal(bridge.sent('thread/resume').length, 1);
});

test('a chat that is shown again, or still followed, outlives the tab that left', async t => {
  const bridge = fixture(t, undefined, { grace: 30 });
  const pause = () => new Promise(resolve => setTimeout(resolve, 120));
  // Closed and reopened at once: the tab that asks again keeps the chat.
  const id = randomUUID();
  bridge.open(id, 'hello');
  await collect(bridge.request('GET', `/api/chats/${id}/stream`));
  bridge.close(id);
  assert.equal((await collect(bridge.request('GET', `/api/chats/${id}/stream`))).length, 1);
  await pause();
  assert.equal(bridge.sent('thread/unsubscribe').length, 0);
  assert.equal((await bridge.request('GET', `/api/chats/${id}/stream`).head).status, 200);
  // Shown in two tabs: one closing does not stop the answer the other is following.
  const shared = randomUUID();
  bridge.open(shared, 'a slow one');
  const following = bridge.request('GET', `/api/chats/${shared}/stream`);
  const seen = following.events();
  assert.equal((await seen.next()).value.type, 'snapshot');
  bridge.close(shared);
  await pause();
  assert.equal(bridge.sent('turn/interrupt').length, 0);
  await bridge.request('POST', `/api/chats/${shared}/interrupt`, {}).text();
  for await (const event of seen) if (event.type === 'state') assert.equal(event.active, false);
  assert.equal(bridge.sent('thread/unsubscribe').length, 0);
  // A page that renames itself to its thread still shows the chat, even once the answer is done.
  const renamed = randomUUID();
  bridge.open(renamed, 'hello');
  const answered = await collect(bridge.request('GET', `/api/chats/${renamed}/stream`));
  const thread = answered.map(event => event.type === 'thread' ? event.thread : event.chat?.thread).find(Boolean);
  assert.ok(thread);
  bridge.close(renamed, thread);
  await pause();
  assert.equal(bridge.sent('thread/unsubscribe').length, 0);
  assert.equal((await bridge.request('GET', `/api/chats/${renamed}/stream`).head).status, 200);
  // A tab that loads another chat's address leaves the first one.
  const elsewhere = randomUUID();
  bridge.open(elsewhere, 'hello');
  await collect(bridge.request('GET', `/api/chats/${elsewhere}/stream`));
  bridge.close(thread, elsewhere);
  await until(() => bridge.sent('thread/unsubscribe').length === 1, 'the first chat to be let go');
  assert.equal(bridge.sent('thread/unsubscribe')[0].params.threadId, thread);
  assert.equal((await bridge.request('GET', `/api/chats/${elsewhere}/stream`).head).status, 200);
  // A chat this server never had is nothing to end.
  bridge.close(randomUUID());
  bridge.close('short');
  assert.equal(bridge.logs.filter(entry => entry.level === 'error' || entry.level === 'warn').length, 0);
});

test('follow-ups continue the thread; busy, malformed and unknown requests are refused', async t => {
  const bridge = fixture(t);
  const id = randomUUID();
  bridge.open(id, 'first');
  await collect(bridge.request('GET', `/api/chats/${id}/stream`));
  const reply = bridge.request('POST', `/api/chats/${id}/messages`, { text: 'second slow' });
  assert.equal((await reply.head).status, 200);
  const busy = bridge.request('POST', `/api/chats/${id}/messages`, { text: 'third' });
  assert.equal((await busy.head).status, 409);
  assert.equal(JSON.parse(await busy.text()).error.code, 'busy');
  assert.equal((await bridge.request('POST', `/api/chats/${id}/interrupt`, {}).head).status, 200);
  const { items, active } = transcript(await collect(reply));
  assert.equal(active, false);
  assert.deepEqual(items.map(item => item.kind), ['user', 'activity', 'assistant', 'user', 'activity', 'assistant']);
  assert.match(items.at(-1).text, /^(tick ?)+$/);
  assert.ok(items.every(item => item.done !== false));

  for (const [method, url, body, status] of [
    ['POST', `/api/chats/${id}/messages`, { text: '   ' }, 400],
    ['POST', `/api/chats/${id}/messages`, { text: 'x'.repeat(32_001) }, 400],
    ['POST', `/api/chats/${id}/messages`, {}, 400],
    ['GET', `/api/chats/${id}/messages`, undefined, 405],
    ['POST', `/api/chats/${id}/stream`, {}, 405],
    ['GET', `/api/chats/${randomUUID()}/stream`, undefined, 404],
    ['POST', `/api/chats/${randomUUID()}/messages`, { text: 'hello' }, 404],
    ['POST', '/api/chats', { harness: 'codex' }, 404],
    ['GET', '/api/chats/short/stream', undefined, 404],
    ['GET', '/api/processes', undefined, 404],
  ]) {
    const response = bridge.request(method, url, body);
    assert.equal((await response.head).status, status, `${method} ${url}`);
    assert.equal(typeof JSON.parse(await response.text()).error.message, 'string');
  }
  const malformed = bridge.request('POST', `/api/chats/${id}/messages`);
  bridge.server.dispatch({ type: 'http.request', id: 9001, method: 'POST', url: `/api/chats/${id}/messages`, headers: {}, body: '{not json' });
  await tick();
  assert.equal(bridge.posted.find(message => message.op === 'http.head' && message.id === 9001).status, 400);
  assert.equal((await malformed.head).status, 400);
});

test('failed turns and a crashed harness become error items, and the next message recovers', async t => {
  const bridge = fixture(t);
  const id = randomUUID();
  bridge.open(id, 'please fail');
  let { items } = transcript(await collect(bridge.request('GET', `/api/chats/${id}/stream`)));
  assert.deepEqual(items.at(-1), { id: items.at(-1).id, kind: 'error', text: 'The fake agent failed.' });
  ({ items } = transcript(await collect(bridge.request('POST', `/api/chats/${id}/messages`, { text: 'now crash' }))));
  assert.equal(items.at(-1).kind, 'error');
  assert.match(items.at(-1).text, /^Codex stopped \(exit code 3\): fake codex crashed on purpose$/);
  ({ items } = transcript(await collect(bridge.request('POST', `/api/chats/${id}/messages`, { text: 'back again' }))));
  assert.equal(items.at(-1).text, '**Echo:** back again');
  assert.equal(spawns(bridge), 2);
  // The new process resumed the same thread instead of starting the conversation over.
  assert.equal(bridge.sent('thread/resume').length, 1);
});

test('a Codex that cannot say which MCP servers it has answers nothing, and the next message asks a new one', async t => {
  const bridge = fixture(t);
  bridge.unreadable(true);
  const id = randomUUID();
  bridge.open(id, 'hello');
  let { items, active } = transcript(await collect(bridge.request('GET', `/api/chats/${id}/stream`)));
  assert.equal(active, false);
  assert.deepEqual(items.map(item => [item.kind, item.text]), [
    ['user', 'hello'],
    ['error', 'Codex did not report its configuration, so its MCP servers could not be kept out of this chat: the fake configuration is unreadable'],
  ]);
  // No thread, so no turn, ran with the servers on; the process that could not be asked was stopped.
  assert.deepEqual(bridge.sent().map(message => message.method).filter(method => /^(thread|turn)\//.test(method)), []);
  assert.deepEqual(bridge.posted.filter(message => message.op === 'process.kill'), [{ op: 'process.kill', process: 1 }]);
  // The same happens when a chat is only being shown, or a question is about to be asked.
  bridge.warm();
  await until(() => bridge.posted.filter(message => message.op === 'process.kill').length === 2, 'the second process to be stopped');
  assert.equal(bridge.sent('thread/start').length, 0);
  // Once the configuration can be read, the next message is answered by a new process.
  bridge.unreadable(false);
  ({ items } = transcript(await collect(bridge.request('POST', `/api/chats/${id}/messages`, { text: 'back again' }))));
  assert.equal(items.at(-1).text, '**Echo:** back again');
  assert.equal(spawns(bridge), 3);
  assert.deepEqual(bridge.sent('thread/start')[0].params.config.mcp_servers, { 'fake-tools': { enabled: false }, 'odd.tools': { enabled: false } });
});

test('a missing harness reports why instead of hanging', async t => {
  const bridge = fixture(t, []);
  const id = randomUUID();
  bridge.open(id, 'anyone there');
  const { items, active } = transcript(await collect(bridge.request('GET', `/api/chats/${id}/stream`)));
  assert.equal(active, false);
  assert.deepEqual(items.map(item => [item.kind, item.text]), [['user', 'anyone there'], ['error', 'Codex stopped: codex is not installed.']]);
});

test('a page that leaves stops receiving, while the turn carries on for the next page', async t => {
  const bridge = fixture(t);
  const id = randomUUID();
  bridge.open(id, 'a slow one');
  const first = bridge.request('GET', `/api/chats/${id}/stream`);
  const seen = first.events();
  assert.equal((await seen.next()).value.type, 'snapshot');
  first.abort();
  await tick();
  const sent = bridge.posted.filter(message => message.id === first.id && message.op === 'http.body').length;
  const second = bridge.request('GET', `/api/chats/${id}/stream`);
  const later = second.events();
  assert.equal((await later.next()).value.chat.active, true);
  await later.next();
  assert.equal(bridge.posted.filter(message => message.id === first.id && message.op === 'http.body').length, sent);
  assert.equal(bridge.posted.some(message => message.id === first.id && message.op === 'http.end'), false);
  await bridge.request('POST', `/api/chats/${id}/interrupt`, {}).text();
  for await (const event of later) if (event.type === 'state') assert.equal(event.active, false);
});

test('chat ids are capabilities: only the bridge creates chats, once per id', async t => {
  const bridge = fixture(t);
  const id = randomUUID();
  bridge.open(id, 'hello');
  bridge.open(id, 'hijack');
  bridge.open('short', 'hello');
  bridge.open(randomUUID(), 'hello', 'unknown-agent');
  const { items } = transcript(await collect(bridge.request('GET', `/api/chats/${id}/stream`)));
  assert.deepEqual(items.filter(item => item.kind === 'user').map(item => item.text), ['hello']);
  assert.equal(bridge.logs.filter(entry => entry.level === 'error').length, 3);
  assert.equal((await bridge.request('GET', '/api/chats/short/stream').head).status, 404);
});

test('markdown renders structure as elements and model text as text', () => {
  assert.equal(render('# Title\n\nSome **bold**, *italic*, ***both***, ~~gone~~ and `code`.'),
    '<h1>Title</h1><p>Some <strong>bold</strong>, <em>italic</em>, <strong><em>both</em></strong>, <del>gone</del> and <code>code</code>.</p>');
  assert.equal(render('<img src=x onerror="alert(1)"> & <script>alert(1)</script>'),
    '<p>&lt;img src=x onerror=&quot;alert(1)&quot;&gt; &amp; &lt;script&gt;alert(1)&lt;/script&gt;</p>');
  assert.equal(render('snake_case_name and 2 * 3 * 4 stay plain; _this_ is emphasis'),
    '<p>snake_case_name and 2 * 3 * 4 stay plain; <em>this</em> is emphasis</p>');
  assert.equal(render('line one  \nline two\nline three'), '<p>line one<br>line two\nline three</p>');
  assert.equal(render('\\*not emphasis\\* and \\`not code\\`'), '<p>*not emphasis* and `not code`</p>');
  assert.equal(render('---\n\n> quoted **text**\n> more'), '<hr><blockquote><p>quoted <strong>text</strong>\nmore</p></blockquote>');
});

test('markdown links open safely and only for web addresses', () => {
  const attributes = ' target="_blank" rel="noopener noreferrer"';
  assert.equal(render('[Zig](https://ziglang.org/download/) and <https://example.com/a>'),
    `<p><a href="https://ziglang.org/download/"${attributes}>Zig</a> and <a href="https://example.com/a"${attributes}>https://example.com/a</a></p>`);
  assert.equal(render('See https://example.com/path_(x). Then (https://example.org/a), ok?'),
    `<p>See <a href="https://example.com/path_(x)"${attributes}>https://example.com/path_(x)</a>. Then (<a href="https://example.org/a"${attributes}>https://example.org/a</a>), ok?</p>`);
  assert.equal(render('[run](javascript:alert(1)) [file](file:///etc/passwd) [data](data:text/html,x) [rel](/api/chats)'),
    '<p>run file data rel</p>');
  // An image is offered and nothing is asked of its site; other addresses stay text.
  const offer = (href, alt, about) => `<button class="image-offer" type="button" data-href="${href}" data-alt="${alt}" title="${href}"><span>Show image</span><span class="about">${about}</span></button>`;
  assert.equal(render('![chart](https://example.com/c.png)'), `<p>${offer('https://example.com/c.png', 'chart', 'chart · example.com')}</p>`);
  assert.equal(render('![a \\[b\\]](https://example.com:8443/a.jpg?q=what+was+said "t") ![](https://example.com/b.webp)'),
    `<p>${offer('https://example.com:8443/a.jpg?q=what+was+said', 'a [b]', 'a [b] · example.com:8443')} ${offer('https://example.com/b.webp', '', 'example.com')}</p>`);
  assert.equal(render('![plain](HTTP://example.com/c.png) ![js](javascript:alert(1)) ![data](data:image/png;base64,AAAA) !["x" onerror=y](https://e.com/a.png)'),
    `<p>${offer('HTTP://example.com/c.png', 'plain', 'plain · example.com')} js data ${offer('https://e.com/a.png', '&quot;x&quot; onerror=y', '&quot;x&quot; onerror=y · e.com')}</p>`);
  const drawn = renderMarkdown('![chart](https://127.0.0.1:9/c.png) and ![plain](HTTP://127.0.0.1:9/d.png)', { document });
  assert.equal(drawn[0].querySelectorAll('img').length, 0);
  // Asked for, it shows over HTTPS, a plain HTTP address upgraded, and opens full size as a link does.
  const picture = (href, alt, src = href) => `<a href="${href}"${attributes} class="image"><img src="${src}" alt="${alt}" referrerpolicy="no-referrer"></a>`;
  const [first, second] = drawn[0].querySelectorAll('button.image-offer');
  assert.equal(html([offeredImage(first)]), picture('https://127.0.0.1:9/c.png', 'chart'));
  assert.equal(html([offeredImage(second)]), picture('HTTP://127.0.0.1:9/d.png', 'plain', 'https://127.0.0.1:9/d.png'));
  assert.equal(render('[**bold** label](https://example.com "title")'), `<p><a href="https://example.com"${attributes}><strong>bold</strong> label</a></p>`);
});

test('markdown lists, code and tables', () => {
  assert.equal(render('Steps:\n1. one\n2. two\n   - nested `a`\n   - nested b\n3. three'),
    '<p>Steps:</p><ol><li>one</li><li>two<ul><li>nested <code>a</code></li><li>nested b</li></ul></li><li>three</li></ol>');
  assert.equal(render('- a\n\n  second paragraph\n- b\n\nafter'), '<ul><li><p>a</p><p>second paragraph</p></li><li>b</li></ul><p>after</p>');
  assert.equal(render('3. three\n4. four'), '<ol start="3"><li>three</li><li>four</li></ol>');
  assert.equal(render('```zig\nconst x = "<b>";\n\n// **not bold**\n```\nafter'),
    '<div class="code"><div class="code-head"><span>zig</span><button class="copy" type="button">Copy</button></div><pre><code>const x = &quot;&lt;b&gt;&quot;;\n\n// **not bold**</code></pre></div><p>after</p>');
  assert.equal(render('| Name | Count |\n|:-----|------:|\n| a\\|b | **1** |\n| c |'),
    '<div class="table"><table><thead><tr><th>Name</th><th class="right">Count</th></tr></thead><tbody><tr><td>a|b</td><td class="right"><strong>1</strong></td></tr><tr><td>c</td><td class="right"></td></tr></tbody></table></div>');
  assert.equal(render('a | b\nnot a table'), '<p>a | b\nnot a table</p>');
});

test('markdown that is still arriving closes what its last line opened', () => {
  assert.equal(render('The answer is **0.17', { streaming: true }), '<p>The answer is <strong>0.17</strong></p>');
  assert.equal(render('The answer is **0.17.1*', { streaming: true }), '<p>The answer is <strong>0.17.1</strong></p>');
  assert.equal(render('Run `zig bui', { streaming: true }), '<p>Run <code>zig bui</code></p>');
  assert.equal(render('See the [download page](https://zigl', { streaming: true }), '<p>See the download page</p>');
  assert.equal(render('```js\nlet a = `x', { streaming: true }),
    '<div class="code"><div class="code-head"><span>js</span><button class="copy" type="button">Copy</button></div><pre><code>let a = `x</code></pre></div>');
  // Settled text is left exactly as written.
  assert.equal(render('The answer is **0.17'), '<p>The answer is **0.17</p>');
});

test('the page client parses event streams split anywhere and reports refusals', async () => {
  const bytes = new TextEncoder().encode('data: {"type":"delta","text":"żółw"}\n\ndata: {"type":"state","active":false}\n\n');
  const body = new ReadableStream({
    start(controller) {
      // Split inside a frame and inside a multi-byte character.
      for (const [from, to] of [[0, 30], [30, 31], [31, 52], [52, bytes.length]]) controller.enqueue(bytes.slice(from, to));
      controller.close();
    },
  });
  const parsed = [];
  for await (const event of events(body)) parsed.push(event);
  assert.deepEqual(parsed, [{ type: 'delta', text: 'żółw' }, { type: 'state', active: false }]);

  const calls = [];
  const api = createApi('chat-id', async (url, init) => {
    calls.push([url, init?.method ?? 'GET', init?.body]);
    return url.endsWith('/interrupt') ? new Response('{}') : Response.json({ error: { code: 'busy', message: 'Wait.' } }, { status: 409 });
  });
  await assert.rejects(api.message('hi'), { name: 'ApiError', status: 409, code: 'busy', message: 'Wait.' });
  await api.interrupt();
  assert.deepEqual(calls, [['/api/chats/chat-id/messages', 'POST', '{"text":"hi"}'], ['/api/chats/chat-id/interrupt', 'POST', '{}']]);
});

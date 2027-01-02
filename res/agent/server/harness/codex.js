// Codex harness: one `codex app-server` child (JSON-RPC over stdio) shared by
// every chat, with one Codex thread per chat. Protocol reference:
// `codex app-server generate-ts`.
//
// Codex saves threads itself (`~/.codex/sessions`), so a chat's thread id
// reopens the conversation after the server, or Origami, has restarted.
//
// Codex needs about a second to prepare a new thread, so the server starts
// with a spare thread as soon as a question is about to be asked, keeps a
// spare ready while it runs, and stops once unused for a while.
//
// Every turn names its chat's model and reasoning effort. A chat starts with
// the pair last picked in any chat, `instant` before any pick, and keeps it
// until its own page picks another.

import { createRpc, RpcError } from '../jsonrpc.js';

export const id = 'codex';
export const name = 'Codex';
/** How long the app server is kept after its last use. */
export const idleTimeout = 30 * 60_000;
/** What answers until the user picks otherwise: ChatGPT's Instant. */
export const instant = { model: 'gpt-6-sol', effort: 'low' };
const modelPages = 5;

const instructions = [
  'You are answering from the address bar of the Origami web browser, where you take the place of a search engine.',
  'Answer the question directly and concisely in Markdown. Lead with the answer; skip preamble and offers of further help.',
  'Search the web when the answer needs current, local or sourced information, and link the pages you relied on.',
  'You are not working on a coding task: do not inspect, create or change files unless the user explicitly asks about this computer.',
].join(' ');

// An answer needs the model and web search. The rest of a coding agent — the
// user's plugins, apps, hooks and memories, image generation, sub-agents —
// would only lengthen every prompt and start processes for every thread.
const disabledFeatures = [
  'plugins', 'apps', 'hooks', 'memories', 'goals', 'image_generation', 'multi_agent', 'shell_tool', 'unified_exec',
  'computer_use', 'browser_use', 'sleep_tool', 'skill_search', 'tool_suggest',
];
const settings = {
  web_search: 'live',
  model_reasoning_effort: 'low',
  notify: [],
  include_apps_instructions: false,
  include_collaboration_mode_instructions: false,
  ...Object.fromEntries(disabledFeatures.map(feature => [`features.${feature}`, false])),
};

// Chatty notifications this harness never reads.
const ignoredNotifications = [
  'thread/tokenUsage/updated', 'account/rateLimits/updated', 'mcpServer/startupStatus/updated',
  'item/commandExecution/outputDelta', 'item/reasoning/textDelta', 'item/plan/delta', 'skills/changed',
];
const historyPage = 50;
const historyPages = 40;

function searchDetail(item) {
  const action = item.action;
  if (action?.type === 'open_page' && action.url) return action.url;
  if (action?.type === 'find_in_page' && action.pattern) return action.pattern;
  if (action?.type === 'search') return action.query || action.queries?.join(', ') || item.query || '';
  return item.query || '';
}

/** Codex thread item → chat item, or null for items the chat does not show. */
function present(item, done) {
  switch (item?.type) {
    case 'agentMessage':
      // Commentary narrates the work between tool calls; the answer follows it.
      return { id: item.id, kind: 'assistant', quiet: item.phase === 'commentary', done, ...(done ? { text: item.text ?? '' } : {}) };
    case 'reasoning': {
      const summary = (item.summary ?? []).join('\n\n');
      return { id: item.id, kind: 'activity', label: done ? 'Thought' : 'Thinking', done, ...(done && summary ? { text: summary } : {}) };
    }
    case 'webSearch':
      return { id: item.id, kind: 'activity', label: done ? 'Searched the web' : 'Searching the web', detail: searchDetail(item), done };
    case 'commandExecution':
      return { id: item.id, kind: 'activity', label: done ? 'Ran a command' : 'Running a command', detail: item.command ?? '', done };
    case 'mcpToolCall':
      return { id: item.id, kind: 'activity', label: done ? 'Used a tool' : 'Using a tool', detail: `${item.server} · ${item.tool}`, done };
    default:
      return null;
  }
}

/** A saved turn → chat items. A live turn's question is already in the chat; a saved one is not. */
function saved(turn) {
  const items = [];
  for (const item of turn.items ?? []) {
    if (item?.type === 'userMessage') {
      const text = (item.content ?? []).filter(part => part?.type === 'text').map(part => part.text).join('\n');
      if (text) items.push({ id: item.id, kind: 'user', text });
    } else {
      const shown = present(item, true);
      if (shown) items.push(shown);
    }
  }
  if (turn.status === 'failed' && turn.error?.message) items.push({ id: `${turn.id}-error`, kind: 'error', text: turn.error.message });
  return items;
}

/**
 * @param {{
 *   spawn: (handlers: object) => { write: (data: string) => void, kill: () => void },
 *   workspace: string,
 *   client: { name: string, title: string, version: string },
 *   idle?: number,
 *   log?: (level: string, message: string) => void,
 * }} context
 */
export function createCodex({ spawn, workspace, client, idle = idleTimeout, log = () => {} }) {
  let connection = null;
  let countdown = 0;
  // The models this account can use, read once from the first server: a promise of a list.
  let catalog = null;
  // That list, once it has been read.
  let known = null;
  // The model and effort new chats start with: the last pick in any chat, or null for `instant`.
  let preferred = null;

  function connect() {
    if (connection) return connection;
    const threads = new Map();
    let child = null;
    let stderr = '';
    const rpc = createRpc({
      write: line => child.write(line),
      onNotification: (method, params) => threads.get(params?.threadId)?.notify(method, params),
      // Threads run read-only with approvals off, so nothing here is ever granted.
      onRequest: method => {
        if (method === 'item/commandExecution/requestApproval' || method === 'item/fileChange/requestApproval') return { decision: 'decline' };
        if (method === 'execCommandApproval' || method === 'applyPatchApproval') return { decision: 'denied' };
        throw new RpcError({ code: -32601, message: `Origami does not support ${method}.` });
      },
      onInvalid: line => log('debug', `codex: unparsed output: ${line.slice(0, 200)}`),
    });
    const current = { rpc, threads, ready: null, config: settings, spare: null, turns: 0, stop: () => child.kill() };
    connection = current;
    child = spawn({
      stdout: text => rpc.receive(text),
      stderr: text => { stderr = (stderr + text).slice(-1200); },
      exit: ({ code, message }) => {
        if (connection === current) connection = null;
        const detail = message || stderr.trim().split('\n').pop() || '';
        const error = new Error(`Codex stopped${code === null ? '' : ` (exit code ${code})`}${detail ? `: ${detail}` : '.'}`);
        rpc.close(error);
        for (const thread of [...threads.values()]) thread.closed(error);
        threads.clear();
      },
    });
    current.ready = rpc.request('initialize', {
      clientInfo: client,
      capabilities: { experimentalApi: false, requestAttestation: false, optOutNotificationMethods: ignoredNotifications },
    }).then(async () => {
      rpc.notify('initialized');
      current.config = { ...settings, ...await withoutServers(rpc) };
    });
    // A failed handshake is reported by whichever send() awaits it. Nothing can be asked of
    // this server: the next question starts another, which reads the configuration afresh.
    current.ready.catch(error => {
      if (connection !== current) return;
      connection = null;
      threads.clear();
      rpc.close(error);
      current.stop();
    });
    // The first turn names its model, so the catalog is read alongside the first thread.
    models(current).catch(() => {});
    return current;
  }

  /** The models a chat can pick from. Fetching them costs Codex a request to OpenAI, so it happens once. */
  function models(current) {
    if (catalog) return catalog;
    const reading = current.ready.then(() => listModels(current.rpc));
    catalog = reading;
    reading.then(list => { known = list; }, () => { if (catalog === reading) catalog = null; });
    return reading;
  }
  async function listModels(rpc) {
    const all = [];
    let cursor = null;
    for (let page = 0; page < modelPages; page++) {
      const result = await rpc.request('model/list', { cursor, limit: 100, includeHidden: false });
      all.push(...result.data ?? []);
      cursor = result.nextCursor;
      if (!cursor) break;
    }
    return all.filter(model => model && !model.hidden && model.model).map(model => ({
      id: model.model,
      name: model.displayName || model.model,
      efforts: (model.supportedReasoningEfforts ?? []).map(option => option.reasoningEffort),
      defaultEffort: model.defaultReasoningEffort ?? null,
      isDefault: Boolean(model.isDefault),
    }));
  }
  /** `wanted`, else Instant, else Codex's own default; an effort the model lacks becomes its default. */
  function choose(list, wanted) {
    wanted ??= instant;
    const model = list.find(entry => entry.id === wanted.model) ?? list.find(entry => entry.id === instant.model) ?? list.find(entry => entry.isDefault) ?? list[0];
    if (!model) return null;
    const effort = model.efforts.includes(wanted.effort) ? wanted.effort : model.defaultEffort ?? model.efforts[0] ?? null;
    return { model: model.id, effort };
  }
  /** The model and effort for the next turn of a chat that wants `wanted`, or null to leave Codex's configuration alone. */
  async function selected(current, wanted) {
    try {
      return choose(await models(current), wanted);
    } catch (error) {
      log('warn', `codex: could not list the models: ${error?.message || error}`);
      return null;
    }
  }

  /**
   * The user's MCP servers would start with every thread. None is needed to answer, and an
   * answer is written from pages of the web, which must not get to use the user's tools. So
   * every server is turned off, by name and in one table: a dotted key such as
   * `mcp_servers.a.b.enabled` cannot name the server `a.b`, which Codex accepts. When Codex
   * does not say which servers it has, no thread is started.
   */
  async function withoutServers(rpc) {
    const unknown = detail => new Error(`Codex did not report its configuration, so its MCP servers could not be kept out of this chat${detail ? `: ${detail}` : '.'}`);
    let result;
    try {
      result = await rpc.request('config/read', { includeLayers: false });
    } catch (error) {
      if (!(error instanceof RpcError)) throw error;
      throw unknown(error.message);
    }
    const isTable = value => value !== null && typeof value === 'object' && !Array.isArray(value);
    const servers = isTable(result?.config) ? result.config.mcp_servers ?? {} : null;
    if (!isTable(servers)) throw unknown('');
    const names = Object.keys(servers);
    return names.length ? { mcp_servers: Object.fromEntries(names.map(server => [server, { enabled: false }])) } : {};
  }

  function threadSettings(current, wanted) {
    // Known once the catalog is: a thread is then prepared for the model its turn will use.
    const choice = known && choose(known, wanted);
    return {
      cwd: workspace, approvalPolicy: 'never', sandbox: 'read-only', developerInstructions: instructions, config: current.config,
      ...(choice ? { model: choice.model } : {}),
    };
  }

  /** The thread the next new chat will use, started ahead of it. Unused, it leaves nothing behind. */
  function spare(current) {
    if (current.spare) return current.spare;
    const starting = current.ready.then(() => current.rpc.request('thread/start', threadSettings(current, preferred))).then(result => result.thread.id);
    current.spare = starting;
    starting.catch(() => { if (current.spare === starting) current.spare = null; });
    return starting;
  }
  function takeSpare(current) {
    const thread = spare(current);
    current.spare = null;
    thread.then(() => { if (connection === current) spare(current); }, () => {});
    return thread;
  }

  // The server is kept while turns run and for `idle` after its last use.
  function hold(current) {
    current.turns++;
    clearTimeout(countdown);
    countdown = 0;
  }
  function release(current) {
    current.turns--;
    rest();
  }
  function rest() {
    clearTimeout(countdown);
    countdown = 0;
    const current = connection;
    if (!current || current.turns > 0) return;
    countdown = setTimeout(() => {
      if (connection !== current || current.turns > 0) return;
      log('debug', 'codex: idle, stopping the app server');
      // Chats keep their thread ids and resume them on the next server.
      connection = null;
      current.threads.clear();
      current.rpc.close(new Error('Codex was idle.'));
      current.stop();
    }, idle);
    // Under Node, where the tests run this module, a pending countdown must not keep the process alive.
    countdown.unref?.();
  }

  /** The catalog and what a chat that wants `wanted` uses from it, for the chat page's model picker. */
  async function options(wanted) {
    const current = connect();
    hold(current);
    try {
      const list = await models(current);
      return { models: list.map(({ id: model, name: label, efforts, defaultEffort }) => ({ id: model, name: label, efforts, defaultEffort })), ...choose(list, wanted) };
    } catch (error) {
      if (!(error instanceof RpcError)) throw error;
      // An older Codex without a catalog: its configured model answers, and there is nothing to pick.
      return { models: [], model: null, effort: null };
    } finally {
      release(current);
    }
  }

  return {
    id,
    name,
    /** A question is about to be asked: have the server running and a thread ready for it. */
    warm() {
      spare(connect()).catch(error => log('debug', `codex: warm-up failed: ${error.message}`));
      rest();
    },
    /** @param {{ emit: (event: object) => void, thread?: string }} options `thread` continues a saved conversation. */
    createSession({ emit, thread: savedThread = null }) {
      let owner = null; // the connection this thread is loaded in
      let threadId = savedThread;
      let attaching = null;
      let turn = null;
      let closed = false;
      // This chat's model and effort: what new chats started with when it did, until its page picks.
      let wanted = preferred;

      function stop(running) {
        if (!running.id || running.stopping) return;
        running.stopping = true;
        owner?.rpc.request('turn/interrupt', { threadId, turnId: running.id }).catch(error => log('warn', `codex: interrupt failed: ${error.message}`));
      }

      const thread = {
        notify(method, params) {
          switch (method) {
            case 'turn/started':
              if (turn && params.turn?.id) {
                turn.id = params.turn.id;
                if (turn.interrupted) stop(turn);
              }
              break;
            case 'item/started':
            case 'item/completed': {
              const item = present(params.item, method === 'item/completed');
              if (item) emit({ type: 'item', item });
              break;
            }
            case 'item/agentMessage/delta':
              if (turn && !turn.answered) {
                turn.answered = true;
                log('debug', `codex: first text ${Math.round(performance.now() - turn.began)} ms after the question (thread ready after ${Math.round(turn.ready - turn.began)} ms)`);
              }
              if (params.delta) emit({ type: 'delta', id: params.itemId, text: params.delta });
              break;
            case 'item/reasoning/summaryTextDelta':
              if (params.delta) emit({ type: 'delta', id: params.itemId, text: params.delta });
              break;
            case 'item/reasoning/summaryPartAdded':
              if (params.summaryIndex > 0) emit({ type: 'delta', id: params.itemId, text: '\n\n' });
              break;
            case 'error':
              if (!params.willRetry) turn?.reject(new Error(params.error?.message || 'Codex reported an error.'));
              break;
            case 'turn/completed': {
              const { status, error } = params.turn ?? {};
              if (status === 'failed') turn?.reject(new Error(error?.message || 'Codex could not finish this turn.'));
              else turn?.resolve();
              break;
            }
          }
        },
        closed(error) { turn?.reject(error); },
      };

      /** Loads this chat's thread into `current`: a spare one for a new chat, the saved one otherwise. */
      function attach(current) {
        if (owner === current) return Promise.resolve();
        if (attaching?.current === current) return attaching.done;
        const attempt = { current, done: null };
        attempt.done = (async () => {
          await current.ready;
          if (threadId) await current.rpc.request('thread/resume', { threadId, ...threadSettings(current, wanted), excludeTurns: true });
          else {
            threadId = await takeSpare(current);
            emit({ type: 'thread', thread: threadId });
          }
          if (closed || connection !== current) return;
          owner = current;
          current.threads.set(threadId, thread);
        })().finally(() => { if (attaching === attempt) attaching = null; });
        attaching = attempt;
        return attempt.done;
      }

      return {
        async send(text) {
          const running = { id: null, interrupted: false, stopping: false, answered: false, began: performance.now(), ready: 0, resolve: null, reject: null };
          const finished = new Promise((resolve, reject) => { running.resolve = resolve; running.reject = reject; });
          finished.catch(() => {});
          turn = running;
          const current = connect();
          hold(current);
          try {
            const [, choice] = await Promise.all([attach(current), selected(current, wanted)]);
            if (owner !== current) throw new Error('Codex stopped.');
            running.ready = performance.now();
            if (running.interrupted) return;
            const result = await current.rpc.request('turn/start', {
              threadId,
              input: [{ type: 'text', text, text_elements: [] }],
              ...(choice ? { model: choice.model, effort: choice.effort } : {}),
            });
            running.id ??= result?.turn?.id ?? null;
            if (running.interrupted) stop(running);
            await finished;
          } finally {
            if (turn === running) turn = null;
            release(current);
          }
        },
        async interrupt() {
          if (!turn) return;
          turn.interrupted = true;
          stop(turn);
        },
        options: () => options(wanted),
        /** Picks the model and effort for this chat's later turns and for chats yet to start; null when the catalog has no such pair. */
        async configure({ model, effort } = {}) {
          const current = await options(wanted);
          const entry = current.models.find(candidate => candidate.id === model);
          if (!entry || !entry.efforts.includes(effort)) return null;
          wanted = preferred = { model, effort };
          return { ...current, model, effort };
        },
        /** A tab shows this chat: have its thread loaded before a message is sent. */
        warm() {
          const current = connect();
          hold(current);
          attach(current).catch(error => log('debug', `codex: warm-up failed: ${error.message}`)).finally(() => release(current));
        },
        /**
         * The saved conversation as chat items, or null when Codex has no such
         * thread or Origami did not start it: a chat page must not be a way into
         * the user's other Codex work.
         */
        async history() {
          const current = connect();
          hold(current);
          try {
            await current.ready;
            let found;
            try {
              found = (await current.rpc.request('thread/read', { threadId, includeTurns: false })).thread;
            } catch (error) {
              if (error instanceof RpcError) return null;
              throw error;
            }
            if (found?.originator !== client.name) return null;
            const items = [];
            let cursor = null;
            for (let page = 0; page < historyPages; page++) {
              const turns = await current.rpc.request('thread/turns/list', { threadId, cursor, limit: historyPage, sortDirection: 'asc', itemsView: 'full' });
              for (const entry of turns.data ?? []) items.push(...saved(entry));
              cursor = turns.nextCursor;
              if (!cursor) break;
            }
            return items;
          } finally {
            release(current);
          }
        },
        close() {
          closed = true;
          const loaded = owner;
          owner = null;
          if (!loaded) return;
          loaded.threads.delete(threadId);
          // Codex unloads a thread once nobody subscribes to it. The conversation stays saved.
          if (loaded === connection) loaded.rpc.request('thread/unsubscribe', { threadId }).catch(error => log('debug', `codex: unsubscribe failed: ${error.message}`));
        },
      };
    },
  };
}

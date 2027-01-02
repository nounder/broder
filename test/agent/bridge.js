// Stand-in for the native bridge (src/agent.zig): it starts harness
// processes, and it carries HTTP requests into the server and its responses
// back out through the same serialized messages the real bridge uses. A
// "process" here is a WebSocket to test/fixture.zig's fake Codex, which
// takes stdin as text messages and answers {"stdout"|"stderr": text} and
// {"exit": code}.
import { createServer } from '/res/agent/server/server.js';

/** One streamed response: an async queue of body text that ends with the response. */
function createResponse() {
  const chunks = [];
  let wake = null;
  let ended = false;
  let resolveHead;
  const head = new Promise(resolve => { resolveHead = resolve; });
  const notify = () => { wake?.(); wake = null; };
  async function* body() {
    for (;;) {
      while (chunks.length) yield chunks.shift();
      if (ended) return;
      await new Promise(resolve => { wake = resolve; });
    }
  }
  return {
    head,
    setHead: resolveHead,
    push(data) { chunks.push(data); notify(); },
    end() { ended = true; notify(); },
    body,
    async text() { let text = ''; for await (const chunk of body()) text += chunk; return text; },
    /** Parsed `data:` frames of an event stream, as they arrive. */
    async *events() {
      let buffer = '';
      for await (const chunk of body()) {
        buffer += chunk;
        let end;
        while ((end = buffer.indexOf('\n\n')) >= 0) {
          const frame = buffer.slice(0, end);
          buffer = buffer.slice(end + 2);
          if (frame.startsWith('data: ')) yield JSON.parse(frame.slice(6));
        }
      }
    },
  };
}

/** A new workspace name; the fixture keeps each workspace's saved threads apart. */
const newWorkspace = () => `origami-agent-${crypto.randomUUID()}`;

/**
 * @param {{ harnesses?: string[], verbose?: boolean, idle?: number, grace?: number, workspace?: string }} options
 *   `harnesses` are the installed harness ids, like the native launch table.
 *   `idle` shortens how long an unused harness process is kept, and `grace` how long a
 *   chat outlives its last tab; `workspace` reuses a
 *   workspace, as a restarted browser does.
 */
export function createBridge({ harnesses = ['codex'], verbose = false, idle, grace, workspace = newWorkspace() }) {
  const children = new Map();
  const responses = new Map();
  const posted = [];
  const logs = [];
  let sequence = 0;
  let server;
  let unreadable = false;

  /** A fake Codex process for `process`, in `workspace`. */
  function start(process) {
    const event = (name, extra) => server.dispatch({ type: 'process', process, event: name, ...extra });
    const socket = new WebSocket(`ws://${location.host}/codex?workspace=${workspace}${unreadable ? '&config=unreadable' : ''}`);
    const child = { socket, queue: [], code: undefined };
    children.set(process, child);
    socket.onopen = () => { for (const data of child.queue.splice(0)) socket.send(data); };
    socket.onmessage = ({ data }) => {
      const message = JSON.parse(data);
      if ('stdout' in message) {
        if (verbose) console.log(`← ${message.stdout}`);
        event('stdout', { data: message.stdout });
      }
      if ('stderr' in message) event('stderr', { data: message.stderr });
      if ('exit' in message) child.code = message.exit;
    };
    socket.onclose = () => { if (children.delete(process)) event('exit', { code: child.code }); };
  }

  function post(message) {
    posted.push(message);
    switch (message.op) {
      case 'log':
        logs.push(message);
        if (verbose) console.log(`[${message.level}] ${message.message}`);
        break;
      case 'http.head': responses.get(message.id)?.setHead({ status: message.status, headers: message.headers }); break;
      case 'http.body': responses.get(message.id)?.push(message.data); break;
      case 'http.end': responses.get(message.id)?.end(); responses.delete(message.id); break;
      case 'process.spawn':
        if (!harnesses.includes(message.harness)) {
          queueMicrotask(() => server.dispatch({ type: 'process', process: message.process, event: 'exit', message: `${message.harness} is not installed.` }));
          break;
        }
        start(message.process);
        break;
      case 'process.write': {
        if (verbose) console.log(`→ ${message.data}`);
        const child = children.get(message.process);
        if (child?.socket.readyState === WebSocket.OPEN) child.socket.send(message.data);
        else child?.queue.push(message.data);
        break;
      }
      case 'process.kill': children.get(message.process)?.socket.close(); break;
    }
  }

  server = createServer({ post, config: { origin: 'http://127.0.0.1:1', workspace, version: '0.0.0-test', idle, grace } });

  return {
    server,
    workspace,
    posted,
    logs,
    /** What the browser does when the tab showing a chat closes, or goes elsewhere: to the chat `next`, if it is one. */
    close(id, next) { server.dispatch({ type: 'chat.close', id, next }); },
    /** What the palette does when the user selects the agent result. */
    warm(harness = 'codex') { server.dispatch({ type: 'warm', harness }); },
    /** The JSON-RPC requests written to harness processes so far, optionally of one method. */
    sent(method) {
      const all = posted.filter(message => message.op === 'process.write').map(message => JSON.parse(message.data));
      return method ? all.filter(message => message.method === method) : all;
    },
    /** What the palette does when an agent row is activated. */
    open(id, prompt, harness = 'codex') { server.dispatch({ type: 'chat.open', id, harness, prompt }); },
    /** One HTTP request, serialized as the native front door does it. */
    request(method, url, body) {
      const id = ++sequence;
      const response = createResponse();
      responses.set(id, response);
      server.dispatch({ type: 'http.request', id, method, url, headers: body === undefined ? {} : { 'content-type': 'application/json' }, body: body === undefined ? undefined : JSON.stringify(body) });
      return Object.assign(response, { id, abort: () => { server.dispatch({ type: 'http.abort', id }); response.end(); } });
    },
    /** Whether the Codex processes started from now on fail to read their configuration. */
    unreadable(broken) { unreadable = broken; },
    stop() { for (const child of children.values()) child.socket.close(); },
  };
}

// Minimal, safe Markdown → DOM for agent answers. It creates elements and text
// nodes and never parses HTML, so model output cannot inject markup. It covers
// what agents write: headings, paragraphs, emphasis, inline and fenced code,
// links, images, lists, block quotes, rules and tables.

const maxDepth = 8;
const fenceOpen = /^ {0,3}(`{3,}|~{3,})[ \t]*([\w+#.-]*)/;
const headingLine = /^ {0,3}(#{1,6})[ \t]+(.*?)[ \t]*#*[ \t]*$/;
const ruleLine = /^ {0,3}([-*_])(?:[ \t]*\1){2,}[ \t]*$/;
const itemLine = /^( *)([-*+]|\d{1,9}[.)])(?:[ \t]+(.*))?$/;
const quoteLine = /^ {0,3}>[ \t]?(.*)$/;
const dividerLine = /^ *\|? *:?-+:? *(?:\| *:?-+:? *)*\|? *$/;
const safeLink = /^(?:https?:\/\/|mailto:)/i;
// Images load only over HTTPS, which is also all the page's content security
// policy allows: an `http:` image is asked for over HTTPS instead, which most
// hosts serve, and becomes a link if that fails.
const safeImage = /^https?:\/\/[^\s]+$/i;

const inlineToken = new RegExp([
  String.raw`\\(?<escaped>[!-/:-@\[-\`{-~])`,
  String.raw`(?<!\`)(?<ticks>\`+)(?!\`)(?<code>[\s\S]*?[^\`])\k<ticks>(?!\`)`,
  String.raw`(?<image>!?)\[(?<label>(?:\\.|[^\[\]\\])*)\]\(\s*<?(?<href>(?:\\.|[^\s()<>\\]|\([^\s()<>]*\))*)>?(?:\s+(?:"[^"]*"|'[^']*'))?\s*\)`,
  String.raw`\*\*\*(?=\S)(?<both>[\s\S]*?\S)\*\*\*`,
  String.raw`\*\*(?=\S)(?<strong>[\s\S]*?\S)\*\*`,
  String.raw`(?<![A-Za-z0-9_])__(?=\S)(?<strongUnder>[\s\S]*?\S)__(?![A-Za-z0-9_])`,
  String.raw`\*(?=[^\s*])(?<em>[\s\S]*?[^\s*])\*`,
  String.raw`(?<![A-Za-z0-9_])_(?=[^\s_])(?<emUnder>[\s\S]*?[^\s_])_(?![A-Za-z0-9_])`,
  String.raw`~~(?=\S)(?<strike>[\s\S]*?\S)~~`,
  String.raw`<(?<auto>https?:\/\/[^\s<>]+)>`,
  String.raw`(?<![A-Za-z0-9])(?<bare>https?:\/\/[^\s<>\`]+)`,
  String.raw`(?<hard>(?: {2,}|\\)\n)`,
].join('|'), 'g');

function element(doc, tag, className) {
  const node = doc.createElement(tag);
  if (className) node.className = className;
  return node;
}
function wrap(doc, tag, text, depth) {
  const node = element(doc, tag);
  inline(doc, node, text, depth + 1);
  return node;
}
export function anchor(doc, href) {
  const node = element(doc, 'a');
  node.setAttribute('href', href);
  // Answers open sources beside the chat, without a referrer or opener.
  node.setAttribute('target', '_blank');
  node.setAttribute('rel', 'noopener noreferrer');
  return node;
}
function link(doc, href, depth, label) {
  const node = anchor(doc, href);
  if (label === undefined) node.textContent = href; else inline(doc, node, label, depth + 1);
  return node;
}
/**
 * An image is offered, not loaded. Asking for it tells its server the address, and a page the
 * agent read can have had that address written with words of the conversation in it. The offer
 * names the site, and the chat page shows the image once the user asks for it (see chat.js).
 */
function image(doc, href, alt) {
  const node = element(doc, 'button', 'image-offer');
  node.setAttribute('type', 'button');
  node.setAttribute('data-href', href);
  node.setAttribute('data-alt', alt);
  node.setAttribute('title', href);
  const show = element(doc, 'span');
  show.textContent = 'Show image';
  const about = element(doc, 'span', 'about');
  let site = '';
  try { site = new URL(href).host; } catch { /* named by its address alone */ }
  about.textContent = [alt, site].filter(Boolean).join(' · ');
  node.append(show, about);
  return node;
}
/** The image an offer stands for, opening full size beside the chat. One that fails to load becomes a link (see chat.js). */
export function offeredImage(offer) {
  const doc = offer.ownerDocument;
  const { href, alt } = offer.dataset;
  const node = anchor(doc, href);
  node.className = 'image';
  const picture = element(doc, 'img');
  picture.setAttribute('src', href.replace(/^http:/i, 'https:'));
  picture.setAttribute('alt', alt);
  picture.setAttribute('referrerpolicy', 'no-referrer');
  node.append(picture);
  return node;
}

function inline(doc, parent, text, depth = 0) {
  if (depth > maxDepth) { parent.append(doc.createTextNode(text)); return; }
  let last = 0;
  const plain = end => { if (end > last) parent.append(doc.createTextNode(text.slice(last, end))); };
  for (const match of text.matchAll(inlineToken)) {
    const token = match.groups;
    let consumed = match[0].length;
    plain(match.index);
    if (token.escaped !== undefined) parent.append(doc.createTextNode(token.escaped));
    else if (token.code !== undefined) {
      const node = element(doc, 'code');
      node.textContent = /^ .*[^ ].* $|^ [^ ] $/s.test(token.code) ? token.code.slice(1, -1) : token.code;
      parent.append(node);
    } else if (token.label !== undefined) {
      const href = token.href.replace(/\\(.)/g, '$1');
      const label = token.label || (token.image ? 'image' : href);
      if (token.image && safeImage.test(href)) parent.append(image(doc, href, token.label.replace(/\\(.)/g, '$1')));
      else if (safeLink.test(href)) parent.append(link(doc, href, depth, label)); else inline(doc, parent, label, depth + 1);
    } else if (token.both !== undefined) {
      const strong = element(doc, 'strong');
      strong.append(wrap(doc, 'em', token.both, depth));
      parent.append(strong);
    } else if (token.strong !== undefined || token.strongUnder !== undefined) parent.append(wrap(doc, 'strong', token.strong ?? token.strongUnder, depth));
    else if (token.em !== undefined || token.emUnder !== undefined) parent.append(wrap(doc, 'em', token.em ?? token.emUnder, depth));
    else if (token.strike !== undefined) parent.append(wrap(doc, 'del', token.strike, depth));
    else if (token.auto !== undefined) parent.append(link(doc, token.auto, depth));
    else if (token.bare !== undefined) {
      // Sentence punctuation after a bare address is not part of it.
      let href = token.bare.replace(/[.,;:!?'"*_~]+$/, '');
      while (/[)\]}]$/.test(href) && href.split(/[([{]/).length <= href.split(/[)\]}]/).length - 1) href = href.slice(0, -1);
      consumed = href.length;
      parent.append(link(doc, href, depth));
    } else if (token.hard !== undefined) parent.append(element(doc, 'br'));
    last = match.index + consumed;
  }
  plain(text.length);
}

function codeBlock(doc, text, language) {
  const root = element(doc, 'div', 'code');
  const head = element(doc, 'div', 'code-head');
  const name = element(doc, 'span');
  name.textContent = language || 'text';
  const copy = element(doc, 'button', 'copy');
  copy.setAttribute('type', 'button');
  copy.textContent = 'Copy';
  head.append(name, copy);
  const pre = element(doc, 'pre');
  const code = element(doc, 'code');
  code.textContent = text;
  pre.append(code);
  root.append(head, pre);
  return root;
}

const leading = line => line.length - line.trimStart().length;
function cells(line) {
  let text = line.trim();
  if (text.startsWith('|')) text = text.slice(1);
  if (text.endsWith('|') && !text.endsWith('\\|')) text = text.slice(0, -1);
  return text.split(/(?<!\\)\|/).map(cell => cell.trim().replaceAll('\\|', '|'));
}
function tableAt(lines, index) {
  return lines[index].includes('|') && index + 1 < lines.length && lines[index + 1].includes('-') && dividerLine.test(lines[index + 1]) &&
    cells(lines[index]).length === cells(lines[index + 1]).length;
}
function table(doc, lines, depth) {
  const alignment = cells(lines[1]).map(cell => cell.startsWith(':') && cell.endsWith(':') ? 'center' : cell.endsWith(':') ? 'right' : '');
  const row = (tag, values) => {
    const node = element(doc, 'tr');
    alignment.forEach((align, column) => {
      const cell = element(doc, tag, align);
      inline(doc, cell, values[column] ?? '', depth + 1);
      node.append(cell);
    });
    return node;
  };
  const head = element(doc, 'thead');
  head.append(row('th', cells(lines[0])));
  const body = element(doc, 'tbody');
  for (const line of lines.slice(2)) body.append(row('td', cells(line)));
  const grid = element(doc, 'table');
  grid.append(head, body);
  const root = element(doc, 'div', 'table');
  root.append(grid);
  return root;
}

// A list runs until a line that is neither an item, nor indented under one,
// nor the unindented continuation of an item's paragraph.
function listEnd(lines, start) {
  const base = itemLine.exec(lines[start])[1].length;
  let index = start + 1;
  while (index < lines.length) {
    const line = lines[index];
    if (!line.trim()) {
      let next = index + 1;
      while (next < lines.length && !lines[next].trim()) next++;
      if (next >= lines.length) break;
      const item = itemLine.exec(lines[next]);
      if (leading(lines[next]) <= base && !(item && !ruleLine.test(lines[next]))) break;
      index = next;
    } else if (leading(line) <= base && (ruleLine.test(line) || fenceOpen.test(line) || headingLine.test(line) || quoteLine.test(line))) break;
    else index++;
  }
  return index;
}
function list(doc, lines, depth) {
  const first = itemLine.exec(lines[0]);
  const base = first[1].length;
  const ordered = /\d/.test(first[2]);
  const root = element(doc, ordered ? 'ol' : 'ul');
  if (ordered && parseInt(first[2], 10) !== 1) root.setAttribute('start', String(parseInt(first[2], 10)));
  let body = null;
  let offset = 0;
  const flush = () => {
    if (!body) return;
    const item = element(doc, 'li');
    const children = blocks(doc, body, depth + 1);
    // A tight item is its text, not a paragraph.
    if (children[0]?.tagName === 'P' && children.slice(1).every(child => child.tagName === 'UL' || child.tagName === 'OL')) {
      item.append(...children[0].childNodes, ...children.slice(1));
    } else item.append(...children);
    root.append(item);
  };
  for (const line of lines) {
    const match = itemLine.exec(line);
    if (match && match[1].length <= base + 1 && !ruleLine.test(line)) {
      flush();
      offset = match[1].length + match[2].length + 1;
      body = [match[3] ?? ''];
    } else body.push(line.slice(Math.min(offset, leading(line))));
  }
  flush();
  return root;
}

function interrupts(lines, index) {
  const line = lines[index];
  if (!line.trim() || fenceOpen.test(line) || headingLine.test(line) || ruleLine.test(line) || quoteLine.test(line) || tableAt(lines, index)) return true;
  const item = itemLine.exec(line);
  return Boolean(item && item[3] && (!/\d/.test(item[2]) || parseInt(item[2], 10) === 1));
}

function blocks(doc, lines, depth) {
  const nodes = [];
  let index = 0;
  while (index < lines.length) {
    const line = lines[index];
    let match;
    if (!line.trim()) index++;
    else if ((match = fenceOpen.exec(line))) {
      const closing = new RegExp(`^ {0,3}${match[1][0]}{${match[1].length},}[ \\t]*$`);
      const body = [];
      for (index++; index < lines.length && !closing.test(lines[index]); index++) body.push(lines[index]);
      index++; // the closing fence, or the end of text that is still arriving
      nodes.push(codeBlock(doc, body.join('\n'), match[2]));
    } else if ((match = headingLine.exec(line))) {
      nodes.push(wrap(doc, `h${match[1].length}`, match[2], depth));
      index++;
    } else if (ruleLine.test(line)) {
      nodes.push(element(doc, 'hr'));
      index++;
    } else if (depth < maxDepth && quoteLine.test(line)) {
      const body = [];
      for (; index < lines.length && (match = quoteLine.exec(lines[index])); index++) body.push(match[1]);
      const quote = element(doc, 'blockquote');
      quote.append(...blocks(doc, body, depth + 1));
      nodes.push(quote);
    } else if (depth < maxDepth && itemLine.test(line)) {
      const end = listEnd(lines, index);
      nodes.push(list(doc, lines.slice(index, end), depth));
      index = end;
    } else if (tableAt(lines, index)) {
      const start = index;
      for (index += 2; index < lines.length && lines[index].trim() && lines[index].includes('|'); index++);
      nodes.push(table(doc, lines.slice(start, index), depth));
    } else {
      const body = [line.trimStart()];
      for (index++; index < lines.length && !interrupts(lines, index); index++) body.push(lines[index].trimStart());
      nodes.push(wrap(doc, 'p', body.join('\n'), depth));
    }
  }
  return nodes;
}

// While an answer is still arriving, close what its last line has opened so
// far, so half-written emphasis, code and links do not flash as raw syntax.
function settle(source) {
  const lines = source.split('\n');
  let marker = null;
  for (const line of lines) {
    const match = fenceOpen.exec(line);
    if (!match) continue;
    if (!marker) marker = match[1]; else if (match[1][0] === marker[0] && match[1].length >= marker.length && !match[2]) marker = null;
  }
  if (marker) return source;
  let tail = lines.pop().replace(/\[([^\]]*)\]\([^)]*$/, '$1');
  if ((tail.match(/`/g) ?? []).length % 2) tail += '`';
  else if ((tail.replace(/`[^`]*`/g, '').match(/\*\*/g) ?? []).length % 2) tail = `${tail.replace(/\*+$/, '')}**`;
  return [...lines, tail].join('\n');
}

/**
 * @param {string} source
 * @param {{ document?: Document, streaming?: boolean }} [options]
 * @returns {Node[]} block nodes for the caller to place
 */
export function renderMarkdown(source, { document: doc = globalThis.document, streaming = false } = {}) {
  const text = String(source ?? '').replace(/\r\n?/g, '\n');
  return blocks(doc, (streaming ? settle(text) : text).split('\n'), 0);
}

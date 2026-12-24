import DOMPurify from 'dompurify';
import katex from 'katex';
import { common, createLowlight } from 'lowlight';

const highlighter = createLowlight(common);

function renderCode(lang: string, code: string): string {
  if (!highlighter.registered(lang)) return escapeHtml(code);
  // Lowlight emits a tree of spans and literal text. Only serialize those two shapes.
  function token(node: ReturnType<typeof highlighter.highlight>['children'][number]): string {
    if (node.type === 'text') return escapeHtml(node.value);
    if (node.type !== 'element') return '';
    const classes = node.properties.className;
    return `<span class="${Array.isArray(classes) ? classes.join(' ') : ''}">${node.children.map(token).join('')}</span>`;
  }
  return highlighter.highlight(lang, code).children.map(token).join('');
}

function escapeHtml(text: string): string {
  return text
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

function renderKatex(tex: string, displayMode: boolean): string {
  try {
    return katex.renderToString(tex.trim(), {
      displayMode, output: 'html', trust: false,
      throwOnError: false,
      strict: 'ignore',
    });
  } catch {
    return `<code>${escapeHtml(tex)}</code>`;
  }
}

function renderInlineMarkdown(line: string): string {
  const stash: string[] = [];
  const pushToken = (html: string) => {
    const idx = stash.length;
    stash.push(html);
    return `\u0000TOK${idx}\u0000`;
  };
  let s = line.replace(/`([^`\n]+)`/g, (_, code: string) => pushToken(`<code>${escapeHtml(code)}</code>`));
  s = escapeHtml(s);
  s = s.replace(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>');
  s = s.replace(/__([^_]+)__/g, '<strong>$1</strong>');
  s = s.replace(/\*([^*]+)\*/g, '<em>$1</em>');
  s = s.replace(/~~([^~]+)~~/g, '<del>$1</del>');
  s = s.replace(/\[([^\]]+)\]\((https?:\/\/[^\s)]+)\)/g, '<a href="$2" target="_blank" rel="noreferrer">$1</a>');
  s = s.replace(/\u0000TOK(\d+)\u0000/g, (_, idx: string) => stash[Number(idx)] ?? '');
  return s;
}

function markdown(source: string): string {
  const lines = source.replace(/\r\n/g, '\n').split('\n');
  const out: string[] = [];
  const fenceStart = /^ {0,3}(`{3,}|~{3,})(.*)$/;
  const horizontalRule = /^(?:\*{3,}|-{3,}|_{3,})$/;
  const parseCells = (row: string) => row.trim().replace(/^\|/, '').replace(/\|$/, '').split('|').map(c => c.trim());
  const tableStart = (at: number) => {
    if (!lines[at].includes('|') || !lines[at + 1]?.includes('|')) return false;
    const divider = parseCells(lines[at + 1]);
    return divider.length === parseCells(lines[at]).length && divider.every(cell => /^:?-+:?$/.test(cell));
  };
  let i = 0;

  while (i < lines.length) {
    const line = lines[i];
    if (!line.trim()) {
      i += 1;
      continue;
    }
    // Fenced code block (supports any language info string like c++, c#, ts title="x", or 3+ backticks)
    const fenceMatch = line.match(fenceStart);
    if (fenceMatch) {
      const fence = fenceMatch[1];
      const lang = (fenceMatch[2] || '').trim().split(/\s+/)[0] || '';
      const buf: string[] = [];
      i += 1;
      while (i < lines.length && !lines[i].trimStart().startsWith(fence)) {
        buf.push(lines[i]);
        i += 1;
      }
      if (i < lines.length) i += 1;
      out.push(`<pre><code class="language-${escapeHtml(lang)}">${renderCode(lang.toLowerCase(), buf.join('\n'))}</code></pre>`);
      continue;
    }
    // Headings (h1..h6, including empty heading prefix like "# " while typing)
    const headingMatch = line.match(/^(#{1,6})\s+(.*)$/);
    if (headingMatch) {
      const level = headingMatch[1].length;
      out.push(`<h${level}>${renderInlineMarkdown(headingMatch[2])}</h${level}>`);
      i += 1;
      continue;
    }
    // Horizontal rule
    if (horizontalRule.test(line.trim())) {
      out.push('<hr />');
      i += 1;
      continue;
    }
    // Blockquote / GFM Callout ([!NOTE], [!TIP], [!IMPORTANT], [!WARNING], [!CAUTION])
    if (line.trim().startsWith('>')) {
      const buf: string[] = [];
      while (i < lines.length && lines[i].trim().startsWith('>')) {
        buf.push(lines[i].trim().replace(/^>\s?/, ''));
        i += 1;
      }
      const firstMatch = buf[0]?.trim().match(/^\[!(NOTE|TIP|IMPORTANT|WARNING|CAUTION)\]$/i);
      if (firstMatch) {
        const calloutType = firstMatch[1].toLowerCase();
        const label = firstMatch[1].charAt(0).toUpperCase() + firstMatch[1].slice(1).toLowerCase();
        const body = buf.slice(1).map(renderInlineMarkdown).join('<br />');
        out.push(`<blockquote class="ax-studio-callout is-${calloutType}"><div class="ax-studio-callout-title">${escapeHtml(label)}</div><div>${body}</div></blockquote>`);
      } else {
        out.push(`<blockquote>${buf.map(renderInlineMarkdown).join('<br />')}</blockquote>`);
      }
      continue;
    }
    // GFM Table
    if (tableStart(i)) {
      const headers = parseCells(line);
      i += 2;
      const bodyRows: string[][] = [];
      while (i < lines.length && lines[i].includes('|') && lines[i].trim()) {
        bodyRows.push(parseCells(lines[i]));
        i += 1;
      }
      const headHtml = headers.map(c => `<th>${renderInlineMarkdown(c)}</th>`).join('');
      const bodyHtml = bodyRows.map(r => `<tr>${headers.map((_, idx) => `<td>${renderInlineMarkdown(r[idx] ?? '')}</td>`).join('')}</tr>`).join('');
      out.push(`<table><thead><tr>${headHtml}</tr></thead><tbody>${bodyHtml}</tbody></table>`);
      continue;
    }
    // Unordered / task list
    if (/^\s*[-*+]\s+/.test(line)) {
      const items: string[] = [];
      while (i < lines.length && /^\s*[-*+]\s+/.test(lines[i])) {
        const raw = lines[i].replace(/^\s*[-*+]\s+/, '');
        const task = raw.match(/^\[(x|X| )\]\s+(.*)$/);
        if (task) {
          const checked = task[1].toLowerCase() === 'x';
          items.push(`<li class="ax-studio-task-item">${checked ? '☑' : '☐'} ${renderInlineMarkdown(task[2])}</li>`);
        } else {
          items.push(`<li>${renderInlineMarkdown(raw)}</li>`);
        }
        i += 1;
      }
      out.push(`<ul>${items.join('')}</ul>`);
      continue;
    }
    // Ordered list
    if (/^\s*\d+\.\s+/.test(line)) {
      const items: string[] = [];
      while (i < lines.length && /^\s*\d+\.\s+/.test(lines[i])) {
        items.push(`<li>${renderInlineMarkdown(lines[i].replace(/^\s*\d+\.\s+/, ''))}</li>`);
        i += 1;
      }
      out.push(`<ol>${items.join('')}</ol>`);
      continue;
    }
    // Paragraph (always consume at least one line to guarantee loop termination)
    const para: string[] = [];
    while (
      i < lines.length
      && lines[i].trim()
      && (para.length === 0 || (
        !lines[i].trim().startsWith('$$')
        && !fenceStart.test(lines[i])
        && !horizontalRule.test(lines[i].trim())
        && !tableStart(i)
        && !/^#{1,6}\s+/.test(lines[i])
        && !lines[i].trim().startsWith('>')
        && !/^\s*[-*+]\s+/.test(lines[i])
        && !/^\s*\d+\.\s+/.test(lines[i])
      ))
    ) {
      para.push(lines[i]);
      i += 1;
    }
    out.push(`<p>${para.map(renderInlineMarkdown).join('<br />')}</p>`);
  }

  return out.join('\n');
}

function paper(source: string): string {
  const blocks: string[] = [];
  let text = source.replace(/\r\n/g, '\n');

  // Extract theorem/proof/lemma environments into clean cards
  text = text.replace(
    /\\begin\{(abstract|theorem|lemma|proposition|corollary|definition|proof)\}([\s\S]*?)\\end\{\1\}/g,
    (_, env: string, body: string) => {
      const label = env.charAt(0).toUpperCase() + env.slice(1);
      const inner = renderLatexFragment(body.trim());
      const token = `\u0000ENV${blocks.length}\u0000`;
      blocks.push(`<div class="ax-studio-latex-theorem"><div class="ax-studio-latex-theorem-title">${escapeHtml(label)}</div>${inner}</div>`);
      return `\n\n${token}\n\n`;
    },
  );

  const html = renderLatexFragment(text).replace(/\u0000ENV(\d+)\u0000/g, (_, idx: string) => blocks[Number(idx)] ?? '');
  return html;
}

function renderLatexFragment(raw: string): string {
  const tokens: string[] = [];
  const stash = (html: string) => {
    const id = tokens.length;
    tokens.push(html);
    return `\u0000TOK${id}\u0000`;
  };

  // Walk balanced groups so nested macros and escaped braces stay inside the heading.
  const hasTitle = /\\title\s*\{/.test(raw);
  const section = /\\(title|(?:sub){0,2}section)\*?\s*\{/g;
  let s = '', cursor = 0, match;
  while ((match = section.exec(raw))) {
    const start = section.lastIndex;
    let end = start, depth = 1;
    while (end < raw.length && depth) {
      const ch = raw[end++];
      if (ch === '\\') end++;
      else if (ch === '{') depth++;
      else if (ch === '}') depth--;
    }
    if (depth) break;
    const level = ['section', 'subsection', 'subsubsection'].indexOf(match[1]);
    const tag = level < 0 ? 'h1' : 'h' + (level + (hasTitle ? 2 : 1));
    const title = escapeHtml(raw.slice(start, end - 1));
    s += raw.slice(cursor, match.index) + '\n\n' + stash(`<${tag}>${title}</${tag}>`) + '\n\n';
    cursor = section.lastIndex = end;
  }
  s += raw.slice(cursor);

  const paragraphs = s.replace(/\\maketitle\b/g, '').split(/\n{2,}/).map(part => part.trim()).filter(Boolean);
  const rendered = paragraphs.map(part => {
    if (/^\u0000(?:TOK|ENV)\d+\u0000$/.test(part)) return part;
    let p = escapeHtml(part);
    p = p.replace(/\\textbf\{([^}]+)\}/g, '<strong>$1</strong>');
    p = p.replace(/\\textit\{([^}]+)\}/g, '<em>$1</em>');
    p = p.replace(/\\emph\{([^}]+)\}/g, '<em>$1</em>');
    p = p.replace(/\\texttt\{([^}]+)\}/g, '<code>$1</code>');
    p = p.replace(/\n/g, '<br />');
    return `<p>${p}</p>`;
  });

  return rendered.join('\n').replace(/\u0000TOK(\d+)\u0000/g, (_, idx: string) => tokens[Number(idx)] ?? '');
}

// Skip literal code before extracting math. Restore tokens only in text nodes,
// never in attributes, and never sanitize KaTeX's positioning markup.
const mathTokens = /(^[ \t]*(`{3,}|~{3,})[^\n]*\n[\s\S]*?(?:^[ \t]*\2[ \t]*$|(?![\s\S]))|`[^`\n]*`|\\\$)|\$\$([\s\S]*?)\$\$|\\\[([\s\S]*?)\\\]|\\begin\{(equation|align|gather)(\*?)\}([\s\S]*?)\\end\{\5\6\}|\\\(([\s\S]*?)\\\)|\$((?:\\\$|[^$\n])+?)\$/gm;

function typeset(source: string, format: (text: string) => string) {
  const formulas: { tex: string; display: boolean }[] = [];
  // Live previews can run outside a secure context, where randomUUID is unavailable.
  const prefix = 'AXM' + crypto.getRandomValues(new Uint32Array(4)).join('');
  let equation = 0;
  const prepared = source.replace(/\r\n?/g, '\n').replace(mathTokens,
    (raw, literal, _fence, dollars, brackets, env, star, body, parens, inline) => {
      if (literal) return raw;
      const display = parens === undefined && inline === undefined;
      const wrapper = env === 'align' ? 'aligned' : env === 'gather' ? 'gathered' : null;
      let tex = wrapper ? `\\begin{${wrapper}}${body}\\end{${wrapper}}` : dollars ?? brackets ?? body ?? parens ?? inline;
      if (env === 'equation' && !star && !/\\(?:tag|notag|nonumber)\b/.test(body)) tex += `\\tag{${++equation}}`;
      const token = prefix + formulas.push({ tex, display }) + 'Z';
      return display ? '\n\n' + token + '\n\n' : token;
    });
  const clean = DOMPurify.sanitize(format(prepared), { RETURN_DOM_FRAGMENT: true, ADD_ATTR: ['target', 'rel'] });
  const container = document.createElement('div');
  if (!clean) return '';
  container.append(clean);
  const token = new RegExp(prefix + '(\\d+)Z', 'g');
  const nodes = document.createTreeWalker(container, NodeFilter.SHOW_TEXT);
  const targets: Text[] = [];
  while (nodes.nextNode()) if (nodes.currentNode.nodeValue?.includes(prefix)) targets.push(nodes.currentNode as Text);
  for (const node of targets) {
    const parts = node.data.split(token);
    node.replaceWith(...parts.map((part, index) => {
      if (!(index % 2)) return part;
      const { tex, display } = formulas[Number(part) - 1];
      const span = document.createElement('span');
      if (display) span.className = 'ax-studio-math-block';
      span.innerHTML = renderKatex(tex, display);
      return span;
    }));
  }
  return container.innerHTML;
}

export const renderMarkdownToHtml = (source: string) => typeset(source, markdown);
export const renderLatexPaperToHtml = (source: string) => typeset(source, paper);

export function splitSlides(source: string) {
  const slides: string[][] = [[]];
  let fence = '';
  for (const line of source.replace(/\r\n?/g, '\n').split('\n')) {
    if (!fence && /^---\s*$/.test(line)) { slides.push([]); continue; }
    if (fence && line.trim().startsWith(fence)) fence = '';
    else if (!fence) fence = line.match(/^\s*(`{3,}|~{3,})/)?.[1] ?? '';
    slides[slides.length - 1].push(line);
  }
  const parts = slides.map(lines => lines.join('\n').trim()).filter(Boolean);
  return parts.length ? parts : [''];
}

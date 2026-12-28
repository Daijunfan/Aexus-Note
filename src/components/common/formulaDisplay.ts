/** Presentation-only port of AexusCore/Engines/LaTeXDisplayFormatter.swift.
 * Stored document/source text is never modified by this formatter.
 */
type CharacterMap = Readonly<Record<string, string>>;
interface Argument { value: string; next: number; }
const letters = /^\p{L}/u, latinLetters = /^\p{Script=Latin}/u, numbers = /^\p{N}/u;
const isLetter = (value: string | undefined): boolean => !!value && letters.test(value);
const isLatinLetter = (value: string | undefined): boolean => !!value && latinLetters.test(value);
const isNumber = (value: string | undefined): boolean => !!value && numbers.test(value);
const LITERAL_LBRACE = '\uE000', LITERAL_RBRACE = '\uE001';
const isWhitespace = (value: string | undefined): boolean => !!value && /^\s+$/u.test(value);
const trimHorizontal = (value: string): string => value.replace(/^[\t\p{Zs}]+|[\t\p{Zs}]+$/gu, '');
const graphemes = typeof Intl.Segmenter === 'function' ? new Intl.Segmenter(undefined, { granularity: 'grapheme' }) : null;
function characters(value: string): string[] {
  return graphemes ? Array.from(graphemes.segment(value), (entry) => entry.segment) : Array.from(value);
}
const lookup = (map: CharacterMap, key: string): string | undefined => Object.prototype.hasOwnProperty.call(map, key) ? map[key] : undefined;
const textWrappers = new Set(['text', 'textrm', 'textbf', 'textit', 'texttt', 'mbox', 'mathrm', 'mathbf', 'mathit',
  'mathsf', 'mathtt', 'mathcal', 'mathfrak', 'operatorname', 'boldsymbol', 'bm', 'operatorname*']);
const structured = new Set(['begin', 'end', 'frac', 'dfrac', 'tfrac', 'cfrac', 'binom', 'dbinom', 'tbinom', 'sqrt', 'mathbb',
  ...textWrappers, 'vec', 'overrightarrow', 'hat', 'widehat', 'bar', 'overline', 'tilde', 'widetilde', 'dot', 'ddot',
  'hspace', 'vspace', 'phantom', 'hphantom', 'vphantom', 'label', 'tag', 'color', 'textcolor']);
const spacing = new Set(['quad', 'qquad', 'enspace', 'thinspace', 'medspace', 'thickspace', 'negthinspace', 'hfill']);
const sizing = new Set(['left', 'right', 'big', 'Big', 'bigg', 'Bigg', 'bigl', 'bigr', 'Bigl', 'Bigr', 'biggl', 'biggr', 'Biggl', 'Biggr',
  'middle', 'displaystyle', 'textstyle', 'scriptstyle', 'scriptscriptstyle', 'limits', 'nolimits', 'nonumber', 'notag', 'allowbreak']);
const operators = new Set(['sin', 'cos', 'tan', 'cot', 'sec', 'csc', 'arcsin', 'arccos', 'arctan', 'sinh', 'cosh', 'tanh', 'coth',
  'log', 'ln', 'exp', 'det', 'dim', 'ker', 'hom', 'deg', 'gcd', 'lcm', 'min', 'max', 'sup', 'inf', 'lim', 'limsup', 'liminf', 'arg', 'Pr', 'rank', 'tr', 'span']);
const blackboard: CharacterMap = {
  R:'ℝ', C:'ℂ', N:'ℕ', Z:'ℤ', Q:'ℚ', P:'ℙ', H:'ℍ', F:'𝔽', E:'𝔼', K:'𝕂', A:'𝔸', B:'𝔹', D:'𝔻', G:'𝔾', I:'𝕀', L:'𝕃',
  M:'𝕄', O:'𝕆', S:'𝕊', T:'𝕋', U:'𝕌', V:'𝕍', W:'𝕎', X:'𝕏', Y:'𝕐', '1':'𝟙',
};
const subscript: CharacterMap = {
  '0':'₀','1':'₁','2':'₂','3':'₃','4':'₄','5':'₅','6':'₆','7':'₇','8':'₈','9':'₉','+':'₊','-':'₋','=':'₌','(':'₍',')':'₎',
  a:'ₐ', e:'ₑ', h:'ₕ', i:'ᵢ', j:'ⱼ', k:'ₖ', l:'ₗ', m:'ₘ', n:'ₙ', o:'ₒ', p:'ₚ', r:'ᵣ', s:'ₛ', t:'ₜ', u:'ᵤ', v:'ᵥ', x:'ₓ',
};
const superscript: CharacterMap = {
  '0':'⁰','1':'¹','2':'²','3':'³','4':'⁴','5':'⁵','6':'⁶','7':'⁷','8':'⁸','9':'⁹','+':'⁺','-':'⁻','=':'⁼','(':'⁽',')':'⁾',
  n:'ⁿ', i:'ⁱ', T:'ᵀ', H:'ᴴ', A:'ᴬ', B:'ᴮ', D:'ᴰ', E:'ᴱ', G:'ᴳ', I:'ᴵ', J:'ᴶ', K:'ᴷ', L:'ᴸ', M:'ᴹ', N:'ᴺ', O:'ᴼ', P:'ᴾ', R:'ᴿ', U:'ᵁ', V:'ⱽ', W:'ᵂ',
  a:'ᵃ', b:'ᵇ', c:'ᶜ', d:'ᵈ', e:'ᵉ', f:'ᶠ', g:'ᵍ', h:'ʰ', j:'ʲ', k:'ᵏ', l:'ˡ', m:'ᵐ', o:'ᵒ', p:'ᵖ', r:'ʳ', s:'ˢ', t:'ᵗ', u:'ᵘ', v:'ᵛ', w:'ʷ', x:'ˣ', y:'ʸ', z:'ᶻ', '*':'∗',
};
const symbols: CharacterMap = {
  alpha:'α', beta:'β', gamma:'γ', delta:'δ', epsilon:'ε', varepsilon:'ε', zeta:'ζ', eta:'η', theta:'θ', vartheta:'ϑ', iota:'ι', kappa:'κ', lambda:'λ', mu:'μ', nu:'ν', xi:'ξ',
  omicron:'ο', pi:'π', varpi:'ϖ', rho:'ρ', varrho:'ϱ', sigma:'σ', varsigma:'ς', tau:'τ', upsilon:'υ', phi:'φ', varphi:'φ', chi:'χ', psi:'ψ', omega:'ω',
  Gamma:'Γ', Delta:'Δ', Theta:'Θ', Lambda:'Λ', Xi:'Ξ', Pi:'Π', Sigma:'Σ', Upsilon:'Υ', Phi:'Φ', Psi:'Ψ', Omega:'Ω',
  cap:'∩', cup:'∪', bigcap:'⋂', bigcup:'⋃', subset:'⊂', subseteq:'⊆', nsubseteq:'⊈', subsetneq:'⊊', supset:'⊃', supseteq:'⊇', nsupseteq:'⊉', in:'∈', notin:'∉', ni:'∋', emptyset:'∅', varnothing:'∅',
  setminus:'∖', forall:'∀', exists:'∃', nexists:'∄', neg:'¬', lnot:'¬', land:'∧', wedge:'∧', lor:'∨', vee:'∨', top:'⊤', bot:'⊥', therefore:'∴', because:'∵', vdash:'⊢', models:'⊨',
  le:'≤', leq:'≤', leqslant:'≤', ge:'≥', geq:'≥', geqslant:'≥', ne:'≠', neq:'≠', approx:'≈', equiv:'≡', cong:'≅', sim:'∼', simeq:'≃', propto:'∝', ll:'≪', gg:'≫', prec:'≺', succ:'≻',
  preceq:'≼', succeq:'≽', perp:'⊥', parallel:'∥', mid:'∣', nmid:'∤', asymp:'≍', doteq:'≐', times:'×', cdot:'·', cdots:'⋯', ldots:'…', dots:'…', vdots:'⋮', ddots:'⋱', pm:'±', mp:'∓',
  div:'÷', ast:'∗', star:'⋆', circ:'∘', bullet:'•', oplus:'⊕', ominus:'⊖', otimes:'⊗', oslash:'⊘', odot:'⊙', bigoplus:'⨁', bigotimes:'⨂', infty:'∞', partial:'∂', nabla:'∇', sum:'∑', prod:'∏',
  coprod:'∐', int:'∫', iint:'∬', iiint:'∭', oint:'∮', hbar:'ℏ', ell:'ℓ', Re:'ℜ', Im:'ℑ', aleph:'ℵ', wp:'℘', prime:'′', degree:'°', to:'→', rightarrow:'→', longrightarrow:'⟶',
  leftarrow:'←', longleftarrow:'⟵', leftrightarrow:'↔', longleftrightarrow:'⟷', Rightarrow:'⇒', Longrightarrow:'⟹', implies:'⇒', Leftarrow:'⇐', Longleftarrow:'⟸', Leftrightarrow:'⇔',
  Longleftrightarrow:'⟺', iff:'⇔', mapsto:'↦', longmapsto:'⟼', uparrow:'↑', downarrow:'↓', updownarrow:'↕', nearrow:'↗', searrow:'↘', swarrow:'↙', nwarrow:'↖', hookrightarrow:'↪', hookleftarrow:'↩',
  Vert:'‖', lVert:'‖', rVert:'‖', vert:'|', lvert:'|', rvert:'|', langle:'⟨', rangle:'⟩', lfloor:'⌊', rfloor:'⌋', lceil:'⌈', rceil:'⌉', lbrace:LITERAL_LBRACE, rbrace:LITERAL_RBRACE, angle:'∠', triangle:'△',
  square:'□', blacksquare:'■', diamond:'◇', dagger:'†', ddagger:'‡', colon:':', checkmark:'✓',
};
const accents: ReadonlyArray<readonly [ReadonlySet<string>, string]> = [
  [new Set(['vec', 'overrightarrow']), '\u20d7'], [new Set(['hat', 'widehat']), '\u0302'],
  [new Set(['bar', 'overline']), '\u0304'], [new Set(['tilde', 'widetilde']), '\u0303'],
  [new Set(['dot']), '\u0307'], [new Set(['ddot']), '\u0308'],
];

function readArgument(chars: string[], from: number): Argument | null {
  let index = from;
  while (index < chars.length && isWhitespace(chars[index])) index += 1;
  if (index >= chars.length) return null;
  if (chars[index] === '{') {
    let depth = 0, cursor = index;
    while (cursor < chars.length) {
      if (chars[cursor] === '\\' && cursor + 1 < chars.length) { cursor += 2; continue; }
      if (chars[cursor] === '{') depth += 1;
      else if (chars[cursor] === '}') { depth -= 1; if (depth === 0) return { value: chars.slice(index + 1, cursor).join(''), next: cursor + 1 }; }
      cursor += 1;
    }
    return { value: chars.slice(index + 1).join(''), next: chars.length };
  }
  if (chars[index] === '\\') {
    let cursor = index + 1;
    while (cursor < chars.length && isLetter(chars[cursor])) cursor += 1;
    if (cursor === index + 1 && cursor < chars.length) cursor += 1;
    return { value: chars.slice(index, cursor).join(''), next: cursor };
  }
  return { value: chars[index], next: index + 1 };
}
function expandCommands(input: string, names: ReadonlySet<string>, arity: number, transform: (args: string[]) => string, allowStar = false): string {
  if (!input.includes('\\')) return input;
  const chars = characters(input); let output = '', index = 0;
  while (index < chars.length) {
    if (chars[index] === '\\') {
      let cursor = index + 1;
      while (cursor < chars.length && (isLetter(chars[cursor]) || allowStar && chars[cursor] === '*')) cursor += 1;
      if (names.has(chars.slice(index + 1, cursor).join(''))) {
        const args: string[] = []; let valid = true;
        for (let count = 0; count < arity; count += 1) { const parsed = readArgument(chars, cursor); if (!parsed) { valid = false; break; } args.push(parsed.value); cursor = parsed.next; }
        if (valid) { output += transform(args); index = cursor; continue; }
      }
    }
    output += chars[index]; index += 1;
  }
  return output;
}
const subscriptValues = new Set(Object.values(subscript));
const mapScript = (value: string, map: CharacterMap): string => characters(value).map((char) => lookup(map, char) ?? char).join('');
function tryMapScript(value: string, map: CharacterMap, alreadyMapped?: ReadonlySet<string>): string | null {
  if (!value) return null;
  let result = '';
  for (const char of characters(value)) {
    if (char === ' ') continue;
    const mapped = lookup(map, char);
    if (mapped) { result += mapped; continue; }
    if (alreadyMapped?.has(char)) { result += char; continue; }
    return null;
  }
  return result || null;
}
function expandSqrt(input: string): string {
  if (!input.includes('\\sqrt')) return input;
  const chars = characters(input); let output = '', index = 0;
  while (index < chars.length) {
    if (chars[index] === '\\') {
      let cursor = index + 1;
      while (cursor < chars.length && isLetter(chars[cursor])) cursor += 1;
      if (chars.slice(index + 1, cursor).join('') === 'sqrt') {
        while (cursor < chars.length && isWhitespace(chars[cursor])) cursor += 1;
        let prefix = '';
        if (chars[cursor] === '[') {
          let close = cursor + 1; while (close < chars.length && chars[close] !== ']') close += 1;
          if (close < chars.length) { const degree = trimHorizontal(chars.slice(cursor + 1, close).join('')); prefix = degree === '3' ? '∛' : degree === '4' ? '∜' : mapScript(degree, superscript) + '√'; cursor = close + 1; }
        }
        const body = readArgument(chars, cursor);
        if (body) {
          const clean = trimHorizontal(body.value), radical = prefix || '√';
          output += characters(clean).length <= 1 || characters(clean).every(isNumber) ? radical + clean : radical + '(' + clean + ')';
          index = body.next; continue;
        }
      }
    }
    output += chars[index]; index += 1;
  }
  return output;
}
function renderEnvironment(name: string, body: string): string {
  const rows = body.split('\\\\').map((row) => row.trim()).filter(Boolean);
  const joinColumns = (skipEmpty = false) => rows.map((row) => {
    const columns = row.split('&').map((column) => column.trim()); return (skipEmpty ? columns.filter(Boolean) : columns).join(', ');
  }).join('; ');
  if (['bmatrix', 'Bmatrix', 'matrix', 'smallmatrix'].includes(name)) return '[' + joinColumns() + ']';
  if (name === 'pmatrix') return '(' + joinColumns() + ')';
  if (name === 'vmatrix') return '|' + joinColumns() + '|';
  if (name === 'Vmatrix') return '‖' + joinColumns() + '‖';
  if (name === 'cases') return '{ ' + joinColumns(true) + ' }';
  return rows.map((row) => row.replaceAll('&', ' ').trim()).join('; ');
}
function foldEnvironments(input: string): string {
  if (!input.includes('\\begin{')) return input;
  let value = input;
  const pattern = /\\begin\{([a-zA-Z*]+)\}([\s\S]*?)\\end\{\1\}/;
  for (let count = 0; count < 8; count += 1) {
    const match = pattern.exec(value); if (!match) break;
    value = value.slice(0, match.index) + renderEnvironment(match[1], match[2]) + value.slice(match.index + match[0].length);
  }
  if (value.includes('\\begin{')) value = value.replace(/\\begin\{(?:b|p|v|V|B|small)?matrix\}/g, '[').replace(/\\begin\{cases\}/g, '{ ')
    .replace(/\\begin\{[a-zA-Z*]+\}/g, '').replace(/\\end\{[a-zA-Z*]+\}/g, '');
  return value;
}
function expandStructured(input: string): string {
  if (!input.includes('\\')) return input;
  let value = input;
  for (let count = 0; count < 5; count += 1) {
    const before = value;
    value = expandCommands(value, new Set(['frac', 'dfrac', 'tfrac', 'cfrac']), 2, (args) => {
      const top = trimHorizontal(args[0]), bottom = trimHorizontal(args[1]);
      const lhs = characters(top).length > 1 && /[+\- ]/.test(top) ? '(' + top + ')' : top;
      const rhs = characters(bottom).length > 1 && /[+\- /]/.test(bottom) ? '(' + bottom + ')' : bottom;
      return lhs + '/' + rhs;
    });
    value = expandCommands(value, new Set(['binom', 'dbinom', 'tbinom']), 2, (args) => 'C(' + trimHorizontal(args[0]) + ', ' + trimHorizontal(args[1]) + ')');
    value = expandSqrt(value);
    value = expandCommands(value, new Set(['mathbb']), 1, (args) => mapScript(args[0], blackboard));
    value = expandCommands(value, textWrappers, 1, (args) => args[0], true);
    for (const [names, scalar] of accents) value = expandCommands(value, names, 1, (args) => { const clean = trimHorizontal(args[0]); return clean ? clean + scalar : ''; });
    value = expandCommands(value, new Set(['hspace', 'vspace', 'phantom', 'hphantom', 'vphantom', 'label', 'tag']), 1, () => ' ');
    value = expandCommands(value, new Set(['color', 'textcolor']), 1, () => '');
    if (value === before) break;
  }
  return value;
}
function replaceCommands(input: string): string {
  if (!input.includes('\\')) return input;
  const chars = characters(input); let output = '', index = 0;
  while (index < chars.length) {
    if (chars[index] === '\\' && index + 1 < chars.length) {
      const next = chars[index + 1];
      if (!isLetter(next)) {
        if ([',', ';', ':', ' '].includes(next)) output += ' ';
        else if (next === '!') { /* Native negative thin space emits no glyph. */ }
        else if (next === '\\') output += '; ';
        else if (next === '|') output += '‖';
        else if (next === '{') output += LITERAL_LBRACE;
        else if (next === '}') output += LITERAL_RBRACE;
        else if (['%', '&', '_', '#', '$'].includes(next)) output += next;
        else output += '\\' + next;
        index += 2; continue;
      }
      let cursor = index + 1; while (cursor < chars.length && isLetter(chars[cursor])) cursor += 1;
      const command = chars.slice(index + 1, cursor).join('');
      if (sizing.has(command)) { if ((command === 'left' || command === 'right') && chars[cursor] === '.') cursor += 1; }
      else if (spacing.has(command)) output += ' ';
      else if (lookup(symbols, command)) output += lookup(symbols, command);
      else if (operators.has(command)) output += command;
      else output += chars.slice(index, cursor).join('');
      index = cursor; continue;
    }
    output += chars[index]; index += 1;
  }
  return output;
}
function validScriptBase(chars: string[], index: number, sub: boolean): boolean {
  const previous = index > 0 ? chars[index - 1] : undefined;
  if (!previous) return false;
  const scalar = previous.codePointAt(0) ?? 0;
  if ([')', ']', '}', LITERAL_RBRACE, '‖', '|'].includes(previous) || scalar >= 0x370 && scalar <= 0x3ff || scalar >= 0x2100 && scalar <= 0x214f || scalar >= 0x2200 && scalar <= 0x22ff) return true;
  if (isLatinLetter(previous)) {
    if (!sub) return true;
    if (index >= 2) {
      const before = chars[index - 2];
      if (isLatinLetter(before) || before === '_' || before === '@') return false;
      if (isNumber(before)) {
        let cursor = index - 2;
        while (cursor > 0 && isNumber(chars[cursor - 1])) cursor -= 1;
        if (cursor > 0) {
          const beforeDigits = chars[cursor - 1];
          if (isLatinLetter(beforeDigits) || beforeDigits === '_' || beforeDigits === '@') return false;
        }
      }
    }
    return true;
  }
  return !sub && isNumber(previous);
}
function hasScriptCandidate(input: string, sub: boolean): boolean {
  if (input.includes(sub ? '_{' : '^{')) return true;
  const chars = characters(input), target = sub ? '_' : '^', map = sub ? subscript : superscript;
  for (let index = 1; index < chars.length - 1; index += 1) {
    if (chars[index] !== target || !validScriptBase(chars, index, sub)) continue;
    const next = chars[index + 1];
    if (isNumber(next)) {
      let cursor = index + 1; while (cursor < chars.length && isNumber(chars[cursor])) cursor += 1;
      if (!sub || cursor >= chars.length || !isLatinLetter(chars[cursor]) && chars[cursor] !== '_') return true;
    } else if (lookup(map, next) && (!sub || index + 2 >= chars.length || !isLatinLetter(chars[index + 2]) && chars[index + 2] !== '_')) return true;
  }
  return false;
}
function convertScripts(input: string): string {
  if (!input.includes('_') && !input.includes('^')) return input;
  const chars = characters(input); let output = '', index = 0;
  while (index < chars.length) {
    const char = chars[index], sub = char === '_', map = sub ? subscript : superscript;
    if ((char === '^' || sub) && index + 1 < chars.length) {
      if (chars[index + 1] === '{') {
        const parsed = readArgument(chars, index + 1);
        if (parsed) {
          const inner = trimHorizontal(parsed.value);
          const mapped = tryMapScript(inner, map);
          if (mapped) {
            output += mapped;
          } else {
            const nested = convertScripts(inner);
            const nestedMapped = sub ? tryMapScript(nested, map, subscriptValues) : null;
            output += nestedMapped ?? (sub ? '_' + nested : '^(' + nested + ')');
          }
          index = parsed.next; continue;
        }
      } else if (validScriptBase(chars, index, sub)) {
        if (isNumber(chars[index + 1])) {
          let cursor = index + 1; while (cursor < chars.length && isNumber(chars[cursor])) cursor += 1;
          if (!sub || cursor >= chars.length || !isLatinLetter(chars[cursor]) && chars[cursor] !== '_') { output += mapScript(chars.slice(index + 1, cursor).join(''), map); index = cursor; continue; }
        } else if (lookup(map, chars[index + 1]) && (index + 2 >= chars.length || !isLatinLetter(chars[index + 2]) && (!sub || chars[index + 2] !== '_'))) {
          output += lookup(map, chars[index + 1]); index += 2; continue;
        }
      }
    }
    output += char; index += 1;
  }
  return output;
}
function currencySpan(input: string): boolean {
  const value = input.trim();
  return !value || isNumber(characters(value)[0]) && value.includes(' ') && !/[\\_^=+\-]/.test(value);
}
function normalizeWhitespace(input: string): string {
  let output = '', previousSpace = false;
  for (const char of characters(input)) {
    if (char === ' ' || char === '\t') { if (!previousSpace) { output += ' '; previousSpace = true; } }
    else { if ((char === ',' || char === ';') && previousSpace && output.endsWith(' ')) output = output.slice(0, -1); output += char; previousSpace = false; }
  }
  return trimHorizontal(output);
}
function mathFragment(input: string, stripBraces: boolean): string {
  let value = input;
  const trimmed = trimHorizontal(value);
  if (trimmed.startsWith('$$')) { value = trimmed.slice(2); if (value.endsWith('$$')) value = value.slice(0, -2); }
  else if (trimmed.startsWith('$') && characters(trimmed).length >= 2) { const candidate = trimmed.slice(1); if (!currencySpan(candidate)) value = candidate.endsWith('$') ? candidate.slice(0, -1) : candidate; }
  value = convertScripts(replaceCommands(expandStructured(foldEnvironments(value))));
  if (stripBraces) { value = value.replaceAll('{}', ''); if (!value.includes('{ ')) value = value.replaceAll('{', '').replaceAll('}', ''); }
  value = value.replaceAll(LITERAL_LBRACE, '{').replaceAll(LITERAL_RBRACE, '}');
  return normalizeWhitespace(value);
}
function dollarSpans(input: string): string {
  const chars = characters(input); let output = '', index = 0;
  while (index < chars.length) {
    if (chars[index] === '$' && (index === 0 || chars[index - 1] !== '\\')) {
      const double = chars[index + 1] === '$', size = double ? 2 : 1, start = index + size;
      let close = start;
      while (close < chars.length) {
        if (chars[close] === '$' && (close === 0 || chars[close - 1] !== '\\') && (!double || chars[close + 1] === '$')) break;
        close += 1;
      }
      if (close < chars.length && close > start) { const inner = chars.slice(start, close).join(''); if (!currencySpan(inner)) { output += mathFragment(inner, true); index = close + size; continue; } }
    }
    output += chars[index]; index += 1;
  }
  return output;
}
function recognizedCommand(input: string): boolean {
  if (!input.includes('\\')) return false;
  const chars = characters(input); let index = 0;
  while (index < chars.length) {
    if (chars[index] === '\\' && index + 1 < chars.length) {
      const next = chars[index + 1];
      if (['{', '}', ',', ';', ':', '!', '|', '\\'].includes(next)) return true;
      if (isLetter(next)) {
        let cursor = index + 1; while (cursor < chars.length && isLetter(chars[cursor])) cursor += 1;
        const command = chars.slice(index + 1, cursor).join('');
        if (lookup(symbols, command) || spacing.has(command) || sizing.has(command) || operators.has(command) || structured.has(command)) return true;
        index = cursor; continue;
      }
    }
    index += 1;
  }
  return false;
}

export function formatForDisplay(raw: string): string {
  if (!raw || !/[\\_^$]/.test(raw)) return raw;
  if (!raw.includes('\\') && !raw.includes('$') && !raw.includes('^') && !hasScriptCandidate(raw, true)) return raw;
  const value = raw.includes('$') ? dollarSpans(raw) : raw;
  const bare = recognizedCommand(value) || value.includes('_{') || value.includes('^{');
  return bare || hasScriptCandidate(value, true) || hasScriptCandidate(value, false) ? mathFragment(value, bare) : value;
}

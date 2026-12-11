import { Extension } from "@tiptap/core";
import { Plugin, PluginKey } from "@tiptap/pm/state";
import { record, text } from "./model";

type Token = { kind: "number"; value: number } | { kind: "identifier"; value: string } | { kind: "symbol"; value: string };
interface Value { number: number; percentage: boolean }
const value = (number: number, percentage = false): Value => ({ number, percentage });
const syntaxError = () => new Error("Invalid math expression");

function tokenize(input: string): Token[] {
  const tokens: Token[] = [], functionParens: boolean[] = [];
  let index = 0;
  while (index < input.length) {
    const ch = input[index];
    if (/\s/u.test(ch)) { index += 1; continue; }
    if (/\d/.test(ch) || (ch === "." && /\d/.test(input[index + 1] ?? ""))) {
      let digits = "", dot = false;
      while (index < input.length) {
        const current = input[index];
        if (/\d/.test(current)) { digits += current; index += 1; }
        else if (current === "." && !dot) { digits += current; dot = true; index += 1; }
        else if (current === "," && functionParens[functionParens.length - 1] !== true
          && /\d/.test(input[index - 1] ?? "") && /^\d{3}(?!\d)/.test(input.slice(index + 1))) index += 1;
        else break;
      }
      const parsed = Number(digits);
      if (!Number.isFinite(parsed)) throw syntaxError();
      tokens.push({ kind: "number", value: parsed }); continue;
    }
    if (/[\p{L}_π]/u.test(ch)) {
      let identifier = ch; index += 1;
      while (index < input.length && /[\p{L}\p{N}_π]/u.test(input[index])) identifier += input[index++];
      tokens.push(identifier.toLowerCase() === "of" ? { kind: "symbol", value: "of" } : { kind: "identifier", value: identifier });
      continue;
    }
    const normalized = ch === "−" ? "-" : ch === "×" ? "*" : ch === "÷" ? "/" : ch;
    if (!"+-*/%^(),".includes(normalized)) throw syntaxError();
    if (normalized === "(") functionParens.push(tokens[tokens.length - 1]?.kind === "identifier");
    if (normalized === ")") functionParens.pop();
    tokens.push({ kind: "symbol", value: normalized }); index += 1;
    if (tokens.length > 4096) throw syntaxError();
  }
  return tokens;
}

class MathParser {
  private index = 0;
  private depth = 0;
  constructor(private readonly tokens: Token[], private readonly variables: Map<string, number>) {}
  private symbol(symbol: string): boolean { const token = this.tokens[this.index]; return token?.kind === "symbol" && token.value === symbol; }
  private consume(symbol: string): boolean { if (!this.symbol(symbol)) return false; this.index += 1; return true; }
  private primaryStart(index: number): boolean {
    const token = this.tokens[index];
    return token?.kind === "number" || token?.kind === "identifier" || (token?.kind === "symbol" && ["(", "+", "-"].includes(token.value));
  }
  parse(): number {
    const result = this.additive().number;
    if (this.index !== this.tokens.length || !Number.isFinite(result)) throw syntaxError();
    return result;
  }
  private additive(): Value {
    let left = this.multiplicative();
    while (this.symbol("+") || this.symbol("-")) {
      const sign = this.consume("+") ? 1 : (this.index += 1, -1);
      const right = this.multiplicative();
      left = right.percentage && !left.percentage ? value(left.number * (1 + sign * right.number))
        : value(left.number + sign * right.number, left.percentage && right.percentage);
    }
    return left;
  }
  private multiplicative(): Value {
    let left = this.power();
    while (this.index < this.tokens.length) {
      if (this.consume("*") || this.consume("of")) left = value(left.number * this.power().number);
      else if (this.consume("/")) {
        const right = this.power().number;
        if (right === 0) throw syntaxError();
        left = value(left.number / right);
      } else if (this.symbol("%") && this.primaryStart(this.index + 1)) {
        this.index += 1; const right = this.power().number;
        if (right === 0) throw syntaxError();
        left = value(left.number % right);
      } else if (this.symbol("(") || this.tokens[this.index]?.kind === "identifier") left = value(left.number * this.power().number);
      else break;
    }
    return left;
  }
  private power(): Value {
    if (this.depth++ > 128) throw syntaxError();
    const base = this.unary();
    const result = this.consume("^") ? value(Math.pow(base.number, this.power().number)) : base;
    this.depth -= 1;
    return result;
  }
  private unary(): Value {
    if (this.consume("+")) return this.unary();
    if (this.consume("-")) { const next = this.unary(); return value(-next.number, next.percentage); }
    const result = this.primary();
    return this.symbol("%") && !this.primaryStart(this.index + 1) && this.consume("%") ? value(result.number / 100, true) : result;
  }
  private primary(): Value {
    const token = this.tokens[this.index++];
    if (!token) throw syntaxError();
    if (token.kind === "number") return value(token.value);
    if (token.kind === "symbol" && token.value === "(") {
      const result = this.additive();
      if (!this.consume(")")) throw syntaxError();
      return result;
    }
    if (token.kind !== "identifier") throw syntaxError();
    const name = token.value.toLowerCase();
    if (this.consume("(")) {
      const args: number[] = [];
      if (!this.symbol(")")) {
        args.push(this.additive().number);
        while (this.consume(",")) args.push(this.additive().number);
      }
      if (!this.consume(")")) throw syntaxError();
      return value(applyFunction(name, args));
    }
    const variable = this.variables.get(token.value) ?? this.variables.get(name);
    if (variable !== undefined) return value(variable);
    if (name === "pi" || name === "π") return value(Math.PI);
    if (name === "e") return value(Math.E);
    if (name === "tau") return value(2 * Math.PI);
    throw syntaxError();
  }
}
function applyFunction(name: string, args: number[]): number {
  if (name === "min" || name === "max") {
    if (!args.length) throw syntaxError();
    return name === "min" ? Math.min(...args) : Math.max(...args);
  }
  if (args.length !== 1) throw syntaxError();
  const n = args[0];
  switch (name) {
    case "sqrt": if (n < 0) throw syntaxError(); return Math.sqrt(n);
    case "abs": return Math.abs(n); case "sin": return Math.sin(n); case "cos": return Math.cos(n); case "tan": return Math.tan(n);
    case "log": if (n <= 0) throw syntaxError(); return Math.log10(n);
    case "ln": if (n <= 0) throw syntaxError(); return Math.log(n);
    case "exp": return Math.exp(n); case "round": return Math.sign(n) * Math.round(Math.abs(n));
    case "floor": return Math.floor(n); case "ceil": return Math.ceil(n);
    default: throw syntaxError();
  }
}
interface Unit { category: string; symbol: string; factor: number }
const UNITS = new Map<string, Unit>();
function unit(category: string, symbol: string, factor: number, aliases: string) {
  for (const key of aliases.split(" ")) UNITS.set(key, { category, symbol, factor });
}
unit("length", "mm", 0.001, "mm millimeter millimeters"); unit("length", "cm", 0.01, "cm centimeter centimeters");
unit("length", "m", 1, "m meter meters"); unit("length", "km", 1000, "km kilometer kilometers");
unit("length", "in", 0.0254, "in inch inches"); unit("length", "ft", 0.3048, "ft foot feet");
unit("length", "yd", 0.9144, "yd yard yards"); unit("length", "mi", 1609.344, "mi mile miles");
unit("mass", "mg", 0.000001, "mg"); unit("mass", "g", 0.001, "g gram grams");
unit("mass", "kg", 1, "kg kilogram kilograms"); unit("mass", "oz", 0.028349523125, "oz");
unit("mass", "lb", 0.45359237, "lb lbs pound pounds");
unit("temperature", "°C", 1, "c °c celsius"); unit("temperature", "°F", 1, "f °f fahrenheit"); unit("temperature", "K", 1, "k kelvin");
unit("data", "B", 1, "b byte bytes"); unit("data", "KB", 1024, "kb"); unit("data", "MB", 1024 ** 2, "mb");
unit("data", "GB", 1024 ** 3, "gb"); unit("data", "TB", 1024 ** 4, "tb");
unit("time", "ms", 0.001, "ms"); unit("time", "sec", 1, "s sec secs second seconds");
unit("time", "min", 60, "min mins minute minutes"); unit("time", "hr", 3600, "h hr hrs hour hours"); unit("time", "day", 86400, "d day days");
unit("volume", "mL", 0.001, "ml"); unit("volume", "L", 1, "l liter liters");
unit("volume", "gal", 3.785411784, "gal gallon gallons"); unit("volume", "cup", 0.2365882365, "cup cups");

function formatted(number: number, decimals = 6): string {
  const normalized = Math.abs(number) < 1e-12 ? 0 : number;
  if (Number.isInteger(normalized) && Math.abs(normalized) < 1e15) return String(normalized);
  const factor = 10 ** decimals;
  const rounded = Math.sign(normalized) * Math.round(Math.abs(normalized) * factor) / factor;
  return rounded.toFixed(decimals).replace(/(\.\d*?)0+$/, "$1").replace(/\.$/, "");
}
function evaluateExpression(expression: string, variables: Map<string, number>): { number: number; result: string } {
  const conversion = expression.match(/^(.+?)\s*([a-zA-Z°]+)\s+(?:to|in)\s+([a-zA-Z°]+)$/i);
  if (conversion) {
    const from = UNITS.get(conversion[2].toLowerCase()), to = UNITS.get(conversion[3].toLowerCase());
    if (!from || !to || from.category !== to.category) throw syntaxError();
    const amount = new MathParser(tokenize(conversion[1]), variables).parse();
    let converted: number;
    if (from.category === "temperature") {
      const celsius = from.symbol === "°F" ? (amount - 32) * 5 / 9 : from.symbol === "K" ? amount - 273.15 : amount;
      converted = to.symbol === "°F" ? celsius * 9 / 5 + 32 : to.symbol === "K" ? celsius + 273.15 : celsius;
    } else converted = amount * from.factor / to.factor;
    if (!Number.isFinite(converted)) throw syntaxError();
    return { number: converted, result: formatted(converted, Math.abs(converted) < 0.01 && converted !== 0 ? 4 : 2) + " " + to.symbol };
  }
  const parsed = new MathParser(tokenize(expression), variables).parse();
  return { number: parsed, result: formatted(parsed) };
}
export function evaluateMathLines(lines: readonly string[]): (string | null)[] {
  const variables = new Map<string, number>();
  return lines.map(line => {
    let expression = line.trim();
    const explicit = expression.endsWith("=");
    if (explicit) expression = expression.slice(0, -1).trim();
    if (!expression || expression.length > 16384) return null;
    let assigned: string | undefined;
    const equals = expression.indexOf("=");
    if (equals >= 0) {
      assigned = expression.slice(0, equals).trim();
      if (!/^[\p{L}_][\p{L}\p{N}_]*$/u.test(assigned)) return null;
      expression = expression.slice(equals + 1).trim();
    } else if (!explicit) return null;
    try {
      const evaluation = evaluateExpression(expression, variables);
      if (assigned) variables.set(assigned, evaluation.number);
      return explicit ? evaluation.result : null;
    } catch { return null; }
  });
}

export const mathNotesKey = new PluginKey("aexusMathNotes");
export const MathNotes = Extension.create<{ enabled: boolean; linesBefore: () => readonly string[] }>({
  name: "aexusMathNotes",
  addOptions() { return { enabled: true, linesBefore: () => [] }; },
  addProseMirrorPlugins() {
    const options = this.options, editor = this.editor;
    let hasMath = true;
    return [new Plugin({
      key: mathNotesKey,
      appendTransaction: (transactions, oldState, state) => {
        if (!options.enabled || !editor.isEditable || editor.view.composing) return null;
        const forced = transactions.some(tr => tr.getMeta(mathNotesKey));
        if (!forced && !transactions.some(tr => tr.docChanged)) return null;
        const before = options.linesBefore();
        if (!forced && !hasMath && !before.some(line => line.includes("="))) {
          if (oldState.doc.childCount === state.doc.childCount && state.selection.$from.depth >= 1) {
            const idx = state.selection.$from.index(0);
            if (!state.doc.child(idx).textContent.includes("=")) {
              let singleChanged = true;
              for (let i = 0; i < state.doc.childCount; i += 1) {
                if (i !== idx && state.doc.child(i) !== oldState.doc.child(i)) { singleChanged = false; break; }
              }
              if (singleChanged) return null;
            }
          }
        }
        const paragraphs: { text: string; pos: number; lastTextEnd: number }[] = [];
        let foundEquals = false;
        let foundMark = false;
        state.doc.forEach((paragraph, pos) => {
          const lineText = paragraph.textContent;
          if (lineText.includes("=")) foundEquals = true;
          let lastTextEnd = 0;
          paragraph.descendants((node, offset) => {
            if (node.isText) {
              lastTextEnd = pos + 1 + offset + node.nodeSize;
              if (!foundMark && node.marks.some(mark => mark.type.name === "aexusStyle" && !!text(mark.attrs.mathResult))) foundMark = true;
            }
          });
          paragraphs.push({ text: lineText, pos, lastTextEnd });
        });
        hasMath = foundEquals || foundMark;
        if (!foundEquals && !foundMark) return null;
        const results = evaluateMathLines([...before, ...paragraphs.map(paragraph => paragraph.text)]);
        const tr = state.tr;
        let nextFoundMark = false;
        state.doc.forEach((paragraph, pos, index) => {
          const result = results[before.length + index];
          if (result) nextFoundMark = true;
          paragraph.descendants((node, offset) => {
            if (!node.isText) return;
            const start = pos + 1 + offset;
            const current = node.marks.find(mark => mark.type.name === "aexusStyle");
            const desired = start + node.nodeSize === paragraphs[index].lastTextEnd ? result : null;
            if (text(current?.attrs.mathResult) === (desired ?? "")) return;
            const attrs = { ...record(current?.attrs), mathResult: desired };
            tr.addMark(start, start + node.nodeSize, state.schema.marks.aexusStyle.create(attrs));
          });
        });
        hasMath = foundEquals || nextFoundMark;
        return tr.docChanged ? tr.setMeta("addToHistory", false) : null;
      },
    })];
  },
});

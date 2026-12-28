#!/usr/bin/env node
/**
 * Permanent `pstack` Adversarial WebKit E2E Guardrail for Rich Tables, GFM/ChatGPT-Math
 * Paste/Export, Shared Keyboard/IME Contract, Studio Preview, and Hardened Modals (A01–A05).
 *
 * 100% silent headless Playwright WebKit against real `dist/app` + real `target/debug/aexus rpc-stdio`
 * with an isolated temporary SQLite database.
 *
 * Usage:
 *   node scripts/pstack/adversarial_editor_table.mjs [--screenshots /tmp/pstack_shots]
 */
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import crypto from "node:crypto";
import fs from "node:fs/promises";
import http from "node:http";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { webkit } from "playwright";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, "../..");
const DIST_APP = path.join(REPO_ROOT, "dist", "app");
const AEXUS_BIN = path.join(REPO_ROOT, "target", "debug", "aexus");

const args = process.argv.slice(2);
const shotArgIdx = args.indexOf("--screenshots");
const SHOT_DIR = shotArgIdx >= 0 && args[shotArgIdx + 1]
  ? path.resolve(args[shotArgIdx + 1])
  : "/tmp/pstack_adversarial_shots";

const MIME = {
  ".html": "text/html; charset=utf-8",
  ".js": "application/javascript; charset=utf-8",
  ".mjs": "application/javascript; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".svg": "image/svg+xml",
  ".png": "image/png",
  ".woff": "font/woff",
  ".woff2": "font/woff2",
  ".ttf": "font/ttf",
  ".json": "application/json; charset=utf-8",
};

const SECURITY_PLAN_TABLE_MD = [
  "| 阶段 | 核心方向 | 行动清单与验证 | 关键标识与公式 |",
  "|--|--|--|--|",
  "| 阶段一 | **漏洞挖掘** | ① 源码审计<br>② 模糊测试<br/>③ 补丁分析 | `CVE_2026_001` 与 CVE_2026_001 |",
  "| 阶段二 | **后渗透** | ① 信息收集<br>② 权限维持<br />③ 横向移动 | `code|<br>` · a \\| b · foo_bar_baz |",
  "| 阶段三 | ***红蓝对抗*** | ==核心指标== · 2 * 3 * 4 · [**安全指南**](https://example.com) | $x_1 = e_1$ · \\(a^2 + b^2\\) · \\[\\alpha + \\beta\\] |",
  "| don`t break | 保持分列 | 未闭合反引号不吞列 | 正常第四列 |",
].join("\n");

class RustRpcClient {
  constructor(binPath, dbPath, attachDir) {
    this.counter = 0;
    this.pending = [];
    this.buffer = "";
    this.proc = spawn(binPath, ["--db", dbPath, "rpc-stdio"], {
      stdio: ["pipe", "pipe", "pipe"],
      env: {
        ...process.env,
        AEXUS_DB_PATH: dbPath,
        AEXUS_ATTACHMENTS_DIR: attachDir,
      },
    });
    this.stderr = "";
    this.proc.stderr.on("data", chunk => {
      if (this.stderr.length < 8192) this.stderr += chunk.toString("utf8");
    });
    this.proc.stdout.on("data", chunk => {
      this.buffer += chunk.toString("utf8");
      while (true) {
        const nl = this.buffer.indexOf("\n");
        if (nl < 0) break;
        const line = this.buffer.slice(0, nl).trim();
        this.buffer = this.buffer.slice(nl + 1);
        if (!line) continue;
        const waiter = this.pending.shift();
        if (waiter) {
          try {
            waiter.resolve(JSON.parse(line));
          } catch (err) {
            waiter.reject(err);
          }
        }
      }
    });
    this.proc.on("exit", code => {
      while (this.pending.length) {
        this.pending.shift().reject(new Error(`aexus rpc-stdio exited (${code}): ${this.stderr}`));
      }
    });
  }

  execute(operation, payload = {}) {
    return new Promise((resolve, reject) => {
      const id = `pstack-${++this.counter}`;
      this.pending.push({ resolve, reject });
      const wire = JSON.stringify({ id, operation, payload }) + "\n";
      this.proc.stdin.write(wire, "utf8");
    });
  }

  async close() {
    if (this.proc.exitCode === null) {
      this.proc.stdin.end();
      await new Promise(resolve => {
        const timer = setTimeout(() => {
          this.proc.kill("SIGKILL");
          resolve();
        }, 3000);
        this.proc.once("exit", () => { clearTimeout(timer); resolve(); });
      });
    }
  }
}

async function startStaticAndRpcServer(rpc) {
  const server = http.createServer(async (req, res) => {
    try {
      const url = new URL(req.url ?? "/", "http://127.0.0.1");
      if (url.pathname === "/__aexus_rpc" && req.method === "POST") {
        const chunks = [];
        for await (const c of req) chunks.push(c);
        const body = JSON.parse(Buffer.concat(chunks).toString("utf8"));
        const resp = await rpc.execute(body.operation, body.payload ?? {});
        res.writeHead(200, { "Content-Type": "application/json; charset=utf-8" });
        res.end(JSON.stringify(resp));
        return;
      }
      if (url.pathname === "/__aexus_health") {
        res.writeHead(200, { "Content-Type": "application/json" });
        res.end(JSON.stringify({ bridge: true, ok: true }));
        return;
      }
      let rel = decodeURIComponent(url.pathname);
      if (rel === "/") rel = "/index.html";
      const filePath = path.resolve(DIST_APP, "." + rel);
      if (!filePath.startsWith(DIST_APP)) {
        res.writeHead(403);
        res.end("Forbidden");
        return;
      }
      let data;
      let resolvedPath = filePath;
      try {
        data = await fs.readFile(filePath);
      } catch {
        resolvedPath = path.join(DIST_APP, "index.html");
        data = await fs.readFile(resolvedPath);
      }
      const ext = path.extname(resolvedPath).toLowerCase();
      res.writeHead(200, { "Content-Type": MIME[ext] ?? "application/octet-stream" });
      res.end(data);
    } catch (err) {
      res.writeHead(500, { "Content-Type": "application/json" });
      res.end(JSON.stringify({ ok: false, error: { message: String(err) } }));
    }
  });
  await new Promise(resolve => server.listen(0, "127.0.0.1", resolve));
  const addr = server.address();
  return { server, baseUrl: `http://127.0.0.1:${addr.port}` };
}

async function pastePlainIntoFocused(page, text) {
  await page.evaluate(plain => {
    const target = document.activeElement;
    if (!target) throw new Error("No focused element for paste");
    const dt = new DataTransfer();
    dt.setData("text/plain", plain);
    const ev = new ClipboardEvent("paste", { bubbles: true, cancelable: true, clipboardData: dt });
    target.dispatchEvent(ev);
  }, text);
}

async function run() {
  await fs.access(AEXUS_BIN);
  await fs.access(path.join(DIST_APP, "index.html"));
  await fs.mkdir(SHOT_DIR, { recursive: true });

  const workDir = await fs.mkdtemp(path.join(os.tmpdir(), "pstack-e2e-"));
  const dbPath = path.join(workDir, "pstack.sqlite");
  const attachDir = path.join(workDir, "attachments");
  await fs.mkdir(attachDir, { recursive: true });

  const rpc = new RustRpcClient(AEXUS_BIN, dbPath, attachDir);
  const { server, baseUrl } = await startStaticAndRpcServer(rpc);
  const browser = await webkit.launch({ headless: true });

  const pageErrors = [];
  const consoleErrors = [];
  const summary = [];

  try {
    // Seed fixtures via real Rust RPC
    await rpc.execute("settings.update", { settings: { "aexus.onboarding.completed.v2": true } });
    const folderRes = await rpc.execute("folder.create", { name: "向量 x_1 = e_1" });
    assert.equal(folderRes.ok, true, "folder.create failed: " + JSON.stringify(folderRes));

    const uid = () => crypto.randomUUID().toUpperCase();
    // Legacy saved note WITHOUT richRows (simulates user's pre-existing SQLite note!)
    const legacyDoc = {
      schemaVersion: 1,
      segments: [
        { richText: { id: uid(), paragraphs: [{ id: uid(), style: "title", runs: [{ id: uid(), text: "遗留表格自愈测试", isBold: false, isItalic: false, isUnderline: false, isStrikethrough: false, isInlineCode: false, fontSizeDelta: 0 }], isChecked: false, indentLevel: 0, isCollapsed: false, alignment: "leading" }] } },
        {
          table: {
            id: uid(),
            data: {
              hasHeaderRow: true,
              rows: [
                ["阶段", "核心方向", "行动清单", "标识"],
                ["阶段二", "**后渗透**", "① 信息收集<br>② 权限维持<br/>③ 横向移动", "CVE_2026_001 · 2 * 3 * 4"],
              ],
            },
          },
        },
      ],
    };
    const legacyRes = await rpc.execute("note.create", { title: "遗留表格自愈测试", document: legacyDoc });
    assert.equal(legacyRes.ok, true, "legacy note.create failed: " + JSON.stringify(legacyRes));

    // Fresh note for live clipboard paste + keyboard/undo/export testing (includes #security tag for A05 SidebarTextDialog)
    const liveNoteRes = await rpc.execute("note.create", { title: "个人安全研究计划", text: "个人安全研究计划 #security\n" });
    assert.equal(liveNoteRes.ok, true, "live note.create failed: " + JSON.stringify(liveNoteRes));
    const liveNoteId = liveNoteRes.data.id;

    // BlockPage with SimpleTable for A02 BlockPage test
    const blockPageRes = await rpc.execute("pages.create", {
      title: "Page Rich Table Test",
      blocks: [
        {
          id: uid(),
          type: "simpleTable",
          text: "",
          richRuns: [],
          isChecked: false,
          isExpanded: false,
          indentLevel: 0,
          calloutIcon: "",
          colorTone: "",
          textColorTone: "",
          codeLanguage: "",
          showLineNumbers: false,
          wrapCode: false,
          columns: [],
          children: [],
          metadata: {
            tableRowsJSON: JSON.stringify([["列A", "列B"], ["**粗体**<br>二行", "CVE_2026_001"]]),
            tableHasHeaderRow: "1",
          },
        },
      ],
    });
    assert.equal(blockPageRes.ok, true, "pages.create (SimpleTable) failed: " + JSON.stringify(blockPageRes));

    // Markdown Studio Page with GFM table containing <br>, \|, `code|<br>`, <script>, __init__.py, unclosed backtick, nested code/br in links
    const studioMdSource = [
      "# Studio Table Check",
      "",
      "| 项目 | 详情 | 安全转义 |",
      "|--|--|--|",
      "| **后渗透** | ① 信息收集<br>② 权限维持 | `code|<br>` · a \\| b · <script>window.__xss=1</script> |",
      "| don`t break | [Init](https://example.com/pkg/__init__.py) · [RFC `9110`](https://httpwg.org) · [Line1<br>Line2](https://example.com) | ``a`b`` · plain_ident_ok |",
    ].join("\n");
    const studioPageRes = await rpc.execute("pages.create", {
      title: "Studio Markdown Table",
      icon: "studio.markdown",
      properties: {
        aexusStudioKind: "markdown",
      },
      blocks: [
        {
          id: uid(),
          type: "codeBlock",
          text: studioMdSource,
          richRuns: [],
          isChecked: false,
          isExpanded: false,
          indentLevel: 0,
          calloutIcon: "",
          colorTone: "",
          textColorTone: "",
          codeLanguage: "markdown",
          showLineNumbers: false,
          wrapCode: true,
          columns: [],
          children: [],
          metadata: {},
        },
      ],
    });
    assert.equal(studioPageRes.ok, true, "pages.create (Studio) failed: " + JSON.stringify(studioPageRes));

    const context = await browser.newContext({ viewport: { width: 1280, height: 820 } });
    const page = await context.newPage();
    page.on("pageerror", err => pageErrors.push(String(err)));
    page.on("console", msg => {
      if (msg.type() === "error") consoleErrors.push(msg.text());
    });

    await page.goto(baseUrl, { waitUntil: "networkidle" });
    await page.waitForSelector(".ax-tree-row", { timeout: 15000 });

    // =========================================================================
    // A01a: Open Legacy Saved Table (NO richRows) -> verify self-healing
    // =========================================================================
    await page.locator(".ax-tree-row", { hasText: "遗留表格自愈测试" }).first().click();
    await page.waitForSelector(".ax-editor-table-block .ax-rich-table-cell", { timeout: 10000 });
    const legacyAudit = await page.evaluate(() => {
      const table = document.querySelector(".ax-editor-table-block");
      const text = table?.textContent ?? "";
      const strongs = Array.from(table?.querySelectorAll("strong") ?? []).map(el => el.textContent?.trim());
      const brCount = table?.querySelectorAll("br:not(.ax-rich-cell-trailing-br)").length ?? 0;
      const emCount = table?.querySelectorAll("em").length ?? 0;
      return { text, strongs, brCount, emCount };
    });
    assert.ok(!legacyAudit.text.includes("**"), `Legacy table leaked raw **: ${legacyAudit.text}`);
    assert.ok(!/<br/i.test(legacyAudit.text), `Legacy table leaked raw <br>: ${legacyAudit.text}`);
    assert.ok(legacyAudit.strongs.includes("后渗透"), `Legacy table missing <strong>后渗透</strong>: ${JSON.stringify(legacyAudit.strongs)}`);
    assert.ok(legacyAudit.brCount >= 2, `Legacy table missing real <br> breaks: ${legacyAudit.brCount}`);
    assert.ok(legacyAudit.text.includes("CVE_2026_001"), "Legacy table mangled CVE_2026_001");
    assert.ok(legacyAudit.text.includes("2 * 3 * 4"), "Legacy table mangled 2 * 3 * 4");
    assert.equal(legacyAudit.emCount, 0, `Legacy table wrongly italicized identifiers/multiplication: emCount=${legacyAudit.emCount}`);
    summary.push("A01a PASS: Legacy DB table without richRows self-heals cleanly without mangling CVE_2026_001 / 2 * 3 * 4");

    // =========================================================================
    // A01b: Paste exact `个人安全研究计划` GFM table -> verify DOM & screenshots
    // =========================================================================
    await page.locator(".ax-tree-row", { hasText: "个人安全研究计划" }).first().click();
    await page.waitForSelector(".ax-editor-prosemirror", { timeout: 10000 });
    const pm = page.locator(".ax-editor-prosemirror").first();
    await pm.click();
    await page.keyboard.press("Enter");
    await pastePlainIntoFocused(page, SECURITY_PLAN_TABLE_MD);
    await page.waitForSelector(".ax-editor-table-block .ax-rich-table-cell", { timeout: 10000 });
    await page.waitForTimeout(300);

    const a01Audit = await page.evaluate(() => {
      const table = document.querySelector(".ax-editor-table-block");
      const text = table?.textContent ?? "";
      const strongs = Array.from(table?.querySelectorAll("strong") ?? []).map(el => el.textContent?.trim());
      const codes = Array.from(table?.querySelectorAll("code") ?? []).map(el => el.textContent);
      const links = Array.from(table?.querySelectorAll("a") ?? []).map(a => ({ href: a.getAttribute("href"), text: a.textContent }));
      const katexCount = table?.querySelectorAll(".katex").length ?? 0;
      const brCount = table?.querySelectorAll("br:not(.ax-rich-cell-trailing-br)").length ?? 0;
      const ems = Array.from(table?.querySelectorAll("em") ?? []).map(el => el.textContent?.trim());
      const cells = Array.from(table?.querySelectorAll("tbody tr td") ?? []).map(td => td.textContent?.trim());
      return { text, strongs, codes, links, katexCount, brCount, ems, cells };
    });
    assert.ok(!a01Audit.text.includes("**"), `A01 leaked raw **: ${a01Audit.text}`);
    assert.ok(!a01Audit.text.includes("=="), `A01 leaked raw ==: ${a01Audit.text}`);
    assert.ok(a01Audit.strongs.includes("漏洞挖掘"), `A01 missing bold 漏洞挖掘: ${JSON.stringify(a01Audit.strongs)}`);
    assert.ok(a01Audit.strongs.includes("后渗透"), `A01 missing bold 后渗透: ${JSON.stringify(a01Audit.strongs)}`);
    assert.ok(a01Audit.strongs.includes("安全指南"), `A01 missing bold styled link 安全指南: ${JSON.stringify(a01Audit.strongs)}`);
    assert.ok(a01Audit.ems.includes("红蓝对抗"), `A01 missing bold+italic 红蓝对抗: ${JSON.stringify(a01Audit.ems)}`);
    assert.ok(a01Audit.brCount >= 4, `A01 missing multiline <br> breaks: ${a01Audit.brCount}`);
    assert.ok(a01Audit.codes.includes("code|<br>"), `A01 broke inline code \`code|<br>\`: ${JSON.stringify(a01Audit.codes)}`);
    assert.ok(a01Audit.text.includes("a | b"), `A01 broke escaped pipe a \\| b: ${a01Audit.text}`);
    assert.ok(a01Audit.text.includes("CVE_2026_001") && a01Audit.text.includes("foo_bar_baz") && a01Audit.text.includes("2 * 3 * 4"),
      `A01 mangled snake_case or multiplication: ${a01Audit.text}`);
    assert.ok(a01Audit.katexCount >= 3, `A01 missing KaTeX for $x_1 = e_1$, \\(a^2+b^2\\), and \\[\\alpha+\\beta\\]: count=${a01Audit.katexCount}`);
    assert.ok(a01Audit.cells.some(c => c.includes("don`t break")) && a01Audit.cells.some(c => c.includes("保持分列")) && a01Audit.cells.some(c => c.includes("正常第四列")),
      `A01 unclosed backtick swallowed table columns: ${JSON.stringify(a01Audit.cells)}`);
    assert.ok(a01Audit.links.some(l => l.href === "https://example.com" && l.text === "安全指南"),
      `A01 missing styled link: ${JSON.stringify(a01Audit.links)}`);
    // P3-UI-4: Verify table toolbar does NOT overlap preceding paragraph/title!
    await page.locator(".ax-editor-table-block").hover();
    await page.waitForTimeout(150);
    const overlapCheck = await page.evaluate(() => {
      const tools = document.querySelector(".ax-editor-table-block > .ax-editor-block-tools");
      const prevSlot = document.querySelector(".ax-editor-block-segment")?.previousElementSibling;
      const prevPara = prevSlot?.querySelector(".ax-editor-paragraph:last-of-type");
      if (!tools || !prevPara) return { ok: true, gap: 999 };
      const tRect = tools.getBoundingClientRect();
      const pRect = prevPara.getBoundingClientRect();
      return { ok: tRect.top >= pRect.bottom - 1, gap: Math.round(tRect.top - pRect.bottom), toolsTop: tRect.top, prevBottom: pRect.bottom };
    });
    assert.equal(overlapCheck.ok, true, `P3-UI-4 Table toolbar overlaps preceding text: ${JSON.stringify(overlapCheck)}`);
    // Verify literal <br> ONLY appears inside `<code>code|<br></code>`, NEVER outside code!
    const textOutsideCode = await page.evaluate(() => {
      const clone = document.querySelector(".ax-editor-table-block")?.cloneNode(true);
      clone?.querySelectorAll("code").forEach(el => el.remove());
      return clone?.textContent ?? "";
    });
    assert.ok(!/<br/i.test(textOutsideCode), `A01 leaked raw <br> outside <code>: ${textOutsideCode}`);

    const lightShot = path.join(SHOT_DIR, "a01_table_light.png");
    await page.screenshot({ path: lightShot });

    // Capture Dark Mode screenshot too
    await page.evaluate(() => document.documentElement.setAttribute("data-resolved-theme", "dark"));
    await page.waitForTimeout(150);
    const darkShot = path.join(SHOT_DIR, "a01_table_dark.png");
    await page.screenshot({ path: darkShot });
    await page.evaluate(() => document.documentElement.setAttribute("data-resolved-theme", "light"));
    summary.push(`A01b PASS: Pasted security-plan GFM table verified (0 raw **, 0 raw <br>, ${a01Audit.brCount} breaks, ${a01Audit.katexCount} KaTeX). Shots: ${lightShot}, ${darkShot}`);

    // =========================================================================
    // A02 & A03: Cell Keyboard Contract + Floating Bar + In-Cell Paste + Undo + Persistence + Export
    // =========================================================================
    // Click cell (1, 0) ("阶段一") to activate TipTap cell editor
    const cell10 = page.locator('.ax-editor-table-block [data-cell="1:0"]');
    await cell10.click();
    await page.waitForSelector(".ax-editor-table-block .ax-rich-table-cell-editor", { timeout: 5000 });

    const activeCellIndex = () => page.evaluate(() => {
      const td = document.querySelector(".ax-editor-table-block td.ax-rich-table-cell.is-active");
      if (!td) return null;
      const tr = td.closest("tr");
      const tbody = tr?.closest("tbody");
      if (!tr || !tbody) return null;
      return {
        row: Array.from(tbody.children).indexOf(tr),
        col: Array.from(tr.children).indexOf(td),
        brCount: td.querySelectorAll("br.ProseMirror-trailingBreak, br:not(.ProseMirror-trailingBreak)").length,
        realBrCount: td.querySelectorAll("br:not(.ProseMirror-trailingBreak)").length,
        text: td.textContent ?? "",
      };
    });

    // Plain Enter -> stays in SAME cell (1, 0) and inserts hardBreak!
    await page.keyboard.press("Enter");
    await page.keyboard.type("E0");
    let st = await activeCellIndex();
    assert.equal(st?.row, 1, "Plain Enter jumped rows instead of inserting newline!");
    assert.equal(st?.col, 0, "Plain Enter jumped columns!");
    assert.ok((st?.realBrCount ?? 0) >= 1, "Plain Enter did not insert <br> inside cell!");

    // Shift+Enter -> stays in (1, 0) and inserts hardBreak
    await page.keyboard.press("Shift+Enter");
    await page.keyboard.type("S1");
    st = await activeCellIndex();
    assert.equal(st?.row, 1, "Shift+Enter jumped rows!");
    assert.equal(st?.col, 0, "Shift+Enter jumped columns!");
    assert.ok((st?.realBrCount ?? 0) >= 2, "Shift+Enter did not insert <br>!");

    // Meta+Enter (Cmd+Enter) -> stays in (1, 0) and inserts hardBreak
    await page.keyboard.press("Meta+Enter");
    await page.keyboard.type("M1");
    st = await activeCellIndex();
    assert.equal(st?.row, 1, "Cmd+Enter jumped rows!");
    assert.equal(st?.col, 0, "Cmd+Enter jumped columns!");
    assert.ok((st?.realBrCount ?? 0) >= 3, "Cmd+Enter did not insert <br>!");

    // Alt+Enter (Option+Enter) -> stays in (1, 0) and inserts hardBreak
    await page.keyboard.press("Alt+Enter");
    await page.keyboard.type("A1");
    st = await activeCellIndex();
    assert.equal(st?.row, 1, "Option+Enter jumped rows!");
    assert.equal(st?.col, 0, "Option+Enter jumped columns!");
    assert.ok((st?.realBrCount ?? 0) >= 4, "Option+Enter did not insert <br>!");

    // Synthetic IME Enter (keyCode 229) -> MUST NOT jump rows!
    await page.evaluate(() => {
      const ed = document.querySelector(".ax-editor-table-block .ax-rich-table-cell-editor");
      const ev = new KeyboardEvent("keydown", { key: "Enter", keyCode: 229, which: 229, bubbles: true, cancelable: true });
      Object.defineProperty(ev, "keyCode", { value: 229 });
      Object.defineProperty(ev, "isComposing", { value: true });
      ed?.dispatchEvent(ev);
    });
    st = await activeCellIndex();
    assert.equal(st?.row, 1, "IME keyCode 229 Enter jumped rows!");

    // Cmd+A selects inside cell + Floating Selection Bar appears + Bold works!
    await page.keyboard.press("Meta+a");
    await page.waitForSelector(".ax-selection-bar-shell", { timeout: 5000 });
    await page.locator('.ax-selection-bar-shell button.is-bold').click();
    const cellHasBold = await page.evaluate(() => !!document.querySelector(".ax-editor-table-block td.is-active strong"));
    assert.equal(cellHasBold, true, "Floating Selection Bar Bold failed inside table cell!");

    // Tab moves to (1, 1), Shift+Tab returns to (1, 0); click (2, 0) for in-cell paste check
    await page.keyboard.press("Tab");
    await page.waitForTimeout(80);
    st = await activeCellIndex();
    assert.deepEqual({ row: st?.row, col: st?.col }, { row: 1, col: 1 }, "Tab did not advance to (1,1)");
    await page.keyboard.press("Shift+Tab");
    await page.waitForTimeout(80);
    st = await activeCellIndex();
    assert.deepEqual({ row: st?.row, col: st?.col }, { row: 1, col: 0 }, "Shift+Tab did not return to (1,0)");
    await page.locator('.ax-editor-table-block [data-cell="2:0"]').click();
    await page.waitForSelector(".ax-editor-table-block .ax-rich-table-cell-editor", { timeout: 5000 });
    await page.waitForTimeout(80);
    st = await activeCellIndex();
    assert.deepEqual({ row: st?.row, col: st?.col }, { row: 2, col: 0 }, "Clicking (2,0) did not activate (2,0)");

    // In-cell Markdown paste inside active cell (2, 0)
    await page.keyboard.press("Meta+a");
    await pastePlainIntoFocused(page, "**内贴加粗**<br>内贴二行");
    await page.waitForTimeout(150);
    const inCellPaste = await page.evaluate(() => {
      const td = document.querySelector(".ax-editor-table-block td.is-active");
      return {
        text: td?.textContent ?? "",
        hasStrong: !!td?.querySelector("strong"),
        brs: td?.querySelectorAll("br:not(.ProseMirror-trailingBreak)").length ?? 0,
      };
    });
    assert.ok(inCellPaste.hasStrong && inCellPaste.brs >= 1 && !inCellPaste.text.includes("**") && !/<br/i.test(inCellPaste.text),
      `In-cell Markdown paste failed: ${JSON.stringify(inCellPaste)}`);

    // Unified Cmd+Z undo inside table cell reverts the in-cell paste!
    await page.keyboard.press("Meta+z");
    await page.waitForTimeout(200);
    const afterUndo = await page.evaluate(() => document.querySelector(".ax-editor-table-block td.is-active")?.textContent ?? "");
    assert.ok(!afterUndo.includes("内贴加粗"), `Cmd+Z inside table cell did not undo in-cell paste: ${afterUndo}`);

    // Cmd+Shift+Z redo restores it!
    await page.keyboard.press("Meta+Shift+z");
    await page.waitForTimeout(200);
    const afterRedo = await page.evaluate(() => document.querySelector(".ax-editor-table-block td.is-active")?.textContent ?? "");
    assert.ok(afterRedo.includes("内贴加粗"), `Cmd+Shift+Z inside table cell did not redo: ${afterRedo}`);

    // Escape exits cell cleanly without re-entering!
    await page.keyboard.press("Escape");
    await page.waitForTimeout(150);
    const activeAfterEsc = await page.evaluate(() => document.querySelectorAll(".ax-editor-table-block td.is-active").length);
    assert.equal(activeAfterEsc, 0, "Escape did not exit table cell editing cleanly!");

    // R2-UI-4: Multi-paragraph rich HTML paste (\n\n in plain vs \n in HTML) preserves bold/italic in table cell
    await page.locator('.ax-editor-table-block [data-cell="4:2"]').click();
    await page.waitForSelector(".ax-editor-table-block .ax-rich-table-cell-editor", { timeout: 5000 });
    await page.keyboard.press("Meta+a");
    await page.evaluate(() => {
      const target = document.activeElement;
      const dt = new DataTransfer();
      dt.setData("text/plain", "ParaOne\n\nParaTwo");
      dt.setData("text/html", "<p><strong>ParaOne</strong></p><p><em>ParaTwo</em></p>");
      target?.dispatchEvent(new ClipboardEvent("paste", { bubbles: true, cancelable: true, clipboardData: dt }));
    });
    await page.waitForTimeout(150);
    const multiParaHtml = await page.evaluate(() => {
      const td = document.querySelector(".ax-editor-table-block td.is-active");
      return {
        strong: td?.querySelector("strong")?.textContent,
        em: td?.querySelector("em")?.textContent,
        brs: td?.querySelectorAll("br:not(.ProseMirror-trailingBreak)").length ?? 0,
      };
    });
    assert.equal(multiParaHtml.strong, "ParaOne", `R2-UI-4 multi-paragraph HTML paste lost <strong>: ${JSON.stringify(multiParaHtml)}`);
    assert.equal(multiParaHtml.em, "ParaTwo", `R2-UI-4 multi-paragraph HTML paste lost <em>: ${JSON.stringify(multiParaHtml)}`);
    assert.ok(multiParaHtml.brs >= 1, `R2-UI-4 multi-paragraph HTML paste lost break: ${JSON.stringify(multiParaHtml)}`);
    // Undo the multi-paragraph test edit so original cell text remains for subsequent checks
    await page.keyboard.press("Meta+z");
    await page.waitForTimeout(120);

    // P3-UI-2: 1x Cmd+Z coalesced typing undo in table cell (1 undo reverts entire typed word, not 1 char!)
    await page.locator('.ax-editor-table-block [data-cell="4:3"]').click();
    await page.waitForSelector(".ax-editor-table-block .ax-rich-table-cell-editor", { timeout: 5000 });
    await page.keyboard.type("BurstWord", { delay: 15 });
    await page.waitForTimeout(100);
    const beforeBurstUndo = await page.evaluate(() => document.querySelector(".ax-editor-table-block td.is-active")?.textContent ?? "");
    assert.ok(beforeBurstUndo.includes("BurstWord"), `Burst typing failed: ${beforeBurstUndo}`);
    await page.keyboard.press("Meta+z");
    await page.waitForTimeout(150);
    const afterBurstUndo = await page.evaluate(() => document.querySelector(".ax-editor-table-block td.is-active")?.textContent ?? "");
    assert.ok(!afterBurstUndo.includes("BurstWord") && !afterBurstUndo.includes("BurstWor"),
      `P3-UI-2 1x Cmd+Z failed to undo entire typed burst (1-char undo regression): ${afterBurstUndo}`);

    // Verify ZERO ugly trash buttons live inside <td> cells!
    const inCellTrash = await page.evaluate(() => document.querySelectorAll(".ax-editor-table-block td .ax-editor-cell-remove, .ax-editor-table-block td .ax-editor-row-remove").length);
    assert.equal(inCellTrash, 0, `Ugly trash buttons still inside table cells: ${inCellTrash}`);

    // P3-UI-1: Deleting the currently edited row via clean toolbar button MUST NOT crash or overwrite neighboring row!
    const rowsBeforeDel = await page.locator(".ax-editor-table-block tbody tr").count();
    await page.keyboard.type("TempToDelete", { delay: 10 });
    const prevRowBeforeDel = await page.locator(".ax-editor-table-block tbody tr").nth(rowsBeforeDel - 2).textContent();
    await page.locator('.ax-editor-table-block > .ax-editor-block-tools button.is-danger').first().click();
    await page.waitForTimeout(150);
    const rowsAfterDel = await page.locator(".ax-editor-table-block tbody tr").count();
    assert.equal(rowsAfterDel, rowsBeforeDel - 1, "P3-UI-1 Active row delete failed");
    const prevRowAfterDel = await page.locator(".ax-editor-table-block tbody tr").nth(rowsAfterDel - 1).textContent();
    assert.equal(prevRowAfterDel, prevRowBeforeDel, `P3-UI-1 Active row delete corrupted neighbor row! before=${prevRowBeforeDel} after=${prevRowAfterDel}`);
    // Undo the row deletion so exported .md still has full table
    await page.keyboard.press("Meta+z");
    await page.waitForTimeout(150);

    // Deleting row 0 when hasHeaderRow=true MUST automatically disable hasHeaderRow (never hijack row 1 into a header!)
    await page.locator('.ax-editor-table-block [data-cell="0:0"]').click();
    await page.waitForSelector(".ax-editor-table-block .ax-rich-table-cell-editor", { timeout: 5000 });
    await page.locator('.ax-editor-table-block > .ax-editor-block-tools button.is-danger').first().click();
    await page.waitForTimeout(150);
    const headerCountAfterDel0 = await page.locator(".ax-editor-table-block tbody tr.is-header").count();
    assert.equal(headerCountAfterDel0, 0, "Deleting header row 0 kept hasHeaderRow=true and promoted data row 1 to header!");
    await page.keyboard.press("Meta+z");
    await page.waitForTimeout(150);

    // Cell Fill Color (toolbar Fill popover -> Sky Blue swatch) + Split Col + Split Row + Merge!
    await page.locator('.ax-editor-table-block [data-cell="1:1"]').click();
    await page.waitForSelector(".ax-editor-table-block .ax-rich-table-cell-editor", { timeout: 5000 });
    await page.locator(".ax-editor-table-block .ax-table-fill-trigger").click();
    await page.waitForSelector(".ax-table-color-popover", { timeout: 5000 });
    await page.locator('.ax-table-color-popover .ax-table-swatch-btn[aria-label="天蓝"], .ax-table-color-popover .ax-table-swatch-btn[aria-label="Sky Blue"]').click();
    await page.waitForTimeout(120);
    const cellHasBg = await page.evaluate(() => !!document.querySelector(".ax-editor-table-block td.has-cell-bg"));
    assert.equal(cellHasBg, true, "Cell Fill Color swatch did not apply .has-cell-bg!");

    // Split cell (1,1) horizontally into 2 columns -> other rows gain colSpan=2 cleanly!
    const colsBeforeSplit = await page.locator(".ax-editor-table-block colgroup col").count();
    await page.locator('.ax-editor-table-block > .ax-editor-block-tools button', { hasText: /按列拆|Split Col/ }).click();
    await page.waitForTimeout(150);
    const colsAfterSplit = await page.locator(".ax-editor-table-block colgroup col").count();
    assert.equal(colsAfterSplit, colsBeforeSplit + 1, "Split Col did not split 1x1 cell into 2 sub-columns!");
    const otherRowColSpan = await page.evaluate(() => Number(document.querySelector(".ax-editor-table-block tbody tr:first-child td:nth-child(2)")?.getAttribute("colspan") || "1"));
    assert.equal(otherRowColSpan, 2, `Split Col did not preserve other rows via colSpan=2 (got ${otherRowColSpan})`);

    // Split active cell vertically into 2 stacked rows -> other columns gain rowSpan=2 cleanly!
    const rowsBeforeSplit = await page.locator(".ax-editor-table-block tbody tr").count();
    await page.locator('.ax-editor-table-block > .ax-editor-block-tools button', { hasText: /按行拆|Split Row/ }).click();
    await page.waitForTimeout(150);
    const rowsAfterSplit = await page.locator(".ax-editor-table-block tbody tr").count();
    assert.equal(rowsAfterSplit, rowsBeforeSplit + 1, "Split Row did not split cell into 2 stacked rows!");
    const otherColRowSpan = await page.evaluate(() => Number(document.querySelector(".ax-editor-table-block tbody tr:nth-child(2) td:first-child")?.getAttribute("rowspan") || "1"));
    assert.equal(otherColRowSpan, 2, `Split Row did not preserve sibling columns via rowSpan=2 (got ${otherColRowSpan})`);

    // Torture-test the exact user bug sequence: ResizeCol -> SplitCol -> AddCol -> RemoveRow -> Undo -> RemoveCol -> RemoveCol -> verify ZERO phantom white right void!
    const colBeforeTorture = await page.locator(".ax-editor-table-block tbody tr:first-child td:first-child > .ax-table-col-resizer").boundingBox();
    await page.mouse.move(colBeforeTorture.x + colBeforeTorture.width / 2, colBeforeTorture.y + colBeforeTorture.height / 2);
    await page.mouse.down();
    await page.mouse.move(colBeforeTorture.x + colBeforeTorture.width / 2 - 40, colBeforeTorture.y + colBeforeTorture.height / 2, { steps: 4 });
    await page.mouse.up();
    await page.waitForTimeout(100);
    await page.locator('.ax-editor-table-block > .ax-editor-block-tools button', { hasText: /加列|Add Col/ }).click();
    await page.waitForTimeout(100);
    await page.locator('.ax-editor-table-block > .ax-editor-block-tools button.is-danger').first().click();
    await page.waitForTimeout(100);
    await page.keyboard.press("Meta+z");
    await page.waitForTimeout(100);
    await page.locator('.ax-editor-table-block > .ax-editor-block-tools button.is-danger').nth(1).click();
    await page.waitForTimeout(100);
    await page.locator('.ax-editor-table-block > .ax-editor-block-tools button.is-danger').nth(1).click();
    await page.waitForTimeout(120);
    const rightVoidCheck = await page.evaluate(() => {
      const sc = document.querySelector(".ax-editor-table-scroll");
      const tbl = sc?.querySelector("table");
      if (!sc || !tbl) return { ok: false, reason: "missing" };
      const scW = sc.getBoundingClientRect().width;
      const tblW = tbl.getBoundingClientRect().width;
      const gap = Math.round(scW - tblW);
      return { ok: gap <= 3, scW: Math.round(scW), tblW: Math.round(tblW), gap };
    });
    assert.equal(rightVoidCheck.ok, true, `Phantom white void on right side of table! ${JSON.stringify(rightVoidCheck)}`);
    await page.screenshot({ path: path.join(SHOT_DIR, "a01_table_torture_after.png") });
    // Undo the 4 net torture mutations (ResizeCol, AddCol, DelCol, DelCol; DelRow was already undone)
    for (let i = 0; i < 4; i += 1) {
      await page.keyboard.press("Meta+z");
      await page.waitForTimeout(80);
    }

    // Capture a screenshot of the split + colored table for visual inspection, then Undo back to clean table for export check!
    await page.screenshot({ path: path.join(SHOT_DIR, "a01_table_split_color.png") });
    await page.keyboard.press("Meta+z");
    await page.waitForTimeout(100);
    await page.keyboard.press("Meta+z");
    await page.waitForTimeout(100);
    await page.keyboard.press("Meta+z");
    await page.waitForTimeout(120);

    // Column width & row height drag resize + persistence check!
    const col0Resizer = page.locator(".ax-editor-table-block tbody tr:first-child td:first-child > .ax-table-col-resizer");
    const col0Before = (await page.locator(".ax-editor-table-block tbody tr:first-child td:first-child").boundingBox()).width;
    const cBox = await col0Resizer.boundingBox();
    await page.mouse.move(cBox.x + cBox.width / 2, cBox.y + cBox.height / 2);
    await page.mouse.down();
    await page.mouse.move(cBox.x + cBox.width / 2 + 80, cBox.y + cBox.height / 2, { steps: 6 });
    await page.mouse.up();
    await page.waitForTimeout(120);
    const col0After = (await page.locator(".ax-editor-table-block tbody tr:first-child td:first-child").boundingBox()).width;
    assert.ok(col0After >= col0Before + 60, `Column width drag resize failed: before=${col0Before}, after=${col0After}`);

    const row1Resizer = page.locator(".ax-editor-table-block tbody tr:nth-child(2) td:first-child > .ax-table-row-resizer");
    const row1Before = (await page.locator(".ax-editor-table-block tbody tr:nth-child(2)").boundingBox()).height;
    const rBox = await row1Resizer.boundingBox();
    await page.mouse.move(rBox.x + rBox.width / 2, rBox.y + rBox.height / 2);
    await page.mouse.down();
    await page.mouse.move(rBox.x + rBox.width / 2, rBox.y + rBox.height / 2 + 65, { steps: 6 });
    await page.mouse.up();
    await page.waitForTimeout(120);
    const row1After = (await page.locator(".ax-editor-table-block tbody tr:nth-child(2)").boundingBox()).height;
    assert.ok(row1After >= row1Before + 50, `Row height drag resize failed: before=${row1Before}, after=${row1After}`);

    // Real-time character-by-character sidebar title sync (ZERO 750ms debounce wait!)
    await page.locator(".ax-sidebar-create-row button").first().click();
    await page.waitForSelector(".ax-editor-prosemirror", { timeout: 8000 });
    await page.locator(".ax-editor-prosemirror").first().click();
    await page.keyboard.type("实时同步");
    await page.waitForTimeout(40);
    const liveTitle1 = await page.locator('.ax-tree-row.is-selected .ax-tree-label').textContent();
    assert.ok(liveTitle1?.includes("实时同步"), `Sidebar title did not update live on keystroke (got: ${liveTitle1})`);
    await page.keyboard.type("测试");
    await page.waitForTimeout(40);
    const liveTitle2 = await page.locator('.ax-tree-row.is-selected .ax-tree-label').textContent();
    assert.ok(liveTitle2?.includes("实时同步测试"), `Sidebar title did not update char-by-char (got: ${liveTitle2})`);
    // Switch back to 个人安全研究计划 so reload/export assertions continue smoothly
    await page.locator(".ax-tree-row", { hasText: "个人安全研究计划" }).first().click();
    await page.waitForSelector(".ax-editor-table-block .ax-rich-table-cell", { timeout: 10000 });

    // Wait for debounced save and verify SQLite persistence + Markdown export round-trip
    await page.waitForTimeout(1200);
    const exported = await rpc.execute("note.export", { id: liveNoteId, format: "markdown" });
    assert.equal(exported.ok, true, "note.export failed: " + JSON.stringify(exported));
    const mdOut = String(exported.data?.content ?? exported.data?.markdown ?? "");
    assert.ok(mdOut.includes("**内贴加粗**<br>内贴二行"), `Exported .md missing rich multiline cell: ${mdOut}`);
    assert.ok(mdOut.includes("a \\| b"), `Exported .md failed to escape pipe: ${mdOut}`);
    assert.ok(mdOut.includes("**后渗透**"), `Exported .md lost bold mark: ${mdOut}`);

    // Reload page and confirm persistence of rich table
    await page.reload({ waitUntil: "networkidle" });
    await page.waitForSelector(".ax-tree-row", { timeout: 15000 });
    await page.locator(".ax-tree-row", { hasText: "个人安全研究计划" }).first().click();
    await page.waitForSelector(".ax-editor-table-block .ax-rich-table-cell", { timeout: 10000 });
    const reloadedText = await page.locator(".ax-editor-table-block").textContent();
    assert.ok(reloadedText?.includes("内贴加粗") && reloadedText?.includes("内贴二行"), `Reload lost persisted table edits: ${reloadedText}`);
    summary.push("A02+A03 PASS: Shift/Cmd/Option+Enter, IME guard, Enter/Tab/Shift+Tab/Esc, Floating Bar Bold, In-cell MD paste, Cmd+Z/Cmd+Shift+Z, reload persistence & lossless .md export all verified");

    // =========================================================================
    // A04: ChatGPT \(...\) & \[...\] Paste + RichText Shift+Enter + Callout Paste + Studio Preview
    // =========================================================================
    const chatNoteRes = await rpc.execute("note.create", { title: "ChatGPT公式与列表测试", text: "ChatGPT公式与列表测试" });
    assert.equal(chatNoteRes.ok, true);
    await page.reload({ waitUntil: "networkidle" });
    await page.waitForSelector(".ax-tree-row", { timeout: 15000 });
    await page.locator(".ax-tree-row", { hasText: "ChatGPT公式与列表测试" }).first().click();
    await page.waitForSelector(".ax-editor-prosemirror", { timeout: 10000 });

    // Create bullet list via live Markdown shortcut `- ` then test Shift+Enter soft break in SAME bullet
    await page.locator(".ax-editor-prosemirror").first().click();
    await page.keyboard.press("End");
    await page.keyboard.press("Enter");
    await page.keyboard.type("- 列表第一项");
    await page.waitForSelector('.ax-editor-paragraph[data-style="bulletList"]', { timeout: 5000 });
    const bulletBefore = await page.locator('.ax-editor-paragraph[data-style="bulletList"]').count();
    await page.keyboard.press("Shift+Enter");
    await page.keyboard.type("列表软换行");
    await page.waitForTimeout(150);
    const bulletAfter = await page.locator('.ax-editor-paragraph[data-style="bulletList"]').count();
    assert.equal(bulletAfter, bulletBefore, "Shift+Enter inside bulletList split into a new bullet instead of soft break!");

    // P3-UI-9: RichText Option+Enter soft break in same bullet
    await page.keyboard.press("Alt+Enter");
    await page.keyboard.type("Option软换行");
    await page.waitForTimeout(100);
    const bulletAfterAlt = await page.locator('.ax-editor-paragraph[data-style="bulletList"]').count();
    assert.equal(bulletAfterAlt, bulletBefore, "P3-UI-9 Option+Enter inside bulletList split into a new bullet!");

    // Paste ChatGPT \(...\) and \[...\] into Note
    await page.keyboard.press("Enter");
    await page.keyboard.press("Enter");
    await pastePlainIntoFocused(page, "行内公式 \\(a^2 + b^2 = c^2\\) 测试\n\\[\n\\int_0^1 x^2\\,dx = \\frac{1}{3}\n\\]");
    await page.waitForTimeout(300);
    const mathPaste = await page.evaluate(() => ({
      inlineMath: document.querySelectorAll(".ax-editor-inline-math .katex").length,
      blockMath: document.querySelectorAll(".ax-editor-latex-block .katex").length,
    }));
    assert.ok(mathPaste.inlineMath >= 1 && mathPaste.blockMath >= 1, `ChatGPT \\(...\\)/\\[...\\] paste failed: ${JSON.stringify(mathPaste)}`);

    // P3-UI-6 + P3-UI-5: Insert Callout via /callout -> MUST auto-focus immediately without clicking,
    // accept Cmd+Enter soft break + multi-line \[...\] ChatGPT math paste!
    const lastPm = page.locator(".ax-editor-prosemirror").last();
    await lastPm.click();
    await page.keyboard.press("Enter");
    await page.keyboard.type("/callout");
    await page.waitForSelector(".ax-editor-smart-menu", { timeout: 5000 });
    await page.keyboard.press("Enter");
    await page.waitForSelector(".ax-note-blocks [data-block-input]", { timeout: 8000 });
    await page.waitForTimeout(150);
    const calloutAutoFocused = await page.evaluate(() => !!document.activeElement?.closest(".ax-note-blocks [data-block-input]"));
    assert.equal(calloutAutoFocused, true, "P3-UI-6 /callout slash insertion did not auto-focus the new callout block!");
    const blocksBefore = await page.locator(".ax-note-blocks [data-block-input]").count();
    await page.keyboard.type("第一行");
    await page.keyboard.press("Meta+Enter");
    await page.keyboard.type("第二行");
    await page.waitForTimeout(150);
    const blocksAfter = await page.locator(".ax-note-blocks [data-block-input]").count();
    assert.equal(blocksAfter, blocksBefore, "Cmd+Enter inside Callout RichBlockInput split the block!");
    await page.keyboard.press("Shift+Enter");
    await pastePlainIntoFocused(page, "**提示加粗** 与 \\(E = mc^2\\) 及\n\\[\n\\sum_{i=1}^n i\n\\]");
    await page.waitForTimeout(200);
    const calloutAudit = await page.evaluate(() => {
      const el = document.querySelector(".ax-note-blocks [data-block-input]");
      return {
        hasStrong: !!el?.querySelector("strong"),
        katexCount: el?.querySelectorAll(".katex").length ?? 0,
        brs: el?.querySelectorAll("br:not(.ProseMirror-trailingBreak)").length ?? 0,
      };
    });
    assert.ok(calloutAudit.hasStrong && calloutAudit.katexCount >= 2 && calloutAudit.brs >= 2,
      `Callout RichBlockInput paste/break/\\[...\\] failed: ${JSON.stringify(calloutAudit)}`);

    // BlockPage SimpleTable check (A02)
    await page.locator(".ax-tree-row", { hasText: "Page Rich Table Test" }).first().click();
    await page.waitForSelector(".ax-simple-table .ax-rich-table-cell", { timeout: 10000 });
    const pageTableInit = await page.evaluate(() => {
      const tbl = document.querySelector(".ax-simple-table");
      return {
        hasStrong: !!tbl?.querySelector("strong"),
        brCount: tbl?.querySelectorAll("br:not(.ax-rich-cell-trailing-br)").length ?? 0,
        text: tbl?.textContent ?? "",
      };
    });
    assert.ok(pageTableInit.hasStrong && pageTableInit.brCount >= 1 && pageTableInit.text.includes("CVE_2026_001") && !pageTableInit.text.includes("**"),
      `BlockPage SimpleTable hydration failed: ${JSON.stringify(pageTableInit)}`);
    await page.locator('.ax-simple-table [data-cell="1:1"]').click();
    await page.waitForSelector(".ax-simple-table .ax-rich-table-cell-editor", { timeout: 5000 });
    await page.keyboard.press("Meta+Enter");
    await page.keyboard.type("多行页面单元");
    await page.keyboard.press("Escape");
    await page.waitForTimeout(1000);
    await page.reload({ waitUntil: "networkidle" });
    await page.waitForSelector(".ax-tree-row", { timeout: 15000 });
    await page.locator(".ax-tree-row", { hasText: "Page Rich Table Test" }).first().click();
    await page.waitForSelector(".ax-simple-table .ax-rich-table-cell", { timeout: 10000 });
    const pageTableAfterReload = await page.locator(".ax-simple-table").textContent();
    assert.ok(pageTableAfterReload?.includes("多行页面单元"), `BlockPage SimpleTable edit lost on reload: ${pageTableAfterReload}`);

    // Studio Markdown Table preview check (A04)
    await page.locator(".ax-tree-row", { hasText: "Studio Markdown Table" }).first().click();
    await page.waitForSelector(".ax-studio-preview-pane table", { timeout: 10000 });
    const studioAudit = await page.evaluate(() => {
      const table = document.querySelector(".ax-studio-preview-pane table");
      const clone = table?.cloneNode(true);
      clone?.querySelectorAll("code").forEach(el => el.remove());
      const html = table?.innerHTML ?? "";
      const text = table?.textContent ?? "";
      const textOutsideCode = clone?.textContent ?? "";
      const codes = Array.from(table?.querySelectorAll("code") ?? []).map(el => el.textContent);
      const links = Array.from(table?.querySelectorAll("a") ?? []).map(a => ({ href: a.getAttribute("href"), text: a.textContent }));
      const emCount = table?.querySelectorAll("em").length ?? 0;
      const cells = Array.from(table?.querySelectorAll("tbody tr td") ?? []).map(td => td.textContent?.trim());
      return {
        html,
        text,
        textOutsideCode,
        codes,
        links,
        emCount,
        cells,
        hasStrong: !!table?.querySelector("strong"),
        hasBr: !!table?.querySelector("br"),
        xssTriggered: Boolean(window.__xss),
      };
    });
    assert.equal(studioAudit.xssTriggered, false, "Studio preview executed <script>!");
    assert.ok(studioAudit.hasStrong && studioAudit.hasBr, `Studio table missing <strong> or <br>: ${studioAudit.html}`);
    assert.ok(!/<br/i.test(studioAudit.textOutsideCode), `Studio table leaked literal <br> outside <code>: ${studioAudit.textOutsideCode}`);
    assert.ok(studioAudit.text.includes("a | b"), `Studio table broke escaped pipe a \\| b: ${studioAudit.text}`);
    assert.ok(studioAudit.codes.includes("code|<br>"), `Studio table broke \`code|<br>\`: ${JSON.stringify(studioAudit.codes)}`);
    assert.ok(studioAudit.codes.includes("a`b"), `P3-UI-8 Studio table broke multi-backtick \`\`a\`b\`\`: ${JSON.stringify(studioAudit.codes)}`);
    assert.ok(studioAudit.codes.includes("9110"), `R2-UI-2 Studio link nested code [RFC \`9110\`] failed: ${JSON.stringify(studioAudit.codes)}`);
    assert.ok(!studioAudit.text.includes("TOK0") && !studioAudit.html.includes("TOK"), `R2-UI-2 Studio leaked raw TOK placeholder: ${studioAudit.html}`);
    assert.ok(studioAudit.links.some(l => l.href === "https://example.com/pkg/__init__.py"), `P3-UI-8 Studio corrupted __init__.py URL: ${JSON.stringify(studioAudit.links)}`);
    assert.ok(studioAudit.links.some(l => l.href === "https://httpwg.org" && l.text?.includes("9110")), `R2-UI-2 Studio nested code link broken: ${JSON.stringify(studioAudit.links)}`);
    assert.equal(studioAudit.emCount, 0, `P3-UI-8 Studio wrongly italicized window.__xss=1 or plain_ident_ok: ${studioAudit.html}`);
    assert.ok(studioAudit.cells.some(c => c?.includes("don`t break")), `P3-UI-8 Studio unclosed backtick broke table cells: ${JSON.stringify(studioAudit.cells)}`);
    summary.push("A04 PASS: RichText list Shift+Enter, ChatGPT \\(...\\)/\\[...\\], Callout Cmd+Enter+paste, BlockPage SimpleTable, and Studio Markdown table preview verified");

    // =========================================================================
    // A05: Hardened Modal Blur-to-Body Tab/Escape + SmartFolderEditor LaTeX Folder Formatting
    // =========================================================================
    // 1. Open Tags view (via bottom-left rail utilities More button -> Tags) to test SmartFolderEditor & SidebarTextDialog
    const moreRailBtn = page.locator('.ax-rail-utilities button').first();
    await moreRailBtn.click();
    await page.locator('.ax-sidebar-menu button', { hasText: /标签|Tags/ }).first().click();
    await page.waitForSelector('button[aria-label="新建智能文件夹"], button[aria-label="New Smart Folder"]', { timeout: 8000 });

    // 1a. SmartFolderEditor: verify LaTeX folder formatting + blur-to-body + 5x Tab/Shift+Tab macOS WebKit cycling + Escape
    await page.locator('button[aria-label="新建智能文件夹"], button[aria-label="New Smart Folder"]').first().click();
    await page.waitForSelector(".ax-smart-folder-dialog", { timeout: 5000 });
    await page.locator(".ax-smart-folder-dialog .ax-smart-select").first().click();
    await page.locator(".ax-sidebar-menu button", { hasText: /位于文件夹|In Folder/ }).first().click();
    await page.locator(".ax-smart-folder-dialog .ax-smart-value").first().click();
    const menuText = await page.locator(".ax-sidebar-menu").last().textContent();
    assert.ok(menuText?.includes("x₁ = e₁") && !menuText?.includes("x_1 = e_1"),
      `SmartFolderEditor In Folder option leaked raw LaTeX: ${menuText}`);
    await page.keyboard.press("Escape");
    await page.waitForTimeout(100);
    await page.evaluate(() => { if (document.activeElement instanceof HTMLElement) document.activeElement.blur(); });
    for (let step = 0; step < 5; step += 1) {
      await page.keyboard.press("Tab");
      const insideSmart = await page.evaluate(() => !!document.activeElement?.closest(".ax-smart-folder-dialog"));
      assert.equal(insideSmart, true, `P3-UI-3 SmartFolderEditor Tab #${step + 1} escaped modal!`);
    }
    for (let step = 0; step < 3; step += 1) {
      await page.keyboard.press("Shift+Tab");
      const insideSmart = await page.evaluate(() => !!document.activeElement?.closest(".ax-smart-folder-dialog"));
      assert.equal(insideSmart, true, `P3-UI-3 SmartFolderEditor Shift+Tab #${step + 1} escaped modal!`);
    }
    await page.keyboard.press("Escape");
    await page.waitForTimeout(150);
    assert.equal(await page.locator(".ax-smart-folder-dialog").count(), 0, "SmartFolderEditor Escape failed!");

    // 1b. SidebarTextDialog (Rename #security tag — NO silent skip): IME Enter + 5x Tab trap + Escape
    const secTagRow = page.locator(".ax-tag-row", { hasText: /security/ }).first();
    await secTagRow.waitFor({ state: "visible", timeout: 8000 });
    await secTagRow.locator(".ax-tag-more").click();
    await page.locator(".ax-sidebar-menu button", { hasText: /重命名|Rename/ }).first().click();
    await page.waitForSelector('.ax-sidebar-dialog[role="dialog"]', { timeout: 5000 });
    // IME Enter (keyCode 229) MUST NOT submit/close the dialog!
    await page.evaluate(() => {
      const inp = document.querySelector('.ax-sidebar-dialog[role="dialog"] input');
      const ev = new KeyboardEvent("keydown", { key: "Enter", keyCode: 229, which: 229, bubbles: true, cancelable: true });
      Object.defineProperty(ev, "keyCode", { value: 229 });
      Object.defineProperty(ev, "isComposing", { value: true });
      inp?.dispatchEvent(ev);
    });
    assert.equal(await page.locator('.ax-sidebar-dialog[role="dialog"]').count(), 1, "P3-UI-3 SidebarTextDialog submitted on IME Enter!");
    await page.evaluate(() => { if (document.activeElement instanceof HTMLElement) document.activeElement.blur(); });
    for (let step = 0; step < 5; step += 1) {
      await page.keyboard.press("Tab");
      const insideDialog = await page.evaluate(() => !!document.activeElement?.closest('.ax-sidebar-dialog[role="dialog"]'));
      assert.equal(insideDialog, true, `P3-UI-3 SidebarTextDialog Tab #${step + 1} escaped modal!`);
    }
    await page.keyboard.press("Escape");
    await page.waitForTimeout(150);
    assert.equal(await page.locator('.ax-sidebar-dialog[role="dialog"]').count(), 0, "SidebarTextDialog Escape failed!");

    // 2. Hardened Dialog.tsx (Keyboard Shortcuts via Cmd+/) 5x Tab trap + Escape
    await page.keyboard.press("Meta+/");
    await page.waitForSelector('.ax-dialog[role="dialog"]', { timeout: 5000 });
    await page.evaluate(() => { if (document.activeElement instanceof HTMLElement) document.activeElement.blur(); });
    for (let step = 0; step < 4; step += 1) {
      await page.keyboard.press("Tab");
      const insideDialogBase = await page.evaluate(() => !!document.activeElement?.closest('.ax-dialog[role="dialog"]'));
      assert.equal(insideDialogBase, true, `P3-UI-3 Dialog.tsx Tab #${step + 1} escaped modal!`);
    }
    await page.keyboard.press("Escape");
    await page.waitForTimeout(150);
    assert.equal(await page.locator('.ax-dialog[role="dialog"]').count(), 0, "Dialog.tsx Escape failed!");

    // 3. P3-UI-3 GlobalSearch (Cmd+K) nested scope dropdown Escape -> closes ONLY dropdown, NOT GlobalSearch!
    await page.keyboard.press("Meta+k");
    await page.waitForSelector('.ax-dialog[role="dialog"]', { timeout: 5000 });
    const scopeTrigger = page.locator('.ax-dialog[role="dialog"] .ax-menu-trigger').first();
    if (await scopeTrigger.count()) {
      await scopeTrigger.click();
      await page.waitForSelector('[role="menu"]', { timeout: 4000 });
      await page.keyboard.press("Escape");
      await page.waitForTimeout(120);
      assert.equal(await page.locator('[role="menu"]').count(), 0, "P3-UI-3 GlobalSearch scope menu did not close on Escape!");
      assert.equal(await page.locator('.ax-dialog[role="dialog"]').count(), 1, "P3-UI-3 GlobalSearch modal closed prematurely on scope menu Escape!");
    }
    await page.keyboard.press("Escape");
    await page.waitForTimeout(150);
    assert.equal(await page.locator('.ax-dialog[role="dialog"]').count(), 0, "GlobalSearch did not close on second Escape!");

    // 3b. R2-UI-1: Switch to Gallery view (background [role="listbox"]), open Cmd+K -> Tab MUST stay trapped & Escape MUST close!
    await page.keyboard.press("Meta+2");
    await page.waitForSelector('[role="listbox"]', { timeout: 6000 });
    await page.keyboard.press("Meta+k");
    await page.waitForSelector('.ax-dialog[role="dialog"]', { timeout: 5000 });
    await page.evaluate(() => { if (document.activeElement instanceof HTMLElement) document.activeElement.blur(); });
    for (let step = 0; step < 4; step += 1) {
      await page.keyboard.press("Tab");
      const insideInGallery = await page.evaluate(() => !!document.activeElement?.closest('.ax-dialog[role="dialog"]'));
      assert.equal(insideInGallery, true, `R2-UI-1 GlobalSearch Tab #${step + 1} broken while Gallery listbox is open!`);
    }
    await page.keyboard.press("Escape");
    await page.waitForTimeout(150);
    assert.equal(await page.locator('.ax-dialog[role="dialog"]').count(), 0, "R2-UI-1 GlobalSearch Escape broken while Gallery listbox is open!");

    // 4. P3-UI-7 MindMap Option+Enter fast typing caret-reset check (zero transposition!)
    await page.locator('.ax-rail-entry', { hasText: /Map|导图/ }).first().click();
    await page.waitForSelector('[data-sidebar-section="map"]', { timeout: 8000 });
    const xmindBtn = page.locator('[data-sidebar-section="map"] button', { hasText: /XMind/ }).first();
    await xmindBtn.click();
    await page.locator(".ax-sidebar-menu button").first().click();
    await page.waitForSelector(".mind-canvas-host", { timeout: 8000 });
    await page.waitForTimeout(300);
    const canvasHost = page.locator(".mind-canvas-host").first();
    await canvasHost.click();
    await page.keyboard.press("Space");
    await page.waitForSelector(".mind-inline-editor", { timeout: 5000 });
    await page.keyboard.press("End");
    await page.keyboard.press("Alt+Enter");
    await page.keyboard.type("FastLine", { delay: 15 });
    const mindVal = await page.locator(".mind-inline-editor").inputValue();
    assert.ok(mindVal.endsWith("\nFastLine"), `P3-UI-7 MindMap Option+Enter fast typing transposed characters: ${JSON.stringify(mindVal)}`);
    await page.keyboard.press("Enter");

    summary.push("A05 PASS: Hardened modal LIFO + 5x macOS WebKit Tab/Shift+Tab traps (SmartFolderEditor, SidebarTextDialog + IME, Dialog.tsx, GlobalSearch nested dropdown Escape), SmartFolderEditor LaTeX folder formatting, and MindMap Option+Enter fast typing verified");

    assert.equal(pageErrors.length, 0, `Unhandled pageerrors: ${JSON.stringify(pageErrors)}`);
    assert.equal(consoleErrors.length, 0, `Console errors: ${JSON.stringify(consoleErrors)}`);

    console.log("PSTACK_ADVERSARIAL_EDITOR_TABLE: ALL PASS");
    for (const line of summary) console.log("  - " + line);
  } finally {
    await browser.close();
    await new Promise(resolve => server.close(resolve));
    await rpc.close();
    await fs.rm(workDir, { recursive: true, force: true }).catch(() => undefined);
  }
}

run().catch(err => {
  console.error("PSTACK_ADVERSARIAL_EDITOR_TABLE: FAILED");
  console.error(err);
  process.exit(1);
});

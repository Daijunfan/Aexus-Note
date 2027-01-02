import { cloneBlock } from "../workspace/blockTreeModel";
import type { PageBlock } from "../workspace/domain";
import { displayRunText } from "./codec";
import { array, changeSegment, inlineLinkHref, isRecord, makeRichText, newId, readSegment, record, text } from "./model";
import { cloneRichRowsWithFreshIds, hydrateTableCell, richRunsToHtml, runsToPlainText } from "./tableModel";
import type { AttachmentReference, NoteEditorProps } from "./types";

export const NOTE_SEGMENTS_CLIPBOARD_TYPE = "application/x-aexus-note-segments";

export interface EmbeddedAttachmentData {
  name: string;
  mimeType: string;
  dataUrl: string;
}

export interface CopiedNoteBundle {
  version: 1;
  bundleId: string;
  segments: unknown[];
  attachments: Record<string, EmbeddedAttachmentData>;
  plainText: string;
}

const BUNDLE_MARKER_RE = /<!--\s*aexus-note-bundle:([A-Z0-9-]+)\s*-->/i;
const inMemoryBundles = new Map<string, CopiedNoteBundle>();
const MAX_IN_MEMORY_BUNDLES = 6;

function escapeHtml(value: string): string {
  return value
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");
}

function cloneParagraphsWithFreshIds(paragraphs: unknown[]): unknown[] {
  return paragraphs.map(value => {
    if (!isRecord(value)) return value;
    return {
      ...value,
      id: newId(),
      runs: array(value.runs).map(run => {
        if (!isRecord(run)) return run;
        const copy: Record<string, unknown> = { ...run, id: newId() };
        delete copy.mathResult;
        return copy;
      }),
    };
  });
}

export function cloneSegmentWithFreshIds(segment: unknown): unknown {
  const decoded = readSegment(segment);
  const clonedData: Record<string, unknown> = { ...decoded.data, id: newId() };
  if (decoded.kind === "richText") {
    clonedData.paragraphs = cloneParagraphsWithFreshIds(array(decoded.data.paragraphs));
  } else if (decoded.kind === "table" && isRecord(decoded.data.data)) {
    const table = decoded.data.data;
    const clonedRichRows = cloneRichRowsWithFreshIds(table.richRows);
    clonedData.data = {
      ...table,
      rows: array(table.rows).map(row => (Array.isArray(row) ? [...row] : row)),
      ...(clonedRichRows ? { richRows: clonedRichRows } : {}),
    };
  }
  if (Array.isArray(decoded.data.blocks)) clonedData.blocks = (decoded.data.blocks as PageBlock[]).map(cloneBlock);
  return changeSegment(segment, clonedData);
}

const MAX_PRELOAD_FILE_BYTES = 4 * 1024 * 1024;
const MAX_PRELOAD_TOTAL_BYTES = 16 * 1024 * 1024;

function dataUrlByteLength(dataUrl: string): number {
  const comma = dataUrl.indexOf(",");
  if (comma < 0) return dataUrl.length;
  return Math.ceil(((dataUrl.length - comma - 1) * 3) / 4);
}

async function urlToDataUrl(url: string, mimeType?: string): Promise<string | null> {
  if (!url) return null;
  if (url.startsWith("data:")) {
    return dataUrlByteLength(url) <= MAX_PRELOAD_FILE_BYTES ? url : null;
  }
  try {
    const response = await fetch(url);
    if (!response.ok) return null;
    const blob = await response.blob();
    if (blob.size > MAX_PRELOAD_FILE_BYTES) return null;
    const typed = mimeType && !blob.type ? new Blob([blob], { type: mimeType }) : blob;
    return await new Promise<string | null>(resolve => {
      const reader = new FileReader();
      reader.onload = () => resolve(typeof reader.result === "string" ? reader.result : null);
      reader.onerror = () => resolve(null);
      reader.readAsDataURL(typed);
    });
  } catch {
    return null;
  }
}

export async function preloadAttachmentsForSegments(
  segments: readonly unknown[],
  resolveAttachment?: NoteEditorProps["resolveAttachment"],
  existingCache?: Map<string, EmbeddedAttachmentData>,
  failedIds?: Set<string>,
): Promise<Map<string, EmbeddedAttachmentData>> {
  const base = existingCache ?? new Map<string, EmbeddedAttachmentData>();
  if (!resolveAttachment) return base;
  const ids = new Set<string>();
  for (const seg of segments) {
    const { kind, data } = readSegment(seg);
    if (kind === "attachment" || kind === "audio") {
      const id = text(data.attachmentId);
      if (id && !base.has(id) && !failedIds?.has(id)) ids.add(id);
    }
  }
  if (!ids.size) return base;
  const map = new Map<string, EmbeddedAttachmentData>(base);
  let totalBytes = 0;
  for (const entry of map.values()) totalBytes += dataUrlByteLength(entry.dataUrl);
  await Promise.all(Array.from(ids).map(async id => {
    if (totalBytes >= MAX_PRELOAD_TOTAL_BYTES) {
      failedIds?.add(id);
      return;
    }
    try {
      const resolved: AttachmentReference | null = await resolveAttachment(id);
      if (!resolved?.url) {
        failedIds?.add(id);
        return;
      }
      const dataUrl = await urlToDataUrl(resolved.url, resolved.mimeType);
      if (!dataUrl) {
        failedIds?.add(id);
        return;
      }
      const bytes = dataUrlByteLength(dataUrl);
      if (totalBytes + bytes > MAX_PRELOAD_TOTAL_BYTES) {
        failedIds?.add(id);
        return;
      }
      totalBytes += bytes;
      map.set(id, {
        name: resolved.name || "attachment",
        mimeType: resolved.mimeType || "application/octet-stream",
        dataUrl,
      });
    } catch {
      failedIds?.add(id);
    }
  }));
  return map;
}

export function collectDomImageAttachments(
  host: HTMLElement | null,
  segments: readonly unknown[],
  cache: Map<string, EmbeddedAttachmentData>,
): Record<string, EmbeddedAttachmentData> {
  const result: Record<string, EmbeddedAttachmentData> = {};
  for (const seg of segments) {
    const { kind, data } = readSegment(seg);
    if (kind !== "attachment" && kind !== "audio") continue;
    const id = text(data.attachmentId);
    if (!id) continue;
    const cached = cache.get(id);
    if (cached) {
      result[id] = cached;
      continue;
    }
    if (!host) continue;
    const segId = text(data.id);
    const block = segId
      ? host.querySelector<HTMLElement>(`.ax-editor-block-segment[data-segment-id="${CSS.escape(segId)}"]`)
      : null;
    const img = block?.querySelector<HTMLImageElement>("img");
    if (img?.src && img.src.startsWith("data:")) {
      const semi = img.src.indexOf(";");
      const mime = semi > 5 ? img.src.slice(5, semi) : "image/png";
      result[id] = {
        name: img.alt || "image.png",
        mimeType: mime,
        dataUrl: img.src,
      };
    }
  }
  return result;
}

export function paragraphToHtml(paragraph: unknown): string {
  const p = record(paragraph);
  const style = text(p.style, "body");
  const runsHtml = array(p.runs).map(runVal => {
    const r = record(runVal);
    const expr = text(r.latexExpression);
    let out = expr ? escapeHtml("$" + expr + "$") : escapeHtml(displayRunText(r));
    if (!out) return "";
    if (r.isInlineCode) out = `<code>${out}</code>`;
    if (r.isBold) out = `<strong>${out}</strong>`;
    if (r.isItalic) out = `<em>${out}</em>`;
    if (r.isUnderline) out = `<u>${out}</u>`;
    if (r.isStrikethrough) out = `<s>${out}</s>`;
    const colorHex = text(r.textColorHex);
    const highlightHex = text(r.highlightHex);
    if (colorHex || highlightHex) {
      const css = [
        colorHex ? `color:${escapeHtml(colorHex)}` : "",
        highlightHex ? `background-color:${escapeHtml(highlightHex)}` : "",
      ].filter(Boolean).join(";");
      out = `<span style="${css}">${out}</span>`;
    }
    if (isRecord(r.visualLink)) out = '<span data-aexus-visual-link="' + escapeHtml(JSON.stringify(r.visualLink)) + '">' + out + '</span>';
    const href = inlineLinkHref(r.link);
    const kind = r.subpageKind === "notes" || r.subpageKind === "notion" ? ' data-subpage-kind="' + r.subpageKind + '"' : "";
    return href ? '<a href="' + escapeHtml(href) + '"' + kind + '>' + out + '</a>' : out;
  }).join("") || "<br>";
  if (style === "title") return `<h1>${runsHtml}</h1>`;
  if (style === "heading") return `<h2>${runsHtml}</h2>`;
  if (style === "subheading") return `<h3>${runsHtml}</h3>`;
  if (style === "blockQuote") return `<blockquote>${runsHtml}</blockquote>`;
  if (style === "monostyled") return `<pre><code>${runsHtml}</code></pre>`;
  if (style === "bulletList" || style === "dashedList") return `<ul><li>${runsHtml}</li></ul>`;
  if (style === "numberedList") return `<ol><li>${runsHtml}</li></ol>`;
  if (style === "checklist") return `<p>${p.isChecked ? "[x] " : "[ ] "}${runsHtml}</p>`;
  return `<p>${runsHtml}</p>`;
}

export function serializeNoteSegmentsForClipboard(
  segments: readonly unknown[],
  attachments: Record<string, EmbeddedAttachmentData>,
): { bundle: CopiedNoteBundle; json: string; html: string; plain: string } {
  const plainParts: string[] = [];
  const htmlParts: string[] = [];
  const bundleId = newId();

  for (const seg of segments) {
    const { kind, data } = readSegment(seg);
    if (kind === "richText") {
      const paragraphs = array(data.paragraphs);
      const lines = paragraphs.map(p => array(record(p).runs).map(run => displayRunText(record(run))).join(""));
      plainParts.push(lines.join("\n"));
      for (const p of paragraphs) htmlParts.push(paragraphToHtml(p));
    } else if (kind === "attachment") {
      const id = text(data.attachmentId);
      const info = attachments[id];
      const name = info?.name || "Image";
      const width = typeof data.displayWidth === "number" && Number.isFinite(data.displayWidth)
        ? Math.round(data.displayWidth)
        : undefined;
      if (info?.dataUrl && info.mimeType.startsWith("image/")) {
        htmlParts.push(`<p><img src="${info.dataUrl}" alt="${escapeHtml(name)}"${width ? ` width="${width}"` : ""} /></p>`);
        plainParts.push(`[${name}]`);
      } else {
        htmlParts.push(`<p>[${escapeHtml(name)}]</p>`);
        plainParts.push(`[${name}]`);
      }
    } else if (kind === "table") {
      const table = record(data.data);
      const rows = array(table.rows);
      const richRows = Array.isArray(table.richRows) ? table.richRows : null;
      const rowCount = Math.max(rows.length, richRows ? richRows.length : 0);
      const plainLines: string[] = [];
      const htmlRows: string[] = [];
      for (let r = 0; r < rowCount; r += 1) {
        const srcRow = Array.isArray(rows[r]) ? rows[r] as unknown[] : [];
        const srcRich = richRows && Array.isArray(richRows[r]) ? richRows[r] as unknown[] : null;
        const colCount = Math.max(srcRow.length, srcRich ? srcRich.length : 0);
        const cellsPlain: string[] = [];
        const cellsHtml: string[] = [];
        for (let c = 0; c < colCount; c += 1) {
          const runs = hydrateTableCell(text(srcRow[c]), srcRich && c < srcRich.length ? srcRich[c] : undefined);
          cellsPlain.push(runsToPlainText(runs).replace(/\n/g, " "));
          cellsHtml.push(`<td>${richRunsToHtml(runs)}</td>`);
        }
        plainLines.push(cellsPlain.join("\t"));
        htmlRows.push(`<tr>${cellsHtml.join("")}</tr>`);
      }
      const tablePlain = plainLines.join("\n");
      if (tablePlain) plainParts.push(tablePlain);
      htmlParts.push(`<table><tbody>${htmlRows.join("")}</tbody></table>`);
    } else if (kind === "latex") {
      const expr = text(data.expression);
      if (expr) {
        plainParts.push(`$$${expr}$$`);
        htmlParts.push(`<p>$$${escapeHtml(expr)}$$</p>`);
      }
    } else if (kind === "divider") {
      plainParts.push("---");
      htmlParts.push("<hr>");
    } else if (kind === "bookmark") {
      const title = text(data.title);
      const url = text(data.url);
      if (url) {
        plainParts.push(title ? `${title} (${url})` : url);
        htmlParts.push(`<p><a href="${escapeHtml(url)}">${escapeHtml(title || url)}</a></p>`);
      }
    } else if (kind === "audio") {
      const transcript = text(data.transcript).trim();
      const label = transcript ? `[Audio] ${transcript}` : "[Audio]";
      plainParts.push(label);
      htmlParts.push(`<p>${escapeHtml(label)}</p>`);
    } else if (kind === "sketch") {
      plainParts.push("[Sketch]");
      htmlParts.push("<p>[Sketch]</p>");
    } else if (kind === "visualLink") {
      const targetKind = text(data.targetKind, "link");
      const targetId = text(data.targetId);
      const label = text(data.title) || targetKind;
      plainParts.push(label);
      htmlParts.push(`<p><span data-aexus-visual-link="${escapeHtml(JSON.stringify(data))}">${escapeHtml(label || targetId)}</span></p>`);
    } else if (kind === "noteBlocks" || kind === "toggle" || kind === "callout" || kind === "columns" || kind === "toc") {
      const collectBlockTexts = (blocks: unknown[]): string[] => {
        const out: string[] = [];
        for (const item of blocks) {
          const b = record(item);
          const content = text(b.text);
          if (content) out.push(content);
          if (Array.isArray(b.children)) out.push(...collectBlockTexts(b.children));
          if (Array.isArray(b.columns)) {
            for (const col of b.columns) {
              const c = record(col);
              if (Array.isArray(c.blocks)) out.push(...collectBlockTexts(c.blocks));
            }
          }
        }
        return out;
      };
      const blockLines = collectBlockTexts(array(data.blocks));
      if (blockLines.length) {
        plainParts.push(blockLines.join("\n"));
        htmlParts.push(...blockLines.map(line => `<p>${escapeHtml(line)}</p>`));
      }
    }
  }

  const plain = plainParts.join("\n");
  const bundle: CopiedNoteBundle = {
    version: 1,
    bundleId,
    segments: segments.map(seg => cloneSegmentWithFreshIds(seg)),
    attachments,
    plainText: plain,
  };
  inMemoryBundles.set(bundleId, bundle);
  while (inMemoryBundles.size > MAX_IN_MEMORY_BUNDLES) {
    const oldest = inMemoryBundles.keys().next().value;
    if (oldest) inMemoryBundles.delete(oldest);
    else break;
  }
  const html = `<!--aexus-note-bundle:${bundleId}-->${htmlParts.join("")}`;
  const json = JSON.stringify(bundle);
  return { bundle, json, html, plain };
}

export function clearInMemoryBundles(): void {
  inMemoryBundles.clear();
}

export function extractCopiedBundle(
  clipboard: DataTransfer,
  options?: { allowPlainFallback?: boolean },
): CopiedNoteBundle | null {
  const raw = clipboard.getData(NOTE_SEGMENTS_CLIPBOARD_TYPE);
  if (raw) {
    try {
      const parsed = JSON.parse(raw) as Partial<CopiedNoteBundle>;
      if (parsed && parsed.version === 1 && Array.isArray(parsed.segments) && parsed.segments.length > 0) {
        return {
          version: 1,
          bundleId: typeof parsed.bundleId === "string" ? parsed.bundleId : newId(),
          segments: parsed.segments,
          attachments: isRecord(parsed.attachments) ? parsed.attachments as Record<string, EmbeddedAttachmentData> : {},
          plainText: typeof parsed.plainText === "string" ? parsed.plainText : "",
        };
      }
    } catch { /* fall through */ }
  }
  const html = clipboard.getData("text/html");
  if (html) {
    const match = BUNDLE_MARKER_RE.exec(html);
    if (match) {
      const cached = inMemoryBundles.get(match[1].toUpperCase()) ?? inMemoryBundles.get(match[1]);
      if (cached) return cached;
    }
    // Foreign or inline HTML without a bundle marker must never match a stale in-memory bundle.
    return null;
  }
  if (options?.allowPlainFallback === false) return null;
  // Last-resort same-app fallback when WKWebView strips both custom MIME & HTML
  const plain = clipboard.getData("text/plain");
  if (plain && !clipboard.files.length) {
    const normalized = plain.replace(/\r\n?/g, "\n");
    for (const candidate of Array.from(inMemoryBundles.values()).reverse()) {
      if (candidate.plainText && candidate.plainText === normalized) {
        return candidate;
      }
    }
  }
  return null;
}

function dataUrlToFile(dataUrl: string, name: string, fallbackMime: string): File | null {
  const comma = dataUrl.indexOf(",");
  if (comma < 0) return null;
  const meta = dataUrl.slice(5, comma);
  const body = dataUrl.slice(comma + 1);
  const mime = meta.split(";")[0] || fallbackMime || "application/octet-stream";
  try {
    const bytes = meta.split(";").includes("base64")
      ? Uint8Array.from(atob(body.replace(/\s+/g, "")), ch => ch.charCodeAt(0))
      : new TextEncoder().encode(decodeURIComponent(body));
    return new File([bytes], name || "image.png", { type: mime });
  } catch {
    return null;
  }
}

export async function materializeCopiedBundle(
  bundle: CopiedNoteBundle,
  onCreateAttachment?: NoteEditorProps["onCreateAttachment"],
): Promise<unknown[]> {
  const idMap = new Map<string, string>();
  if (onCreateAttachment) {
    for (const [oldId, embedded] of Object.entries(bundle.attachments)) {
      if (!embedded?.dataUrl) continue;
      const file = dataUrlToFile(embedded.dataUrl, embedded.name, embedded.mimeType);
      if (!file) continue;
      try {
        const created = await onCreateAttachment(file);
        if (created?.id) idMap.set(oldId, created.id);
      } catch { /* Keep old attachmentId if re-import fails */ }
    }
  }
  const cloned = bundle.segments.map(seg => {
    const fresh = cloneSegmentWithFreshIds(seg);
    const decoded = readSegment(fresh);
    if ((decoded.kind === "attachment" || decoded.kind === "audio") && typeof decoded.data.attachmentId === "string") {
      const mapped = idMap.get(decoded.data.attachmentId);
      if (mapped) {
        return { ...decoded.wrapper, [decoded.kind]: { ...decoded.data, attachmentId: mapped } };
      }
    }
    return fresh;
  });
  return cloned.length ? cloned : [makeRichText()];
}

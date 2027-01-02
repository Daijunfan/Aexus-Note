import { useId, useRef, useState } from "react";
import type { PointerEvent } from "react";
import { Eraser, Highlighter, Paintbrush, PenLine, Undo2 } from "lucide-react";
import { array, newId, number, record, safeColor, text } from "./model";
import type { JsonRecord } from "./types";
import { useLanguage } from "../common/useLanguage";

const COLORS = [
  ["#1C1C1E", "墨黑", "Ink"], ["#E5A900", "金色", "Gold"], ["#FF3B30", "红色", "Red"], ["#FF9500", "橙色", "Orange"],
  ["#34C759", "绿色", "Green"], ["#007AFF", "蓝色", "Blue"], ["#AF52DE", "紫色", "Purple"], ["#FF2D55", "粉色", "Pink"],
] as const;
function pointDistance(x: number, y: number, point: unknown): number {
  const value = record(point);
  return Math.hypot(x - number(value.x), y - number(value.y));
}
function segmentDistance(x: number, y: number, start: unknown, end: unknown): number {
  const a = record(start), b = record(end), ax = number(a.x), ay = number(a.y);
  const dx = number(b.x) - ax, dy = number(b.y) - ay, lengthSquared = dx * dx + dy * dy;
  if (lengthSquared <= 0.0001) return Math.hypot(x - ax, y - ay);
  const projection = Math.max(0, Math.min(1, ((x - ax) * dx + (y - ay) * dy) / lengthSquared));
  return Math.hypot(x - (ax + projection * dx), y - (ay + projection * dy));
}
function strokeIntersects(stroke: unknown, point: { x: number; y: number }, eraserRadius: number): boolean {
  const value = record(stroke), points = array(value.points);
  const hitRadius = eraserRadius + Math.max(1.5, number(value.lineWidth, 2.5) / 2);
  if (points.length === 1) return pointDistance(point.x, point.y, points[0]) <= hitRadius;
  for (let index = 1; index < points.length; index += 1) {
    if (segmentDistance(point.x, point.y, points[index - 1], points[index]) <= hitRadius) return true;
  }
  return false;
}
export function SketchBlock({ data, readOnly, onChange }: { data: JsonRecord; readOnly: boolean; onChange: (data: JsonRecord, streaming?: boolean) => void }) {
  const t = useLanguage();
  const [tool, setTool] = useState("pen");
  const [color, setColor] = useState("#1C1C1E");
  const [width, setWidth] = useState(2.5);
  const [draft, setDraft] = useState<JsonRecord | null>(null);
  const strokeRef = useRef<JsonRecord | null>(null);
  const latest = useRef({ data, onChange }); latest.current = { data, onChange };
  const [erased, setErased] = useState<Set<number> | null>(null);
  const erasedRef = useRef<Set<number> | null>(null);
  const patternId = "sketch-paper-" + useId().replace(/[^a-z0-9]/gi, "");
  const height = Math.max(120, Math.min(1400, number(data.canvasHeight, 240)));
  const strokes = array(data.strokes);
  let maxStrokeX = 0;
  for (const stroke of strokes) {
    for (const pt of array(record(stroke).points)) {
      const px = number(record(pt).x);
      if (px > maxStrokeX) maxStrokeX = px;
    }
  }
  const storedWidth = number(data.canvasWidth, 0);
  const viewWidth = Math.max(320, storedWidth || 680, Math.ceil(maxStrokeX + 24));
  const point = (event: PointerEvent<SVGSVGElement>) => {
    const svg = event.currentTarget;
    const ctm = svg.getScreenCTM();
    if (ctm) {
      const pt = svg.createSVGPoint();
      pt.x = event.clientX;
      pt.y = event.clientY;
      const local = pt.matrixTransform(ctm.inverse());
      return { x: local.x, y: local.y, pressure: event.pressure || 0.5 };
    }
    const rect = svg.getBoundingClientRect();
    const scale = rect.width > 0 && rect.height > 0 ? Math.max(viewWidth / rect.width, height / rect.height) : 1;
    return {
      x: (event.clientX - rect.left) * scale,
      y: (event.clientY - rect.top) * scale,
      pressure: event.pressure || 0.5,
    };
  };
  const erase = (event: PointerEvent<SVGSVGElement>) => {
    const p = point(event), selected = new Set(erasedRef.current ?? []), eraserRadius = Math.max(10, width * 2.2);
    array(latest.current.data.strokes).forEach((stroke, index) => {
      if (!selected.has(index) && strokeIntersects(stroke, p, eraserRadius)) selected.add(index);
    });
    erasedRef.current = selected; setErased(selected);
  };
  const finish = () => {
    if (strokeRef.current) {
      latest.current.onChange({
        ...latest.current.data,
        canvasWidth: number(latest.current.data.canvasWidth, 0) || viewWidth,
        strokes: [...array(latest.current.data.strokes), strokeRef.current],
      });
    } else if (erasedRef.current?.size) {
      const removed = erasedRef.current;
      latest.current.onChange({ ...latest.current.data, strokes: array(latest.current.data.strokes).filter((_stroke, index) => !removed.has(index)) });
    }
    strokeRef.current = null; erasedRef.current = null; setDraft(null); setErased(null);
  };
  return <div className="ax-editor-sketch-block">
    {!readOnly && <div className="ax-editor-block-tools ax-editor-sketch-tools">
      {([["pen", PenLine, t("钢笔", "Pen")], ["marker", Paintbrush, t("马克笔", "Marker")], ["highlighter", Highlighter, t("荧光笔", "Highlighter")], ["eraser", Eraser, t("橡皮擦", "Eraser")]] as const).map(([value, Icon, label]) =>
        <button type="button" key={value} title={label} aria-label={label} aria-pressed={tool === value} onClick={() => setTool(value)}><Icon size={15} /></button>)}
      <span className="ax-editor-tool-divider" />
      {COLORS.map(([value, chinese, english]) => <button type="button" key={value} className="ax-editor-color-dot" style={{ background: value === "#1C1C1E" ? "var(--ax-text, #1C1C1E)" : value }} title={t(chinese, english)}
        aria-label={t("画笔颜色：" + chinese, "Stroke Color: " + english)} aria-pressed={color === value} onClick={() => setColor(value)} />)}
      <input type="range" min={1} max={18} step={0.5} value={width} aria-label={t("笔触粗细", "Stroke Width")} onChange={event => setWidth(Number(event.target.value))} />
      <button type="button" title={t("撤销最后一笔", "Undo Last Stroke")} aria-label={t("撤销最后一笔", "Undo Last Stroke")} disabled={!strokes.length}
        onClick={() => onChange({ ...data, strokes: strokes.slice(0, -1) })}><Undo2 size={15} /></button>
    </div>}
    <svg className="ax-editor-sketch-canvas" width="100%" viewBox={`0 0 ${viewWidth} ${height}`} preserveAspectRatio="xMinYMin meet"
      style={{ aspectRatio: `${viewWidth} / ${height}`, height: "auto", maxHeight: height, display: "block" }}
      aria-label={t("手绘画布", "Sketch Canvas")}
      onPointerDown={event => {
        if (readOnly || event.button !== 0) return;
        event.preventDefault(); event.currentTarget.setPointerCapture(event.pointerId);
        if (tool === "eraser") { erasedRef.current = new Set(); erase(event); return; }
        const initial = point(event);
        const stroke = { id: newId(), tool, colorHex: color, lineWidth: tool === "highlighter" ? Math.max(12, width) : width,
          opacity: tool === "highlighter" ? 0.35 : tool === "marker" ? 0.7 : 1, points: [initial, { ...initial, x: initial.x + 0.1 }] };
        strokeRef.current = stroke; setDraft(stroke);
      }}
      onPointerMove={event => {
        if (readOnly || !event.currentTarget.hasPointerCapture(event.pointerId)) return;
        if (erasedRef.current) { erase(event); return; }
        if (!strokeRef.current) return;
        const stroke = { ...strokeRef.current, points: [...array(strokeRef.current.points), point(event)] };
        strokeRef.current = stroke; setDraft(stroke);
      }}
      onPointerUp={event => { if (event.currentTarget.hasPointerCapture(event.pointerId)) { finish(); event.currentTarget.releasePointerCapture(event.pointerId); } }}
      onPointerCancel={() => { strokeRef.current = null; erasedRef.current = null; setDraft(null); setErased(null); }}>
      <defs>
        <pattern id={patternId} width="24" height="24" patternUnits="userSpaceOnUse">
          {data.paperStyle === "dotted" ? <circle cx="1" cy="1" r="0.8" fill="currentColor" />
            : data.paperStyle === "grid" ? <path d="M24 0H0V24" fill="none" stroke="currentColor" strokeWidth="0.5" />
              : data.paperStyle === "lined" ? <path d="M0 23.5H24" fill="none" stroke="currentColor" strokeWidth="0.5" /> : null}
        </pattern>
      </defs>
      <rect width={viewWidth} height={height} fill={"url(#" + patternId + ")"} className="ax-editor-sketch-paper" />
      {[...strokes.filter((_stroke, index) => !erased?.has(index)), ...(draft ? [draft] : [])].map((stroke, index) => {
        const value = record(stroke);
        const rawStroke = safeColor(value.colorHex) ?? "#1C1C1E";
        const displayStroke = rawStroke.toUpperCase() === "#1C1C1E" ? "var(--ax-text, #1C1C1E)" : rawStroke;
        return <polyline key={text(value.id, String(index))} points={array(value.points).map(point => {
          const p = record(point); return number(p.x) + "," + number(p.y);
        }).join(" ")} fill="none" stroke={displayStroke} strokeWidth={number(value.lineWidth, 2.5)}
          opacity={Math.max(0, Math.min(1, number(value.opacity, 1)))} strokeLinecap="round" strokeLinejoin="round" />;
      })}
    </svg>
    {!readOnly && <div className="ax-editor-sketch-footer">
      {([["blank", t("空白", "Blank")], ["lined", t("横线", "Lined")], ["grid", t("网格", "Grid")], ["dotted", t("点阵", "Dotted")]] as const).map(([value, label]) =>
        <button type="button" key={value} aria-pressed={text(data.paperStyle, "blank") === value} onClick={() => onChange({ ...data, paperStyle: value })}>{label}</button>)}
      <label>{t("高度", "Height")}<input type="range" min={160} max={800} step={20} value={height}
        onChange={event => onChange({ ...data, canvasHeight: Number(event.target.value) }, true)} /></label>
    </div>}
  </div>;
}

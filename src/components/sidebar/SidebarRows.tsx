import { useLayoutEffect, useMemo, useRef, useState } from 'react';
import type { ReactElement } from 'react';
import type { SidebarNote, TreeRow } from './model';

type Item = TreeRow | SidebarNote;
const keyOf = (row: Item) => 'key' in row ? row.key : row.id;
const buffer = 16;

// Reuse already mounted cells when only the scroll window moved. Updating
// selection or data supplies a new render function from the parent.
function Cell<T extends Item>({ row, render }: { row: T; render: Props<T>['children'] }) {
  return useMemo(() => render(row), [row, render]);
}

// Binary search on the cumulative row heights, including the optional note snippet.
function rowAt(offsets: Float64Array, y: number) {
  let lo = 0, hi = offsets.length - 1;
  while (lo < hi) {
    const mid = (lo + hi) >>> 1;
    if (offsets[mid + 1] <= y) lo = mid + 1;
    else hi = mid;
  }
  return lo;
}

interface Props<T extends Item> {
  rows: readonly T[];
  active: string | null;
  editing?: string;
  draggingKey?: string | null;
  previews?: boolean;
  children: (row: T) => ReactElement;
}

export function SidebarRows<T extends Item>(props: Props<T>) {
  if (props.rows.length < 150) return props.rows.map(props.children);
  return <WindowedRows {...props} />;
}

function WindowedRows<T extends Item>({ rows, active, editing, draggingKey, previews, children }: Props<T>) {
  const host = useRef<HTMLDivElement>(null);
  const [metrics, setMetrics] = useState({ pitch: 33, scale: 1 });
  const [range, setRange] = useState({ from: 0, to: 50 });
  const [dragging, setDragging] = useState<string>();
  const [focus, setFocus] = useState<string>();
  const { offsets, index } = useMemo(() => {
    const offsets = new Float64Array(rows.length + 1);
    const index = new Map<string, number>();
    rows.forEach((row, i) => {
      index.set(keyOf(row), i);
      const height = 'key' in row ? metrics.pitch :
        Math.ceil(17 + 18 * metrics.scale + (previews && !row.isLocked && row.snippet ? 3 + 16 * metrics.scale : 0));
      offsets[i + 1] = offsets[i] + height;
    });
    return { offsets, index };
  }, [rows, metrics, previews]);

  useLayoutEffect(() => {
    const node = host.current, scroller = node?.parentElement;
    if (!node || !scroller) return;
    const measure = () => {
      const css = getComputedStyle(scroller);
      const pitch = (parseFloat(css.getPropertyValue('--tree-row-height')) || 31)
        + (parseFloat(css.getPropertyValue('--tree-row-gap')) || 2);
      const scale = parseFloat(css.getPropertyValue('--ui-scale')) || 1;
      setMetrics(old => old.scale === scale && old.pitch === pitch ? old : { pitch, scale });
    };
    const resize = new ResizeObserver(measure);
    resize.observe(scroller);
    const zoom = new MutationObserver(measure);
    zoom.observe(document.documentElement, { attributes: true, attributeFilter: ['style'] });
    measure();
    return () => { resize.disconnect(); zoom.disconnect(); };
  }, []);

  useLayoutEffect(() => {
    const node = host.current, scroller = node?.parentElement;
    if (!node || !scroller) return;
    let frame = 0;
    const update = () => {
      frame = 0;
      const top = scroller.scrollTop;
      const from = Math.max(0, Math.floor(rowAt(offsets, top) / 6) * 6 - buffer);
      const to = Math.min(rows.length, Math.ceil(rowAt(offsets, top + scroller.clientHeight) / 6) * 6 + buffer + 1);
      setRange(old => old.from === from && old.to === to ? old : { from, to });
    };
    const schedule = () => { if (!frame) frame = requestAnimationFrame(update); };
    const resize = new ResizeObserver(schedule);
    resize.observe(scroller);
    scroller.addEventListener('scroll', schedule, { passive: true });
    update();
    return () => {
      cancelAnimationFrame(frame);
      resize.disconnect();
      scroller.removeEventListener('scroll', schedule);
    };
  }, [offsets, rows.length]);

  // Keep the active descendant, IME input and pointer/native drag source mounted outside the viewport.
  const rendered = new Set<number>();
  for (let i = range.from; i < Math.min(range.to, rows.length); i++) rendered.add(i);
  for (const k of [active, editing, draggingKey, dragging, focus]) {
    const i = k ? index.get(k) : undefined;
    if (i === undefined) continue;
    rendered.add(i);
    // Arrow navigation moves focus synchronously, even after a wheel scroll
    // has carried the selected note and its neighbours out of the viewport.
    if (k === active && !('key' in rows[i])) {
      if (i > 0) rendered.add(i - 1);
      if (i + 1 < rows.length) rendered.add(i + 1);
    }
  }
  return <div ref={host} role="presentation" style={{ position: 'relative', flexShrink: 0, height: offsets[rows.length], overflowAnchor: 'none' }}>
    {Array.from(rendered).sort((a, b) => a - b).map(i => {
      const row = rows[i], key = keyOf(row);
      return <div role="presentation" key={key}
        style={{ position: 'absolute', top: offsets[i], left: 0, right: 0, height: offsets[i + 1] - offsets[i] }}
        onFocusCapture={() => setFocus(key)} onBlurCapture={() => setFocus(undefined)}
        onDragStartCapture={() => setDragging(key)} onDragEndCapture={() => setDragging(undefined)}>
        <Cell row={row} render={children} />
      </div>;
    })}
  </div>;
}

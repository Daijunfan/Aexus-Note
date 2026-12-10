import { useCallback, useEffect, useRef, useState } from 'react';
import { assertPadStore, padRequest, padStoreVersion, trackPadTask } from './padStore';

const splitWidthKey = 'aexus.drawio.splitNoteWidth.v1';
const defaultSplitWidth = 400;
const clampSplitWidth = (value: number) => Math.min(640, Math.max(320, value));

export interface PadSplitWidthState {
  splitWidth: number;
  changeSplitWidth: (width: number) => void;
  persistSplitWidth: () => Promise<void>;
}

/** Persist the global width; the workspace separately applies its available-space limit. */
export function usePadSplitWidth(): PadSplitWidthState {
  const [splitWidth, setSplitWidth] = useState(defaultSplitWidth);
  const storeVersion = useRef(padStoreVersion()).current;
  const liveWidth = useRef(defaultSplitWidth), edited = useRef(false);
  const hydration = useRef<Promise<number> | null>(null);
  const queue = useRef<Promise<void>>(Promise.resolve());

  useEffect(() => {
    let active = true;
    const pending = padRequest<Record<string, unknown>>('settings.get').then(settings => {
      assertPadStore(storeVersion);
      const raw = settings[splitWidthKey];
      const width = typeof raw === 'number' && Number.isFinite(raw) ? clampSplitWidth(raw) : defaultSplitWidth;
      if (active && !edited.current) { liveWidth.current = width; setSplitWidth(width); }
      return width;
    });
    hydration.current = pending;
    // Reading a preference may fall back to the default. An explicit save before
    // any edit still awaits this same promise and propagates a read failure.
    void pending.catch(() => undefined);
    return () => { active = false; };
  }, [storeVersion]);

  const changeSplitWidth = useCallback((width: number): void => {
    if (storeVersion !== padStoreVersion() || !Number.isFinite(width)) return;
    edited.current = true;
    liveWidth.current = clampSplitWidth(width);
    setSplitWidth(liveWidth.current);
  }, [storeVersion]);

  const persistSplitWidth = useCallback((): Promise<void> => {
    const previous = queue.current, initialRead = hydration.current;
    const widthAtCall = liveWidth.current, wasEdited = edited.current;
    const pending = trackPadTask(async () => {
      // A later explicit save may retry a failed one, while preserving call order.
      await previous.catch(() => undefined);
      assertPadStore(storeVersion);
      const width = !wasEdited && initialRead ? await initialRead : widthAtCall;
      assertPadStore(storeVersion);
      await padRequest('settings.update', { settings: { [splitWidthKey]: clampSplitWidth(width) } });
      assertPadStore(storeVersion);
    });
    queue.current = pending;
    return pending;
  }, [storeVersion]);

  return { splitWidth, changeSplitWidth, persistSplitWidth };
}

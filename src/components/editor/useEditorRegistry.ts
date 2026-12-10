import { useState, useSyncExternalStore } from "react";
import type { Editor } from "@tiptap/core";

const empty: ReadonlyMap<string, Editor> = new Map();
const inactive = () => empty;

function createRegistry() {
  let instances = new Map<string, Editor>();
  const listeners = new Set<() => void>();
  const publish = (next: Map<string, Editor>) => {
    instances = next;
    listeners.forEach(listener => listener());
  };
  return {
    get current(): ReadonlyMap<string, Editor> { return instances; },
    snapshot: () => instances,
    subscribe(listener: () => void) {
      listeners.add(listener);
      return () => { listeners.delete(listener); };
    },
    register(id: string, editor: Editor) {
      if (instances.get(id) !== editor) publish(new Map(instances).set(id, editor));
      return () => {
        // A stale cleanup must not remove the replacement for this segment.
        if (instances.get(id) !== editor) return;
        const next = new Map(instances);
        next.delete(id);
        publish(next);
      };
    },
  };
}

/** Commands always see live instances. Only find and paragraph navigation consume React snapshots. */
export function useEditorRegistry(observe: boolean) {
  const [registry] = useState(createRegistry);
  const editors = useSyncExternalStore<ReadonlyMap<string, Editor>>(registry.subscribe, observe ? registry.snapshot : inactive, inactive);
  return { registry, editors };
}

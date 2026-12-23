import { array, readDocument, readSegment, record, text } from "./model";

export const targetKinds = ["note", "page", "pad", "diagram", "map", "mindmap"] as const;
export type TargetKind = typeof targetKinds[number];
export type VisualTarget = { kind: TargetKind; id: string };
export type DisplayMode = "preview" | "card" | "inline";

export function targetOf(value: unknown): VisualTarget | undefined {
  const raw = record(value);
  const kind = targetKinds.find(key => key === raw.targetKind);
  const id = text(raw.targetId);
  return kind && id ? { kind, id } : undefined;
}

export function visualTargets(segments: unknown[]) {
  const unique = new Map<string, VisualTarget>();
  function add(value: unknown) {
    const target = targetOf(value);
    if (target) unique.set(target.kind + ":" + target.id, target);
  }
  for (const segment of segments) {
    const { kind, data } = readSegment(segment);
    if (kind === "visualLink") add(data);
    if (kind === "richText") for (const p of array(data.paragraphs)) {
      for (const run of array(record(p).runs)) add(record(run).visualLink);
    }
  }
  return [...unique.values()];
}

export function linkedPads(document: unknown) {
  return visualTargets(readDocument(document).segments)
    .filter(target => target.kind === "pad" || target.kind === "diagram")
    .map(({id}) => id).sort();
}


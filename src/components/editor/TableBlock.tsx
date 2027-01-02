import type { OpenEntity } from "../../types/cross-links";
import { record } from "./model";
import { RichTableEditor } from "./RichTableEditor";
import type { JsonRecord, NoteReference } from "./types";

const EMPTY_ARRAY: readonly unknown[] = [];

export interface TableBlockProps {
  data: JsonRecord;
  readOnly: boolean;
  notes?: readonly NoteReference[];
  beforeFlush?: Set<() => void>;
  onCompositionSettled?: (committed?: boolean) => void;
  onOpenNote?: (id: string, subId?: string) => void;
  onOpenEntity?: OpenEntity;
  onChange: (data: JsonRecord, streaming?: boolean, groupSuffix?: string) => void;
}

export function TableBlock({
  data,
  readOnly,
  notes,
  beforeFlush,
  onCompositionSettled,
  onOpenNote,
  onOpenEntity,
  onChange,
}: TableBlockProps) {
  return (
    <RichTableEditor
      variant="note"
      rows={data.rows}
      richRows={data.richRows}
      hasHeaderRow={data.hasHeaderRow === true}
      columnWidths={Array.isArray(data.columnWidths) ? data.columnWidths : EMPTY_ARRAY}
      rowHeights={Array.isArray(data.rowHeights) ? data.rowHeights : EMPTY_ARRAY}
      cellColors={data.cellColors}
      cellSpans={data.cellSpans}
      readOnly={readOnly}
      notes={notes}
      beforeFlush={beforeFlush}
      onCompositionSettled={onCompositionSettled}
      onOpenNote={onOpenNote}
      onOpenEntity={onOpenEntity}
      onChange={(next, streaming, cellKey) => {
        const updated: JsonRecord = {
          ...data,
          rows: next.rows,
          richRows: next.richRows,
          ...(next.hasHeaderRow !== undefined ? { hasHeaderRow: next.hasHeaderRow } : {}),
          ...(next.columnWidths !== undefined ? { columnWidths: next.columnWidths } : {}),
          ...(next.rowHeights !== undefined ? { rowHeights: next.rowHeights } : {}),
          ...(next.cellColors !== undefined ? { cellColors: next.cellColors } : {}),
          ...(next.cellSpans !== undefined ? { cellSpans: next.cellSpans } : {}),
        };
        onChange(updated, streaming, cellKey);
      }}
    />
  );
}

export function tableData(segmentData: JsonRecord): JsonRecord {
  return record(segmentData.data);
}

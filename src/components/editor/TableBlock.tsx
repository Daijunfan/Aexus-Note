import type { OpenEntity } from "../../types/cross-links";
import { array, record } from "./model";
import { RichTableEditor } from "./RichTableEditor";
import type { JsonRecord, NoteReference } from "./types";

export interface TableBlockProps {
  data: JsonRecord;
  readOnly: boolean;
  notes?: readonly NoteReference[];
  beforeFlush?: Set<() => void>;
  onOpenNote?: (id: string, subId?: string) => void;
  onOpenEntity?: OpenEntity;
  onChange: (data: JsonRecord, streaming?: boolean) => void;
}

export function TableBlock({
  data,
  readOnly,
  notes,
  beforeFlush,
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
      columnWidths={array(data.columnWidths)}
      rowHeights={array(data.rowHeights)}
      cellColors={data.cellColors}
      cellSpans={data.cellSpans}
      readOnly={readOnly}
      notes={notes}
      beforeFlush={beforeFlush}
      onOpenNote={onOpenNote}
      onOpenEntity={onOpenEntity}
      onChange={(next, streaming) => {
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
        onChange(updated, streaming);
      }}
    />
  );
}

export function tableData(segmentData: JsonRecord): JsonRecord {
  return record(segmentData.data);
}

import { Fragment } from 'react';
import { AudioLines, CalendarDays, Circle, CircleCheck, Columns3, FileText, LayoutGrid, Link, List, Paperclip, PencilLine, SquareFunction, Table2, Workflow } from 'lucide-react';
import type { LucideIcon } from 'lucide-react';
import { items, record, text } from '../common/models';
import { ErrorState } from '../common/ResourceState';
import { useLanguage } from '../common/useLanguage';
import { paragraphText, readDocument, readSegment } from '../editor/model';

type Translate = (zh: string, en: string) => string;
const databaseViews: Record<string, { Icon: LucideIcon; zh: string; en: string }> = {
  list: { Icon: List, zh: '列表', en: 'List' }, board: { Icon: Columns3, zh: '看板', en: 'Board' },
  table: { Icon: Table2, zh: '表格', en: 'Table' }, calendar: { Icon: CalendarDays, zh: '日历', en: 'Calendar' },
  gallery: { Icon: LayoutGrid, zh: '画廊', en: 'Gallery' },
};

function Chip({ Icon, children }: { Icon: LucideIcon; children: string }) {
  return <div className="ax-template-preview-chip"><Icon size={10} aria-hidden="true" /><span>{children}</span></div>;
}

function SegmentPreview({ value, attachments, t }: { value: unknown; attachments: unknown[]; t: Translate }) {
  const { kind, data } = readSegment(value);
  if (kind === 'richText') return <>{items(data.paragraphs).map((value, index) => {
    const paragraph = record(value), content = paragraphText(value).trim(), style = text(paragraph.style, 'body');
    if (!content) return null;
    const key = text(paragraph.id, String(index));
    if (style === 'checklist') {
      const Icon = paragraph.isChecked === true ? CircleCheck : Circle;
      return <div key={key} className="ax-template-preview-list is-checklist"><Icon size={10} aria-hidden="true" /><span>{content}</span></div>;
    }
    if (style === 'bulletList' || style === 'dashedList' || style === 'numberedList') return <div key={key}
      className={`ax-template-preview-list${style === 'numberedList' ? ' is-numbered' : ''}`}><span aria-hidden="true">{style === 'numberedList' ? '1.' : '•'}</span><span>{content}</span></div>;
    if (style === 'blockQuote') return <div key={key} className="ax-template-preview-quote"><span aria-hidden="true" /><p>{content}</p></div>;
    const className = ['title', 'heading', 'subheading', 'monostyled'].includes(style) ? style : 'body';
    return <p key={key} className={`ax-template-preview-paragraph is-${className}`}>{content}</p>;
  })}</>;
  if (kind === 'table') {
    const table = record(data.data);
    return <div className="ax-template-preview-table">{items(table.rows).slice(0, 4).map((row, rowIndex) => <div key={rowIndex}
      className={rowIndex === 0 && table.hasHeaderRow === true ? 'is-header' : undefined}>{items(row).slice(0, 4).map((cell, columnIndex) =>
      <span key={columnIndex}>{text(cell) || '—'}</span>)}</div>)}</div>;
  }
  if (kind === 'divider') return <hr className="ax-template-preview-divider" />;
  if (kind === 'sketch') return <Chip Icon={PencilLine}>{t('手绘', 'Sketch')}</Chip>;
  if (kind === 'audio') return <Chip Icon={AudioLines}>{t('录音', 'Audio')}</Chip>;
  if (kind === 'attachment') {
    const attachment = attachments.map(record).find(item => item.id === data.attachmentId);
    return <Chip Icon={Paperclip}>{text(attachment?.filename, t('附件', 'Attachment'))}</Chip>;
  }
  if (kind === 'bookmark') return <Chip Icon={Link}>{text(data.title, text(data.url))}</Chip>;
  if (kind === 'database') {
    const name = text(data.preferredViewType);
    const view = Object.prototype.hasOwnProperty.call(databaseViews, name) ? databaseViews[name] : databaseViews.board;
    return <Chip Icon={view.Icon}>{t('数据库 · ', 'Database · ') + t(view.zh, view.en)}</Chip>;
  }
  if (kind === 'drawioDiagram') return <Chip Icon={Workflow}>{text(data.caption) || t('节点流图', 'Node Flow')}</Chip>;
  if (kind === 'latex') return <Chip Icon={SquareFunction}>{text(data.expression) || t('LaTeX 公式', 'LaTeX Formula')}</Chip>;
  return null;
}

/** Template assets are represented by source metadata chips, never opened as note-owned assets. */
export function TemplatePreview({ template }: { template: unknown }) {
  const t = useLanguage(), item = record(template);
  const decoded = readDocument(item.document ?? item.documentJSON);
  return <aside className="ax-template-preview" aria-label={t('模板预览', 'Template Preview')}>
    {!template ? <div className="ax-template-preview-placeholder"><FileText size={28} strokeWidth={1.2} aria-hidden="true" />
      <p>{t('选择模板以预览', 'Select a template to preview')}</p></div> : <>
      <h3>{text(item.name)}</h3>
      {text(item.description) && <p className="ax-template-preview-description">{text(item.description)}</p>}
      <div className="ax-template-preview-paper">{decoded.valid ? decoded.segments.map((value, index) =>
        <Fragment key={readSegment(value).id || index}><SegmentPreview value={value} attachments={items(item.attachments)} t={t} /></Fragment>)
        : <ErrorState error={decoded.error ?? t('无法预览此模板。', 'Unable to preview this template.')} />}</div>
      <div className="ax-template-preview-hints"><span><kbd>↑</kbd><kbd>↓</kbd>{t('浏览', 'Browse')}</span>
        <span><kbd>↩</kbd>{t('创建', 'Create')}</span></div>
    </>}
  </aside>;
}

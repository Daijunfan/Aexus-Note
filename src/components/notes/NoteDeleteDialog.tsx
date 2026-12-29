import { request } from '../../api';
import { withWorkspaceWriteBarrier } from '../../store';
import { ConfirmDialog } from '../common/Dialog';
import { formatForDisplay } from '../common/formulaDisplay';
import { useLanguage } from '../common/useLanguage';

interface Props {
  note: { id: string; title: string; permanent?: boolean; updatedAt?: number };
  onClose: () => void;
  onDeleted: (id: string) => void;
}

export function NoteDeleteDialog({ note, onClose, onDeleted }: Props) {
  const t = useLanguage();
  const raw = formatForDisplay(note.title);
  const name = !raw || raw === 'New Note' ? t('无标题笔记', 'New Note') : raw;
  const expected = typeof note.updatedAt === 'number' && Number.isFinite(note.updatedAt)
    ? { expectedUpdatedAt: note.updatedAt }
    : {};
  return <ConfirmDialog
    title={note.permanent ? t('永久删除笔记？', 'Permanently Delete This Note?') : t('移到最近删除？', 'Move to Recently Deleted?')}
    description={note.permanent ? t(`“${name}”将永久删除，无法撤销。`, `“${name}” will be permanently deleted. This cannot be undone.`) : t(`“${name}”及其子页面将移到最近删除。`, `“${name}” and its subpages will move to Recently Deleted.`)}
    confirmLabel={note.permanent ? t('永久删除', 'Delete Permanently') : t('移到最近删除', 'Move to Recently Deleted')}
    destructive onClose={onClose}
    onConfirm={async () => {
      await withWorkspaceWriteBarrier(async () => {
        await request(note.permanent ? 'trash.purge' : 'note.delete', { id: note.id, ...expected, ...(note.permanent ? { kind: 'notes' } : {}) });
        onDeleted(note.id);
      });
    }}
  />;
}

import { isDrawioIdentifierDropEvent } from '../../api/drawio';
import type { PadController } from './PadController';
import type { DrawioEvent } from './types';

// Note and folder drags cannot identify a specific paragraph or image.
export function handlePadIdentifierDrop(controller: PadController, event: DrawioEvent) {
  if (!isDrawioIdentifierDropEvent(event) || !controller.options.isActive) return;
  const state = controller.getSnapshot();
  if (!state.visualReady || state.privacyPending || state.loading || state.diagram?.id !== event.payload.diagramId) return;
  const { cellId, selectionCount, isVertex, plainTitle, aexusLinkTarget } = state.selection;
  if (selectionCount === 1 && isVertex && cellId) {
    controller.patch({ bindingTarget: { cellId, pageId: state.pageId, plainTitle, aexusLinkTarget } });
  } else {
    controller.report(controller.options.language === 'zh'
      ? '请先选择画板节点，再绑定配对笔记中的文字或图片。'
      : 'Select a shape first, then bind text or an image from the paired note.');
  }
}

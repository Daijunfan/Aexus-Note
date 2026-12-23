import { useLayoutEffect, useRef, useState } from 'react';
import { createDrawioBridge, getDrawioEntryUrl } from '../../api/drawio';
import { linkBridge } from './padLinkBridge';
import type { PadController } from './PadController';
import { useWorkspaceStore } from '../../store';

export function PadFrame({ controller, ready }: { controller: PadController; ready: boolean }) {
  const frame = useRef<HTMLIFrameElement>(null);
  const [source] = useState(() => getDrawioEntryUrl({ language: controller.options.language, dark: controller.options.dark }));
  useLayoutEffect(() => {
    const element = frame.current;
    if (!element) return;
    const timeout = window.setTimeout(() => {
      if (!controller.getSnapshot().engineReady) controller.report(controller.options.language === 'zh' ? '离线画布引擎未能加载，请重试。' : 'The offline canvas engine could not load. Retry to reconnect.');
    }, 25_000);
    const bridge = linkBridge(createDrawioBridge(element, (event) => {
      if (event.type === 'ready') window.clearTimeout(timeout);
      controller.handleEvent(event);
    }), () => controller.getSnapshot().catalog);
    controller.attachBridge(bridge, element);
    return () => {
      window.clearTimeout(timeout);
      if (controller.options.isActive && (document.activeElement === element || useWorkspaceStore.getState().focusContext === 'canvas')) {
        useWorkspaceStore.getState().setComposing(false);
        useWorkspaceStore.getState().setFocusContext('none');
      }
      if (controller.bridge === bridge) controller.attachBridge(null);
      bridge.dispose();
    };
  }, [controller]);
  return <iframe ref={frame} className="pad-drawio-frame" inert={!ready} data-workspace-focus="canvas" src={source} title={controller.options.language === 'zh' ? 'Pad 离线画布' : 'Pad offline canvas'} allow="clipboard-read; clipboard-write" onError={() => controller.report(controller.options.language === 'zh' ? '离线画布框架加载失败。' : 'The offline canvas frame failed to load.')} />;
}

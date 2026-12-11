import { createLucideIcon } from 'lucide-react';

// Matches macOS SF Symbol `point.3.connected.trianglepath.dotted` with crisp discrete dots.
export const TopologySymbol = createLucideIcon('TopologySymbol', [
  ['circle', { cx: '4.5', cy: '6.5', r: '2.5', key: 'left' }],
  ['circle', { cx: '19.5', cy: '6.5', r: '2.5', key: 'right' }],
  ['circle', { cx: '12', cy: '17.6', r: '2.5', key: 'bottom' }],
  ['circle', { cx: '9.5', cy: '6.5', r: '0.88', fill: 'currentColor', stroke: 'none', key: 't1' }],
  ['circle', { cx: '12', cy: '6.5', r: '0.88', fill: 'currentColor', stroke: 'none', key: 't2' }],
  ['circle', { cx: '14.5', cy: '6.5', r: '0.88', fill: 'currentColor', stroke: 'none', key: 't3' }],
  ['circle', { cx: '6.9', cy: '10', r: '0.88', fill: 'currentColor', stroke: 'none', key: 'l1' }],
  ['circle', { cx: '8.25', cy: '12.05', r: '0.88', fill: 'currentColor', stroke: 'none', key: 'l2' }],
  ['circle', { cx: '9.6', cy: '14.1', r: '0.88', fill: 'currentColor', stroke: 'none', key: 'l3' }],
  ['circle', { cx: '17.1', cy: '10', r: '0.88', fill: 'currentColor', stroke: 'none', key: 'r1' }],
  ['circle', { cx: '15.75', cy: '12.05', r: '0.88', fill: 'currentColor', stroke: 'none', key: 'r2' }],
  ['circle', { cx: '14.4', cy: '14.1', r: '0.88', fill: 'currentColor', stroke: 'none', key: 'r3' }],
]);

export const MapLayoutSymbol = createLucideIcon('MapLayoutSymbol', [
  ['rect', { x: '2.2', y: '4.4', width: '8.8', height: '6.1', rx: '1.5', key: 'a' }],
  ['rect', { x: '2.2', y: '13.5', width: '8.8', height: '6.1', rx: '1.5', key: 'b' }],
  ['rect', { x: '13.8', y: '4.4', width: '8', height: '15.2', rx: '1.5', key: 'c' }],
]);

export const MapFitSymbol = createLucideIcon('MapFitSymbol', [
  ['circle', { cx: '10.4', cy: '10.4', r: '6.8', key: 'lens' }],
  ['path', { d: 'm15.5 15.5 5.4 5.4', strokeWidth: '2.1', key: 'handle' }],
  ['path', { d: 'M7.4 10V7.4H10M13.4 10.8v2.6h-2.6M7.6 7.6l5.6 5.6', strokeWidth: '1.35', key: 'arrows' }],
]);

export const MapNoteSymbol = createLucideIcon('MapNoteSymbol', [
  ['rect', { x: '4', y: '2', width: '16', height: '20', rx: '2.5', key: 'paper' }],
  ['path', { d: 'M8 7h8M8 10h8M8 13h4', strokeWidth: '1.6', key: 'text' }],
]);

export const MapFolderAddSymbol = createLucideIcon('MapFolderAddSymbol', [
  ['path', { d: 'M20 15v2.5a1.5 1.5 0 0 1-1.5 1.5h-16A1.5 1.5 0 0 1 1 17.5V6.2a1.5 1.5 0 0 1 1.5-1.5H7l2 2h5M1 9h12', key: 'folder' }],
  ['circle', { cx: '19.3', cy: '8', r: '4.7', fill: 'currentColor', stroke: 'none', key: 'badge' }],
  ['path', { d: 'M19.3 5.7v4.6M17 8h4.6', stroke: 'var(--map-sidebar)', strokeWidth: '1.4', key: 'plus' }],
]);

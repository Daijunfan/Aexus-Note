import { createLucideIcon } from 'lucide-react';

// The native studio uses a dotted triangle for topology, not the hierarchy glyph.
export const TopologySymbol = createLucideIcon('TopologySymbol', [
  ['path', { d: 'M8.2 6.5H16 M6.7 10.1l3.3 5.1 M17.3 10.1 14 15.2', strokeDasharray: '0.2 2.75', key: 'edges' }],
  ['circle', { cx: '4.5', cy: '6.5', r: '2.5', key: 'left' }],
  ['circle', { cx: '19.5', cy: '6.5', r: '2.5', key: 'right' }],
  ['circle', { cx: '12', cy: '17.7', r: '2.5', key: 'bottom' }],
]);

export const MapLayoutSymbol = createLucideIcon('MapLayoutSymbol', [
  ['rect', { x: '1', y: '5', width: '9', height: '5.1', rx: '1.3', key: 'a' }],
  ['rect', { x: '3', y: '13.6', width: '9', height: '5.1', rx: '1.3', key: 'b' }],
  ['rect', { x: '14.5', y: '6', width: '8.5', height: '12', rx: '1.3', key: 'c' }],
]);

export const MapFitSymbol = createLucideIcon('MapFitSymbol', [
  ['circle', { cx: '10', cy: '10', r: '6.7', key: 'lens' }],
  ['path', { d: 'm15 15 6 6', strokeWidth: '2.6', key: 'handle' }],
  ['path', { d: 'M7.1 9.4V7.1h2.3M7.1 7.1l5.8 5.8m-2.3 0h2.3v-2.3', strokeWidth: '1.2', key: 'arrows' }],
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

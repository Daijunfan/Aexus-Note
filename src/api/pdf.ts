import { invoke, isTauri } from '@tauri-apps/api/core';

export interface VectorPdfRequest {
  svgMarkup: string;
  width: number;
  height: number;
  filename?: string;
  diagramId?: string | null;
}

export interface VectorPdfFile {
  diagramId: string | null;
  filename: string;
  format: 'pdf';
  mimeType: 'application/pdf';
  isBase64: true;
  data: string;
}

/** Produces a native vector PDF; the caller owns the existing save-dialog flow. */
export async function renderVectorPdf(request: VectorPdfRequest): Promise<VectorPdfFile> {
  if (!isTauri()) {
    throw new Error('Vector PDF export requires the Aexus-Note desktop application.');
  }
  if (!request.svgMarkup.trim() || !Number.isFinite(request.width)
    || !Number.isFinite(request.height) || request.width <= 0 || request.height <= 0) {
    throw new Error('A valid diagram and page dimensions are required for PDF export.');
  }
  return invoke<VectorPdfFile>('export_vector_pdf', { request });
}

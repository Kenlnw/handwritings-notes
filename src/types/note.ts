export interface BBox {
  minX: number;
  minY: number;
  maxX: number;
  maxY: number;
}

export interface Point {
  x: number;
  y: number;
}

export interface StrokePoint {
  x: number;
  y: number;
  pressure: number;
}

export type PaperBg = '#FAF9F6' | '#FFFFFF' | '#1C1C1E' | '#0F172A';

export type GuideType = 'none' | 'dots' | 'grid' | 'ruled';

export type ShapeKind = 'line' | 'arrow' | 'rect' | 'ellipse';

export type ToolType =
  | 'pen'
  | 'highlighter'
  | 'eraser'
  | 'lasso'
  | ShapeKind
  | 'text'
  | 'pan';

export interface StrokeElement {
  id: string;
  kind: 'stroke';
  tool: 'pen' | 'highlighter';
  color: string;
  size: number;
  opacity: number;
  points: StrokePoint[];
  /** Preserved raw SVG path data for externally imported paths. */
  rawD?: string;
  bounds: BBox;
}

export interface ShapeElement {
  id: string;
  kind: 'shape';
  shape: ShapeKind;
  color: string;
  strokeWidth: number;
  fill: string;
  x1: number;
  y1: number;
  x2: number;
  y2: number;
  bounds: BBox;
}

export interface TextElement {
  id: string;
  kind: 'text';
  text: string;
  x: number;
  y: number;
  fontSize: number;
  color: string;
  bounds: BBox;
}

export type CanvasElement = StrokeElement | ShapeElement | TextElement;

export interface StoredNote {
  path: string;
  svg: string;
  bgColor: PaperBg;
  guide: GuideType;
  updatedAt: number;
  remoteSha: string | null;
  localDirty: boolean;
  deleted: boolean;
}

export interface Camera {
  x: number;
  y: number;
  zoom: number;
}

export interface GitHubConfig {
  owner: string;
  repo: string;
  branch: string;
  basePath: string;
  token: string;
}

export function isDarkPaper(bg: PaperBg): boolean {
  return bg === '#1C1C1E' || bg === '#0F172A';
}

export function createId(): string {
  if (typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function') {
    return crypto.randomUUID().slice(0, 12);
  }
  return `${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 8)}`;
}

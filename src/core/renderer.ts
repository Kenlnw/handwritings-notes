import {
  boundsOverlap,
  computeArrowHeadPath,
  computeSmoothPolylinePath,
  computeStrokeOutlinePath,
} from './geometry';
import {
  isDarkPaper,
  type BBox,
  type Camera,
  type CanvasElement,
  type GuideType,
  type PaperBg,
  type Point,
  type ShapeElement,
  type StrokeElement,
  type TextElement,
} from '../types/note';

const pathCache = new WeakMap<CanvasElement, { key: string; path: Path2D }>();

function getStrokePath2D(el: StrokeElement): Path2D {
  const key = el.rawD ? `raw:${el.rawD.length}` : `${el.points.length}:${el.size}:${el.tool}`;
  const cached = pathCache.get(el);
  if (cached && cached.key === key) {
    return cached.path;
  }

  let d = el.rawD;
  if (!d) {
    d =
      el.tool === 'pen'
        ? computeStrokeOutlinePath(el.points, el.size)
        : computeSmoothPolylinePath(el.points);
  }
  const path = new Path2D(d);
  pathCache.set(el, { key, path });
  return path;
}

function drawRoundedRect(
  ctx: CanvasRenderingContext2D,
  x: number,
  y: number,
  w: number,
  h: number,
  r: number
): void {
  const rad = Math.min(r, w / 2, h / 2);
  ctx.beginPath();
  ctx.moveTo(x + rad, y);
  ctx.lineTo(x + w - rad, y);
  ctx.quadraticCurveTo(x + w, y, x + w, y + rad);
  ctx.lineTo(x + w, y + h - rad);
  ctx.quadraticCurveTo(x + w, y + h, x + w - rad, y + h);
  ctx.lineTo(x + rad, y + h);
  ctx.quadraticCurveTo(x, y + h, x, y + h - rad);
  ctx.lineTo(x, y + rad);
  ctx.quadraticCurveTo(x, y, x + rad, y);
  ctx.closePath();
}

function drawGuides(
  ctx: CanvasRenderingContext2D,
  camera: Camera,
  width: number,
  height: number,
  bgColor: PaperBg,
  guide: GuideType
): void {
  if (guide === 'none') return;

  const dark = isDarkPaper(bgColor);
  const guideColor = dark ? 'rgba(255, 255, 255, 0.11)' : 'rgba(15, 23, 42, 0.11)';
  const baseStep = guide === 'ruled' ? 40 : 32;
  // Adaptive step so zooming far out doesn't draw millions of dots/lines
  let step = baseStep;
  while (step * camera.zoom < 14) {
    step *= 2;
  }

  const worldLeft = -camera.x / camera.zoom;
  const worldTop = -camera.y / camera.zoom;
  const worldRight = (width - camera.x) / camera.zoom;
  const worldBottom = (height - camera.y) / camera.zoom;

  const startX = Math.floor(worldLeft / step) * step;
  const startY = Math.floor(worldTop / step) * step;

  ctx.save();
  ctx.fillStyle = guideColor;
  ctx.strokeStyle = guideColor;
  ctx.lineWidth = 1 / camera.zoom;

  if (guide === 'dots') {
    const r = Math.max(1.1 / camera.zoom, 1.3);
    for (let x = startX; x <= worldRight; x += step) {
      for (let y = startY; y <= worldBottom; y += step) {
        ctx.beginPath();
        ctx.arc(x, y, r, 0, Math.PI * 2);
        ctx.fill();
      }
    }
  } else if (guide === 'grid') {
    ctx.beginPath();
    for (let x = startX; x <= worldRight; x += step) {
      ctx.moveTo(x, worldTop);
      ctx.lineTo(x, worldBottom);
    }
    for (let y = startY; y <= worldBottom; y += step) {
      ctx.moveTo(worldLeft, y);
      ctx.lineTo(worldRight, y);
    }
    ctx.stroke();
  } else if (guide === 'ruled') {
    ctx.beginPath();
    for (let y = startY; y <= worldBottom; y += step) {
      ctx.moveTo(worldLeft, y);
      ctx.lineTo(worldRight, y);
    }
    ctx.stroke();
  }

  ctx.restore();
}

export function drawElement(ctx: CanvasRenderingContext2D, el: CanvasElement): void {
  if (el.kind === 'stroke') {
    const p2d = getStrokePath2D(el);
    ctx.save();
    ctx.globalAlpha = el.opacity;
    if (el.tool === 'pen') {
      ctx.fillStyle = el.color;
      ctx.fill(p2d);
    } else {
      ctx.strokeStyle = el.color;
      ctx.lineWidth = el.size;
      ctx.lineCap = 'round';
      ctx.lineJoin = 'round';
      ctx.stroke(p2d);
    }
    ctx.restore();
    return;
  }

  if (el.kind === 'shape') {
    drawShape(ctx, el);
    return;
  }

  drawText(ctx, el);
}

function drawShape(ctx: CanvasRenderingContext2D, el: ShapeElement): void {
  ctx.save();
  ctx.strokeStyle = el.color;
  ctx.lineWidth = el.strokeWidth;
  ctx.lineCap = 'round';
  ctx.lineJoin = 'round';

  if (el.shape === 'line') {
    ctx.beginPath();
    ctx.moveTo(el.x1, el.y1);
    ctx.lineTo(el.x2, el.y2);
    ctx.stroke();
  } else if (el.shape === 'arrow') {
    ctx.beginPath();
    ctx.moveTo(el.x1, el.y1);
    ctx.lineTo(el.x2, el.y2);
    ctx.stroke();
    const headD = computeArrowHeadPath(el.x1, el.y1, el.x2, el.y2, el.strokeWidth);
    if (headD) {
      ctx.stroke(new Path2D(headD));
    }
  } else if (el.shape === 'rect') {
    const x = Math.min(el.x1, el.x2);
    const y = Math.min(el.y1, el.y2);
    const w = Math.abs(el.x2 - el.x1);
    const h = Math.abs(el.y2 - el.y1);
    drawRoundedRect(ctx, x, y, w, h, 6);
    if (el.fill && el.fill !== 'none') {
      ctx.fillStyle = el.fill;
      ctx.fill();
    }
    ctx.stroke();
  } else {
    const cx = (el.x1 + el.x2) / 2;
    const cy = (el.y1 + el.y2) / 2;
    const rx = Math.max(0.5, Math.abs(el.x2 - el.x1) / 2);
    const ry = Math.max(0.5, Math.abs(el.y2 - el.y1) / 2);
    ctx.beginPath();
    ctx.ellipse(cx, cy, rx, ry, 0, 0, Math.PI * 2);
    if (el.fill && el.fill !== 'none') {
      ctx.fillStyle = el.fill;
      ctx.fill();
    }
    ctx.stroke();
  }

  ctx.restore();
}

function drawText(ctx: CanvasRenderingContext2D, el: TextElement): void {
  ctx.save();
  ctx.fillStyle = el.color;
  ctx.font = `${el.fontSize}px -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Helvetica, Arial, sans-serif`;
  ctx.textBaseline = 'alphabetic';
  const lines = (el.text || '').split('\n');
  const lineHeight = el.fontSize * 1.3;
  lines.forEach((line, idx) => {
    ctx.fillText(line, el.x, el.y + el.fontSize + idx * lineHeight);
  });
  ctx.restore();
}

export interface RenderState {
  elements: CanvasElement[];
  draftElement: CanvasElement | null;
  editingTextId: string | null;
  camera: Camera;
  bgColor: PaperBg;
  guide: GuideType;
  lassoPoints: Point[];
  selectionBounds: BBox | null;
  eraserCursor: Point | null;
  eraserRadius: number;
}

export function renderCanvas(
  ctx: CanvasRenderingContext2D,
  width: number,
  height: number,
  dpr: number,
  state: RenderState
): void {
  ctx.save();
  ctx.setTransform(dpr, 0, 0, dpr, 0, 0);

  // 1. Paper background
  ctx.fillStyle = state.bgColor;
  ctx.fillRect(0, 0, width, height);

  // 2. World transform
  const { camera } = state;
  ctx.translate(camera.x, camera.y);
  ctx.scale(camera.zoom, camera.zoom);

  // 3. Infinite guides
  drawGuides(ctx, camera, width, height, state.bgColor, state.guide);

  // 4. Viewport culling rect in world space
  const viewBox: BBox = {
    minX: -camera.x / camera.zoom,
    minY: -camera.y / camera.zoom,
    maxX: (width - camera.x) / camera.zoom,
    maxY: (height - camera.y) / camera.zoom,
  };

  for (const el of state.elements) {
    if (el.id === state.editingTextId) continue;
    if (!boundsOverlap(el.bounds, viewBox, 24)) continue;
    drawElement(ctx, el);
  }

  if (state.draftElement) {
    drawElement(ctx, state.draftElement);
  }

  // 5. Active lasso polygon
  if (state.lassoPoints.length > 1) {
    ctx.save();
    ctx.strokeStyle = '#2563EB';
    ctx.fillStyle = 'rgba(37, 99, 235, 0.08)';
    ctx.lineWidth = 1.75 / camera.zoom;
    ctx.setLineDash([6 / camera.zoom, 4 / camera.zoom]);
    ctx.beginPath();
    ctx.moveTo(state.lassoPoints[0].x, state.lassoPoints[0].y);
    for (let i = 1; i < state.lassoPoints.length; i++) {
      ctx.lineTo(state.lassoPoints[i].x, state.lassoPoints[i].y);
    }
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    ctx.restore();
  }

  // 6. Selection bounding box + corner scale handles
  if (state.selectionBounds) {
    const b = state.selectionBounds;
    const pad = 8 / camera.zoom;
    const x = b.minX - pad;
    const y = b.minY - pad;
    const w = b.maxX - b.minX + pad * 2;
    const h = b.maxY - b.minY + pad * 2;

    ctx.save();
    ctx.strokeStyle = '#2563EB';
    ctx.lineWidth = 1.5 / camera.zoom;
    ctx.setLineDash([5 / camera.zoom, 4 / camera.zoom]);
    ctx.strokeRect(x, y, w, h);

    ctx.setLineDash([]);
    const handleR = 6 / camera.zoom;
    const corners = [
      { cx: x, cy: y },
      { cx: x + w, cy: y },
      { cx: x + w, cy: y + h },
      { cx: x, cy: y + h },
    ];
    for (const c of corners) {
      ctx.fillStyle = '#FFFFFF';
      ctx.strokeStyle = '#2563EB';
      ctx.lineWidth = 2 / camera.zoom;
      ctx.beginPath();
      ctx.arc(c.cx, c.cy, handleR, 0, Math.PI * 2);
      ctx.fill();
      ctx.stroke();
    }
    ctx.restore();
  }

  // 7. Subtle eraser cursor
  if (state.eraserCursor) {
    ctx.save();
    ctx.strokeStyle = isDarkPaper(state.bgColor)
      ? 'rgba(255, 255, 255, 0.55)'
      : 'rgba(15, 23, 42, 0.45)';
    ctx.lineWidth = 1.5 / camera.zoom;
    ctx.beginPath();
    ctx.arc(state.eraserCursor.x, state.eraserCursor.y, state.eraserRadius, 0, Math.PI * 2);
    ctx.stroke();
    ctx.restore();
  }

  ctx.restore();
}

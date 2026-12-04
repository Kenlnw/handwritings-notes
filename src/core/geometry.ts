import { getStroke } from 'perfect-freehand';
import type {
  BBox,
  Camera,
  CanvasElement,
  Point,
  ShapeElement,
  StrokeElement,
  StrokePoint,
  TextElement,
} from '../types/note';

const avg = (a: number, b: number) => (a + b) / 2;
const round = (n: number) => Math.round(n * 100) / 100;

/**
 * Generates a smooth closed SVG path `d` for a pressure-sensitive pen stroke
 * using perfect-freehand and midpoint quadratic Bezier interpolation.
 */
export function computeStrokeOutlinePath(
  points: StrokePoint[],
  size: number,
  simulatePressure = false
): string {
  if (points.length === 0) return '';

  const input = points.map((p) => [p.x, p.y, p.pressure] as [number, number, number]);
  const outline = getStroke(input, {
    size,
    thinning: 0.55,
    smoothing: 0.5,
    streamline: 0.45,
    simulatePressure,
    start: { taper: 0, cap: true },
    end: { taper: 0, cap: true },
  });

  if (outline.length === 0) return '';
  if (outline.length < 3) {
    return `M ${round(outline[0][0])} ${round(outline[0][1])} Z`;
  }

  let a = outline[0];
  let b = outline[1];
  const c = outline[2];
  let result = `M${round(a[0])},${round(a[1])} Q${round(b[0])},${round(b[1])} ${round(avg(b[0], c[0]))},${round(avg(b[1], c[1]))} T`;

  for (let i = 2; i < outline.length - 1; i++) {
    a = outline[i];
    b = outline[i + 1];
    result += `${round(avg(a[0], b[0]))},${round(avg(a[1], b[1]))} `;
  }

  return result + 'Z';
}

/**
 * Generates an open midpoint quadratic Bezier SVG path `d` for highlighters.
 */
export function computeSmoothPolylinePath(points: StrokePoint[]): string {
  if (points.length === 0) return '';
  if (points.length === 1) {
    const p = points[0];
    return `M ${round(p.x)} ${round(p.y)} L ${round(p.x + 0.01)} ${round(p.y + 0.01)}`;
  }

  let d = `M ${round(points[0].x)} ${round(points[0].y)}`;
  for (let i = 1; i < points.length - 1; i++) {
    const midX = avg(points[i].x, points[i + 1].x);
    const midY = avg(points[i].y, points[i + 1].y);
    d += ` Q ${round(points[i].x)} ${round(points[i].y)} ${round(midX)} ${round(midY)}`;
  }
  const last = points[points.length - 1];
  d += ` L ${round(last.x)} ${round(last.y)}`;
  return d;
}

/**
 * Computes an explicit arrowhead SVG path `d` (no `<marker>` needed for portability).
 */
export function computeArrowHeadPath(
  x1: number,
  y1: number,
  x2: number,
  y2: number,
  strokeWidth: number
): string {
  const dx = x2 - x1;
  const dy = y2 - y1;
  const len = Math.hypot(dx, dy);
  if (len < 1) return '';

  const headLen = Math.max(12, strokeWidth * 4.2);
  const angle = Math.atan2(dy, dx);
  const spread = Math.PI / 6.5;

  const lx = x2 - headLen * Math.cos(angle - spread);
  const ly = y2 - headLen * Math.sin(angle - spread);
  const rx = x2 - headLen * Math.cos(angle + spread);
  const ry = y2 - headLen * Math.sin(angle + spread);

  return `M ${round(lx)} ${round(ly)} L ${round(x2)} ${round(y2)} L ${round(rx)} ${round(ry)}`;
}

export function computeTextBounds(el: Pick<TextElement, 'text' | 'x' | 'y' | 'fontSize'>): BBox {
  const lines = (el.text || ' ').split('\n');
  const lineHeight = el.fontSize * 1.3;
  const maxChars = Math.max(1, ...lines.map((l) => l.length));
  // Conservative width estimate so SVG viewBox & hit testing always cover rendered glyphs
  const estWidth = maxChars * el.fontSize * 0.62;
  const estHeight = lines.length * lineHeight;
  return {
    minX: el.x,
    minY: el.y,
    maxX: el.x + estWidth,
    maxY: el.y + estHeight,
  };
}

export function computeElementBounds(el: CanvasElement): BBox {
  if (el.kind === 'stroke') {
    if (el.points.length === 0) {
      return el.bounds;
    }
    let minX = Infinity;
    let minY = Infinity;
    let maxX = -Infinity;
    let maxY = -Infinity;
    for (const p of el.points) {
      if (p.x < minX) minX = p.x;
      if (p.y < minY) minY = p.y;
      if (p.x > maxX) maxX = p.x;
      if (p.y > maxY) maxY = p.y;
    }
    const pad = el.size * 0.75;
    return {
      minX: minX - pad,
      minY: minY - pad,
      maxX: maxX + pad,
      maxY: maxY + pad,
    };
  }

  if (el.kind === 'shape') {
    const pad = el.shape === 'arrow' ? Math.max(12, el.strokeWidth * 3) : el.strokeWidth;
    return {
      minX: Math.min(el.x1, el.x2) - pad,
      minY: Math.min(el.y1, el.y2) - pad,
      maxX: Math.max(el.x1, el.x2) + pad,
      maxY: Math.max(el.y1, el.y2) + pad,
    };
  }

  return computeTextBounds(el);
}

export function mergeBounds(elements: CanvasElement[]): BBox | null {
  if (elements.length === 0) return null;
  let minX = Infinity;
  let minY = Infinity;
  let maxX = -Infinity;
  let maxY = -Infinity;

  for (const el of elements) {
    const b = el.bounds;
    if (b.minX < minX) minX = b.minX;
    if (b.minY < minY) minY = b.minY;
    if (b.maxX > maxX) maxX = b.maxX;
    if (b.maxY > maxY) maxY = b.maxY;
  }

  if (!Number.isFinite(minX)) return null;
  return { minX, minY, maxX, maxY };
}

export function computeFitCamera(
  elements: CanvasElement[],
  viewportWidth: number,
  viewportHeight: number,
  padding = 64
): Camera {
  const bbox = mergeBounds(elements);
  if (!bbox || viewportWidth <= 0 || viewportHeight <= 0) {
    return { x: 0, y: 0, zoom: 1 };
  }

  const contentW = Math.max(1, bbox.maxX - bbox.minX);
  const contentH = Math.max(1, bbox.maxY - bbox.minY);
  const availW = Math.max(40, viewportWidth - padding * 2);
  const availH = Math.max(40, viewportHeight - padding * 2);

  const zoom = Math.min(2.0, Math.max(0.1, Math.min(availW / contentW, availH / contentH)));
  const centerX = (bbox.minX + bbox.maxX) / 2;
  const centerY = (bbox.minY + bbox.maxY) / 2;

  return {
    x: viewportWidth / 2 - centerX * zoom,
    y: viewportHeight / 2 - centerY * zoom,
    zoom,
  };
}

export function distancePointToSegment(
  px: number,
  py: number,
  ax: number,
  ay: number,
  bx: number,
  by: number
): number {
  const dx = bx - ax;
  const dy = by - ay;
  const lenSq = dx * dx + dy * dy;
  if (lenSq === 0) return Math.hypot(px - ax, py - ay);
  const t = Math.max(0, Math.min(1, ((px - ax) * dx + (py - ay) * dy) / lenSq));
  const projX = ax + t * dx;
  const projY = ay + t * dy;
  return Math.hypot(px - projX, py - projY);
}

function segmentsIntersect(
  ax: number,
  ay: number,
  bx: number,
  by: number,
  cx: number,
  cy: number,
  dx: number,
  dy: number
): boolean {
  const ccw = (p1x: number, p1y: number, p2x: number, p2y: number, p3x: number, p3y: number) =>
    (p3y - p1y) * (p2x - p1x) > (p2y - p1y) * (p3x - p1x);
  return (
    ccw(ax, ay, cx, cy, dx, dy) !== ccw(bx, by, cx, cy, dx, dy) &&
    ccw(ax, ay, bx, by, cx, cy) !== ccw(ax, ay, bx, by, dx, dy)
  );
}

function distanceSegmentToSegment(
  ax: number,
  ay: number,
  bx: number,
  by: number,
  cx: number,
  cy: number,
  dx: number,
  dy: number
): number {
  if (segmentsIntersect(ax, ay, bx, by, cx, cy, dx, dy)) return 0;
  return Math.min(
    distancePointToSegment(ax, ay, cx, cy, dx, dy),
    distancePointToSegment(bx, by, cx, cy, dx, dy),
    distancePointToSegment(cx, cy, ax, ay, bx, by),
    distancePointToSegment(dx, dy, ax, ay, bx, by)
  );
}

export function boundsOverlap(a: BBox, b: BBox, margin = 0): boolean {
  return !(
    a.maxX + margin < b.minX ||
    a.minX - margin > b.maxX ||
    a.maxY + margin < b.minY ||
    a.minY - margin > b.maxY
  );
}

export function hitTestSegment(
  el: CanvasElement,
  ax: number,
  ay: number,
  bx: number,
  by: number,
  radius: number
): boolean {
  const segBox: BBox = {
    minX: Math.min(ax, bx),
    minY: Math.min(ay, by),
    maxX: Math.max(ax, bx),
    maxY: Math.max(ay, by),
  };

  if (!boundsOverlap(el.bounds, segBox, radius)) {
    return false;
  }

  if (el.kind === 'stroke') {
    const threshold = radius + el.size * 0.45;
    if (el.points.length === 0) {
      return true;
    }
    if (el.points.length === 1) {
      return distancePointToSegment(el.points[0].x, el.points[0].y, ax, ay, bx, by) <= threshold;
    }
    for (let i = 0; i < el.points.length - 1; i++) {
      const p1 = el.points[i];
      const p2 = el.points[i + 1];
      if (distanceSegmentToSegment(ax, ay, bx, by, p1.x, p1.y, p2.x, p2.y) <= threshold) {
        return true;
      }
    }
    return false;
  }

  if (el.kind === 'shape') {
    const threshold = radius + el.strokeWidth * 0.5;
    if (el.shape === 'line' || el.shape === 'arrow') {
      return distanceSegmentToSegment(ax, ay, bx, by, el.x1, el.y1, el.x2, el.y2) <= threshold;
    }

    const minX = Math.min(el.x1, el.x2);
    const minY = Math.min(el.y1, el.y2);
    const maxX = Math.max(el.x1, el.x2);
    const maxY = Math.max(el.y1, el.y2);

    if (el.shape === 'rect') {
      return (
        distanceSegmentToSegment(ax, ay, bx, by, minX, minY, maxX, minY) <= threshold ||
        distanceSegmentToSegment(ax, ay, bx, by, maxX, minY, maxX, maxY) <= threshold ||
        distanceSegmentToSegment(ax, ay, bx, by, maxX, maxY, minX, maxY) <= threshold ||
        distanceSegmentToSegment(ax, ay, bx, by, minX, maxY, minX, minY) <= threshold
      );
    }

    // Ellipse boundary check by sampling perimeter segments
    const cx = (minX + maxX) / 2;
    const cy = (minY + maxY) / 2;
    const rx = Math.max(1, (maxX - minX) / 2);
    const ry = Math.max(1, (maxY - minY) / 2);
    const steps = 28;
    for (let i = 0; i < steps; i++) {
      const t1 = (i / steps) * Math.PI * 2;
      const t2 = ((i + 1) / steps) * Math.PI * 2;
      const ex1 = cx + rx * Math.cos(t1);
      const ey1 = cy + ry * Math.sin(t1);
      const ex2 = cx + rx * Math.cos(t2);
      const ey2 = cy + ry * Math.sin(t2);
      if (distanceSegmentToSegment(ax, ay, bx, by, ex1, ey1, ex2, ey2) <= threshold) {
        return true;
      }
    }
    return false;
  }

  // Text element: hit anywhere inside its bounding box expanded by radius
  const b = el.bounds;
  const midX = (ax + bx) / 2;
  const midY = (ay + by) / 2;
  return (
    midX >= b.minX - radius &&
    midX <= b.maxX + radius &&
    midY >= b.minY - radius &&
    midY <= b.maxY + radius
  );
}

export function pointInPolygon(px: number, py: number, polygon: Point[]): boolean {
  if (polygon.length < 3) return false;
  let inside = false;
  for (let i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
    const xi = polygon[i].x;
    const yi = polygon[i].y;
    const xj = polygon[j].x;
    const yj = polygon[j].y;

    const intersect =
      yi > py !== yj > py && px < ((xj - xi) * (py - yi)) / (yj - yi + 1e-12) + xi;
    if (intersect) inside = !inside;
  }
  return inside;
}

export function isElementInLasso(el: CanvasElement, polygon: Point[]): boolean {
  if (polygon.length < 3) return false;

  if (el.kind === 'stroke' && el.points.length > 0) {
    let insideCount = 0;
    const step = Math.max(1, Math.floor(el.points.length / 20));
    let sampled = 0;
    for (let i = 0; i < el.points.length; i += step) {
      sampled++;
      if (pointInPolygon(el.points[i].x, el.points[i].y, polygon)) {
        insideCount++;
      }
    }
    return insideCount > sampled * 0.45;
  }

  const cx = (el.bounds.minX + el.bounds.maxX) / 2;
  const cy = (el.bounds.minY + el.bounds.maxY) / 2;
  return (
    pointInPolygon(cx, cy, polygon) ||
    pointInPolygon(el.bounds.minX, el.bounds.minY, polygon) ||
    pointInPolygon(el.bounds.maxX, el.bounds.maxY, polygon)
  );
}

export function translateElement<T extends CanvasElement>(el: T, dx: number, dy: number): T {
  if (el.kind === 'stroke') {
    const next: StrokeElement = {
      ...el,
      points: el.points.map((p) => ({ ...p, x: p.x + dx, y: p.y + dy })),
      bounds: {
        minX: el.bounds.minX + dx,
        minY: el.bounds.minY + dy,
        maxX: el.bounds.maxX + dx,
        maxY: el.bounds.maxY + dy,
      },
    };
    return next as T;
  }

  if (el.kind === 'shape') {
    const next: ShapeElement = {
      ...el,
      x1: el.x1 + dx,
      y1: el.y1 + dy,
      x2: el.x2 + dx,
      y2: el.y2 + dy,
    };
    next.bounds = computeElementBounds(next);
    return next as T;
  }

  const next: TextElement = {
    ...el,
    x: el.x + dx,
    y: el.y + dy,
  };
  next.bounds = computeElementBounds(next);
  return next as T;
}

export function scaleElement<T extends CanvasElement>(
  el: T,
  originX: number,
  originY: number,
  sx: number,
  sy: number
): T {
  if (el.kind === 'stroke') {
    const scaleAvg = Math.max(0.2, (Math.abs(sx) + Math.abs(sy)) / 2);
    const next: StrokeElement = {
      ...el,
      size: round(Math.max(1, el.size * scaleAvg)),
      points: el.points.map((p) => ({
        x: originX + (p.x - originX) * sx,
        y: originY + (p.y - originY) * sy,
        pressure: p.pressure,
      })),
      bounds: el.bounds,
    };
    next.bounds = computeElementBounds(next);
    return next as T;
  }

  if (el.kind === 'shape') {
    const next: ShapeElement = {
      ...el,
      x1: originX + (el.x1 - originX) * sx,
      y1: originY + (el.y1 - originY) * sy,
      x2: originX + (el.x2 - originX) * sx,
      y2: originY + (el.y2 - originY) * sy,
    };
    next.bounds = computeElementBounds(next);
    return next as T;
  }

  const next: TextElement = {
    ...el,
    x: originX + (el.x - originX) * sx,
    y: originY + (el.y - originY) * sy,
    fontSize: Math.max(10, Math.round(el.fontSize * ((Math.abs(sx) + Math.abs(sy)) / 2))),
  };
  next.bounds = computeElementBounds(next);
  return next as T;
}

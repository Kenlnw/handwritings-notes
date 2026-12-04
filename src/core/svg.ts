import {
  computeArrowHeadPath,
  computeElementBounds,
  computeSmoothPolylinePath,
  computeStrokeOutlinePath,
} from './geometry';
import {
  createId,
  type CanvasElement,
  type GuideType,
  type PaperBg,
  type ShapeElement,
  type StrokeElement,
  type StrokePoint,
  type TextElement,
} from '../types/note';

const SVG_NS = 'http://www.w3.org/2000/svg';
const TEXT_FONT_FAMILY =
  "-apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, Helvetica, Arial, sans-serif";

const round1 = (n: number) => Math.round(n * 10) / 10;
const round2 = (n: number) => Math.round(n * 100) / 100;

function escapeXml(str: string): string {
  return str
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&apos;');
}

function encodePoints(points: StrokePoint[]): string {
  return points.map((p) => `${round1(p.x)},${round1(p.y)},${round2(p.pressure)}`).join(';');
}

function decodePoints(raw: string | null): StrokePoint[] {
  if (!raw) return [];
  const pts: StrokePoint[] = [];
  for (const token of raw.split(';')) {
    if (!token) continue;
    const parts = token.split(',');
    const x = Number(parts[0]);
    const y = Number(parts[1]);
    const pressure = parts.length > 2 ? Number(parts[2]) : 0.5;
    if (Number.isFinite(x) && Number.isFinite(y)) {
      pts.push({ x, y, pressure: Number.isFinite(pressure) ? pressure : 0.5 });
    }
  }
  return pts;
}

/**
 * Serializes canvas elements + paper background into a standalone portable SVG document.
 */
export function serializeNoteToSvg(
  elements: CanvasElement[],
  bgColor: PaperBg,
  guide: GuideType
): string {
  const padding = 64;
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

  let vx = 0;
  let vy = 0;
  let vw = 1200;
  let vh = 800;

  if (Number.isFinite(minX)) {
    vx = Math.floor(minX - padding);
    vy = Math.floor(minY - padding);
    vw = Math.max(240, Math.ceil(maxX - minX + padding * 2));
    vh = Math.max(180, Math.ceil(maxY - minY + padding * 2));
  }

  const lines: string[] = [
    `<?xml version="1.0" encoding="UTF-8"?>`,
    `<svg xmlns="${SVG_NS}" viewBox="${vx} ${vy} ${vw} ${vh}" width="${vw}" height="${vh}" data-app="inksvg" data-version="1" data-bg="${escapeXml(bgColor)}" data-guide="${escapeXml(guide)}">`,
    `  <rect data-role="paper" x="${vx}" y="${vy}" width="${vw}" height="${vh}" fill="${escapeXml(bgColor)}" />`,
  ];

  for (const el of elements) {
    if (el.kind === 'stroke') {
      const ptsAttr = el.points.length > 0 ? ` data-pts="${encodePoints(el.points)}"` : '';
      if (el.tool === 'pen') {
        const d = el.rawD ?? computeStrokeOutlinePath(el.points, el.size);
        if (!d) continue;
        lines.push(
          `  <path data-id="${escapeXml(el.id)}" data-kind="pen" data-size="${round2(el.size)}"${ptsAttr} d="${escapeXml(d)}" fill="${escapeXml(el.color)}" />`
        );
      } else {
        const d = el.rawD ?? computeSmoothPolylinePath(el.points);
        if (!d) continue;
        lines.push(
          `  <path data-id="${escapeXml(el.id)}" data-kind="highlighter" data-size="${round2(el.size)}"${ptsAttr} d="${escapeXml(d)}" fill="none" stroke="${escapeXml(el.color)}" stroke-width="${round2(el.size)}" stroke-linecap="round" stroke-linejoin="round" opacity="${round2(el.opacity)}" />`
        );
      }
      continue;
    }

    if (el.kind === 'shape') {
      const x1 = round1(el.x1);
      const y1 = round1(el.y1);
      const x2 = round1(el.x2);
      const y2 = round1(el.y2);
      const sw = round2(el.strokeWidth);

      if (el.shape === 'line') {
        lines.push(
          `  <line data-id="${escapeXml(el.id)}" data-kind="line" x1="${x1}" y1="${y1}" x2="${x2}" y2="${y2}" stroke="${escapeXml(el.color)}" stroke-width="${sw}" stroke-linecap="round" />`
        );
      } else if (el.shape === 'arrow') {
        const headD = computeArrowHeadPath(el.x1, el.y1, el.x2, el.y2, el.strokeWidth);
        lines.push(
          `  <g data-id="${escapeXml(el.id)}" data-kind="arrow" data-x1="${x1}" data-y1="${y1}" data-x2="${x2}" data-y2="${y2}" data-color="${escapeXml(el.color)}" data-sw="${sw}">`
        );
        lines.push(
          `    <line x1="${x1}" y1="${y1}" x2="${x2}" y2="${y2}" stroke="${escapeXml(el.color)}" stroke-width="${sw}" stroke-linecap="round" />`
        );
        if (headD) {
          lines.push(
            `    <path d="${escapeXml(headD)}" fill="none" stroke="${escapeXml(el.color)}" stroke-width="${sw}" stroke-linecap="round" stroke-linejoin="round" />`
          );
        }
        lines.push(`  </g>`);
      } else if (el.shape === 'rect') {
        const rx = round1(Math.min(el.x1, el.x2));
        const ry = round1(Math.min(el.y1, el.y2));
        const rw = round1(Math.abs(el.x2 - el.x1));
        const rh = round1(Math.abs(el.y2 - el.y1));
        lines.push(
          `  <rect data-id="${escapeXml(el.id)}" data-kind="rect" x="${rx}" y="${ry}" width="${rw}" height="${rh}" rx="6" fill="${escapeXml(el.fill)}" stroke="${escapeXml(el.color)}" stroke-width="${sw}" />`
        );
      } else {
        const cx = round1((el.x1 + el.x2) / 2);
        const cy = round1((el.y1 + el.y2) / 2);
        const erx = round1(Math.abs(el.x2 - el.x1) / 2);
        const ery = round1(Math.abs(el.y2 - el.y1) / 2);
        lines.push(
          `  <ellipse data-id="${escapeXml(el.id)}" data-kind="ellipse" cx="${cx}" cy="${cy}" rx="${erx}" ry="${ery}" fill="${escapeXml(el.fill)}" stroke="${escapeXml(el.color)}" stroke-width="${sw}" />`
        );
      }
      continue;
    }

    // Text element: use native <text> + <tspan> so every browser & iPad Quick Look renders cleanly
    const tx = round1(el.x);
    const ty = round1(el.y);
    const fs = round1(el.fontSize);
    const lineHeight = round1(el.fontSize * 1.3);
    const textLines = (el.text || '').split('\n');
    const firstLineY = round1(el.y + el.fontSize);

    lines.push(
      `  <text data-id="${escapeXml(el.id)}" data-kind="text" x="${tx}" y="${ty}" fill="${escapeXml(el.color)}" font-size="${fs}" font-family="${escapeXml(TEXT_FONT_FAMILY)}">`
    );
    textLines.forEach((lineText, idx) => {
      const escaped = lineText.length > 0 ? escapeXml(lineText) : ' ';
      if (idx === 0) {
        lines.push(`    <tspan x="${tx}" y="${firstLineY}">${escaped}</tspan>`);
      } else {
        lines.push(`    <tspan x="${tx}" dy="${lineHeight}">${escaped}</tspan>`);
      }
    });
    lines.push(`  </text>`);
  }

  lines.push('</svg>');
  return lines.join('\n');
}

const VALID_BG: Set<string> = new Set(['#FAF9F6', '#FFFFFF', '#1C1C1E', '#0F172A']);
const VALID_GUIDES: Set<string> = new Set(['none', 'dots', 'grid', 'ruled']);

function parseNum(val: string | null, fallback = 0): number {
  if (val === null) return fallback;
  const n = Number(val);
  return Number.isFinite(n) ? n : fallback;
}

function estimateRawPathBounds(d: string): { minX: number; minY: number; maxX: number; maxY: number } {
  const nums = d.match(/-?\d+(\.\d+)?/g);
  if (!nums || nums.length < 2) {
    return { minX: 0, minY: 0, maxX: 100, maxY: 100 };
  }
  let minX = Infinity;
  let minY = Infinity;
  let maxX = -Infinity;
  let maxY = -Infinity;
  for (let i = 0; i + 1 < nums.length; i += 2) {
    const x = Number(nums[i]);
    const y = Number(nums[i + 1]);
    if (Number.isFinite(x) && Number.isFinite(y)) {
      if (x < minX) minX = x;
      if (y < minY) minY = y;
      if (x > maxX) maxX = x;
      if (y > maxY) maxY = y;
    }
  }
  if (!Number.isFinite(minX)) return { minX: 0, minY: 0, maxX: 100, maxY: 100 };
  return { minX, minY, maxX, maxY };
}

export interface ParsedNote {
  elements: CanvasElement[];
  bgColor: PaperBg;
  guide: GuideType;
}

/**
 * Parses an InkSVG (or general simple SVG) string back into editable canvas elements.
 */
export function parseSvgToNote(svgText: string): ParsedNote {
  const parser = new DOMParser();
  const doc = parser.parseFromString(svgText, 'image/svg+xml');
  const svg = doc.querySelector('svg');

  if (!svg) {
    return { elements: [], bgColor: '#FAF9F6', guide: 'dots' };
  }

  const paperEl = svg.querySelector('rect[data-role="paper"]');
  const rawBg = svg.getAttribute('data-bg') ?? paperEl?.getAttribute('fill') ?? '#FAF9F6';
  const bgColor: PaperBg = VALID_BG.has(rawBg) ? (rawBg as PaperBg) : '#FAF9F6';

  const rawGuide = svg.getAttribute('data-guide') ?? 'dots';
  const guide: GuideType = VALID_GUIDES.has(rawGuide) ? (rawGuide as GuideType) : 'dots';

  const elements: CanvasElement[] = [];

  for (const child of Array.from(svg.children)) {
    const tag = child.tagName.toLowerCase();
    if (child.getAttribute('data-role') === 'paper') continue;

    const id = child.getAttribute('data-id') || createId();
    const kindAttr = child.getAttribute('data-kind');

    if (tag === 'path') {
      const d = child.getAttribute('d') ?? '';
      const pts = decodePoints(child.getAttribute('data-pts'));
      const isHighlighter =
        kindAttr === 'highlighter' ||
        (child.getAttribute('fill') === 'none' && Number(child.getAttribute('opacity') ?? '1') < 1);

      const size = parseNum(
        child.getAttribute('data-size') ?? child.getAttribute('stroke-width'),
        isHighlighter ? 18 : 4
      );
      const color = isHighlighter
        ? child.getAttribute('stroke') ?? '#FDE047'
        : child.getAttribute('fill') && child.getAttribute('fill') !== 'none'
          ? child.getAttribute('fill')!
          : child.getAttribute('stroke') ?? '#1E293B';
      const opacity = parseNum(child.getAttribute('opacity'), isHighlighter ? 0.38 : 1);

      const strokeEl: StrokeElement = {
        id,
        kind: 'stroke',
        tool: isHighlighter ? 'highlighter' : 'pen',
        color,
        size,
        opacity,
        points: pts,
        rawD: pts.length === 0 ? d : undefined,
        bounds: { minX: 0, minY: 0, maxX: 0, maxY: 0 },
      };
      strokeEl.bounds = pts.length > 0 ? computeElementBounds(strokeEl) : estimateRawPathBounds(d);
      elements.push(strokeEl);
      continue;
    }

    if (tag === 'g' && kindAttr === 'arrow') {
      const shapeEl: ShapeElement = {
        id,
        kind: 'shape',
        shape: 'arrow',
        color: child.getAttribute('data-color') ?? '#1E293B',
        strokeWidth: parseNum(child.getAttribute('data-sw'), 3),
        fill: 'none',
        x1: parseNum(child.getAttribute('data-x1')),
        y1: parseNum(child.getAttribute('data-y1')),
        x2: parseNum(child.getAttribute('data-x2')),
        y2: parseNum(child.getAttribute('data-y2')),
        bounds: { minX: 0, minY: 0, maxX: 0, maxY: 0 },
      };
      shapeEl.bounds = computeElementBounds(shapeEl);
      elements.push(shapeEl);
      continue;
    }

    if (tag === 'line') {
      const shapeEl: ShapeElement = {
        id,
        kind: 'shape',
        shape: 'line',
        color: child.getAttribute('stroke') ?? '#1E293B',
        strokeWidth: parseNum(child.getAttribute('stroke-width'), 3),
        fill: 'none',
        x1: parseNum(child.getAttribute('x1')),
        y1: parseNum(child.getAttribute('y1')),
        x2: parseNum(child.getAttribute('x2')),
        y2: parseNum(child.getAttribute('y2')),
        bounds: { minX: 0, minY: 0, maxX: 0, maxY: 0 },
      };
      shapeEl.bounds = computeElementBounds(shapeEl);
      elements.push(shapeEl);
      continue;
    }

    if (tag === 'rect') {
      const x = parseNum(child.getAttribute('x'));
      const y = parseNum(child.getAttribute('y'));
      const w = parseNum(child.getAttribute('width'));
      const h = parseNum(child.getAttribute('height'));
      const shapeEl: ShapeElement = {
        id,
        kind: 'shape',
        shape: 'rect',
        color: child.getAttribute('stroke') ?? '#1E293B',
        strokeWidth: parseNum(child.getAttribute('stroke-width'), 3),
        fill: child.getAttribute('fill') ?? 'none',
        x1: x,
        y1: y,
        x2: x + w,
        y2: y + h,
        bounds: { minX: 0, minY: 0, maxX: 0, maxY: 0 },
      };
      shapeEl.bounds = computeElementBounds(shapeEl);
      elements.push(shapeEl);
      continue;
    }

    if (tag === 'ellipse') {
      const cx = parseNum(child.getAttribute('cx'));
      const cy = parseNum(child.getAttribute('cy'));
      const rx = parseNum(child.getAttribute('rx'));
      const ry = parseNum(child.getAttribute('ry'));
      const shapeEl: ShapeElement = {
        id,
        kind: 'shape',
        shape: 'ellipse',
        color: child.getAttribute('stroke') ?? '#1E293B',
        strokeWidth: parseNum(child.getAttribute('stroke-width'), 3),
        fill: child.getAttribute('fill') ?? 'none',
        x1: cx - rx,
        y1: cy - ry,
        x2: cx + rx,
        y2: cy + ry,
        bounds: { minX: 0, minY: 0, maxX: 0, maxY: 0 },
      };
      shapeEl.bounds = computeElementBounds(shapeEl);
      elements.push(shapeEl);
      continue;
    }

    if (tag === 'text') {
      const fontSize = parseNum(child.getAttribute('font-size'), 22);
      const x = parseNum(child.getAttribute('x'));
      const tspans = Array.from(child.querySelectorAll('tspan'));
      let y = parseNum(child.getAttribute('y'));
      let text = '';
      if (tspans.length > 0) {
        text = tspans.map((t) => t.textContent ?? '').join('\n');
        // Backwards compat if <text> didn't carry top-y directly
        if (child.getAttribute('y') === null && tspans[0].getAttribute('y') !== null) {
          y = parseNum(tspans[0].getAttribute('y')) - fontSize;
        }
      } else {
        text = child.textContent ?? '';
      }
      const textEl: TextElement = {
        id,
        kind: 'text',
        text,
        x,
        y,
        fontSize,
        color: child.getAttribute('fill') ?? '#1E293B',
        bounds: { minX: 0, minY: 0, maxX: 0, maxY: 0 },
      };
      textEl.bounds = computeElementBounds(textEl);
      elements.push(textEl);
    }
  }

  return { elements, bgColor, guide };
}

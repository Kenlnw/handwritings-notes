import { describe, expect, it } from 'vitest';
import { computeElementBounds } from './geometry';
import { parseSvgToNote, serializeNoteToSvg } from './svg';
import type { CanvasElement, ShapeElement, StrokeElement, TextElement } from '../types/note';

describe('SVG serializer & parser', () => {
  it('round-trips strokes, shapes, and multiline unicode text losslessly', () => {
    const pen: StrokeElement = {
      id: 'pen-1',
      kind: 'stroke',
      tool: 'pen',
      color: '#2563EB',
      size: 5,
      opacity: 1,
      points: [
        { x: -120, y: -40, pressure: 0.4 },
        { x: -90, y: -25, pressure: 0.7 },
        { x: -40, y: 10, pressure: 0.6 },
      ],
      bounds: { minX: 0, minY: 0, maxX: 0, maxY: 0 },
    };
    pen.bounds = computeElementBounds(pen);

    const hl: StrokeElement = {
      id: 'hl-1',
      kind: 'stroke',
      tool: 'highlighter',
      color: '#FDE047',
      size: 18,
      opacity: 0.36,
      points: [
        { x: 10, y: 20, pressure: 0.5 },
        { x: 150, y: 24, pressure: 0.5 },
      ],
      bounds: { minX: 0, minY: 0, maxX: 0, maxY: 0 },
    };
    hl.bounds = computeElementBounds(hl);

    const line: ShapeElement = {
      id: 'line-1',
      kind: 'shape',
      shape: 'line',
      color: '#1E293B',
      strokeWidth: 3,
      fill: 'none',
      x1: 0,
      y1: 50,
      x2: 200,
      y2: 50,
      bounds: { minX: 0, minY: 0, maxX: 0, maxY: 0 },
    };
    line.bounds = computeElementBounds(line);

    const arrow: ShapeElement = {
      id: 'arrow-1',
      kind: 'shape',
      shape: 'arrow',
      color: '#DC2626',
      strokeWidth: 3,
      fill: 'none',
      x1: 20,
      y1: 80,
      x2: 240,
      y2: 180,
      bounds: { minX: 0, minY: 0, maxX: 0, maxY: 0 },
    };
    arrow.bounds = computeElementBounds(arrow);

    const rect: ShapeElement = {
      id: 'rect-1',
      kind: 'shape',
      shape: 'rect',
      color: '#16A34A',
      strokeWidth: 2.5,
      fill: '#F0FDF4',
      x1: 300,
      y1: 100,
      x2: 520,
      y2: 220,
      bounds: { minX: 0, minY: 0, maxX: 0, maxY: 0 },
    };
    rect.bounds = computeElementBounds(rect);

    const ellipse: ShapeElement = {
      id: 'ell-1',
      kind: 'shape',
      shape: 'ellipse',
      color: '#9333EA',
      strokeWidth: 2.5,
      fill: 'none',
      x1: 600,
      y1: 120,
      x2: 760,
      y2: 200,
      bounds: { minX: 0, minY: 0, maxX: 0, maxY: 0 },
    };
    ellipse.bounds = computeElementBounds(ellipse);

    const text: TextElement = {
      id: 'txt-1',
      kind: 'text',
      text: 'Ideas & <Mindmap>\n日本語ノート 🧠',
      x: 320,
      y: 130,
      fontSize: 22,
      color: '#0F172A',
      bounds: { minX: 0, minY: 0, maxX: 0, maxY: 0 },
    };
    text.bounds = computeElementBounds(text);

    const elements: CanvasElement[] = [pen, hl, line, arrow, rect, ellipse, text];
    const svg = serializeNoteToSvg(elements, '#1C1C1E', 'grid');

    // Negative coordinates are captured cleanly in viewBox & paper rect
    expect(svg).toContain('viewBox="-188 -108');
    expect(svg).toContain('data-bg="#1C1C1E"');
    expect(svg).toContain('data-guide="grid"');
    expect(svg).not.toContain('<marker');
    expect(svg).not.toContain('<foreignObject');

    const parsed = parseSvgToNote(svg);
    expect(parsed.bgColor).toBe('#1C1C1E');
    expect(parsed.guide).toBe('grid');
    expect(parsed.elements).toHaveLength(7);

    const pPen = parsed.elements[0] as StrokeElement;
    expect(pPen.tool).toBe('pen');
    expect(pPen.points).toHaveLength(3);
    expect(pPen.points[0].x).toBe(-120);

    const pHl = parsed.elements[1] as StrokeElement;
    expect(pHl.tool).toBe('highlighter');
    expect(pHl.opacity).toBeCloseTo(0.36, 2);

    const pArrow = parsed.elements[3] as ShapeElement;
    expect(pArrow.shape).toBe('arrow');
    expect(pArrow.x2).toBe(240);

    const pText = parsed.elements[6] as TextElement;
    expect(pText.text).toBe('Ideas & <Mindmap>\n日本語ノート 🧠');
    expect(pText.fontSize).toBe(22);
  });

  it('serializes and parses an empty canvas cleanly', () => {
    const svg = serializeNoteToSvg([], '#FAF9F6', 'dots');
    expect(svg).toContain('viewBox="0 0 1200 800"');
    const parsed = parseSvgToNote(svg);
    expect(parsed.elements).toEqual([]);
    expect(parsed.bgColor).toBe('#FAF9F6');
    expect(parsed.guide).toBe('dots');
  });

  it('preserves external SVG paths via rawD when no data-pts attribute exists', () => {
    const externalSvg = `
      <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 200">
        <path d="M 10 10 L 100 100 L 180 20 Z" fill="#2563EB" />
      </svg>
    `;
    const parsed = parseSvgToNote(externalSvg);
    expect(parsed.elements).toHaveLength(1);
    const stroke = parsed.elements[0] as StrokeElement;
    expect(stroke.rawD).toBe('M 10 10 L 100 100 L 180 20 Z');
    const reserialized = serializeNoteToSvg(parsed.elements, '#FFFFFF', 'none');
    expect(reserialized).toContain('M 10 10 L 100 100 L 180 20 Z');
  });
});

import { describe, expect, it } from 'vitest';
import {
  computeElementBounds,
  computeFitCamera,
  hitTestSegment,
  isElementInLasso,
  scaleElement,
  translateElement,
} from './geometry';
import type { ShapeElement, StrokeElement, TextElement } from '../types/note';

describe('Geometry utilities', () => {
  it('hitTestSegment detects strokes, shapes, and text accurately', () => {
    const stroke: StrokeElement = {
      id: 's1',
      kind: 'stroke',
      tool: 'pen',
      color: '#000',
      size: 4,
      opacity: 1,
      points: [
        { x: 0, y: 0, pressure: 0.5 },
        { x: 100, y: 0, pressure: 0.5 },
      ],
      bounds: { minX: 0, minY: 0, maxX: 0, maxY: 0 },
    };
    stroke.bounds = computeElementBounds(stroke);

    expect(hitTestSegment(stroke, 50, -5, 50, 5, 6)).toBe(true);
    expect(hitTestSegment(stroke, 50, 40, 50, 60, 6)).toBe(false);

    const arrow: ShapeElement = {
      id: 'a1',
      kind: 'shape',
      shape: 'arrow',
      color: '#000',
      strokeWidth: 3,
      fill: 'none',
      x1: 200,
      y1: 200,
      x2: 300,
      y2: 300,
      bounds: { minX: 0, minY: 0, maxX: 0, maxY: 0 },
    };
    arrow.bounds = computeElementBounds(arrow);

    expect(hitTestSegment(arrow, 245, 255, 255, 245, 8)).toBe(true);
    expect(hitTestSegment(arrow, 0, 0, 10, 10, 8)).toBe(false);

    const text: TextElement = {
      id: 't1',
      kind: 'text',
      text: 'Hello',
      x: 400,
      y: 400,
      fontSize: 20,
      color: '#000',
      bounds: { minX: 0, minY: 0, maxX: 0, maxY: 0 },
    };
    text.bounds = computeElementBounds(text);
    expect(hitTestSegment(text, 410, 410, 412, 412, 5)).toBe(true);
    expect(hitTestSegment(text, 10, 10, 12, 12, 5)).toBe(false);
  });

  it('selects elements inside lasso polygon and translates/scales them', () => {
    const rect: ShapeElement = {
      id: 'r1',
      kind: 'shape',
      shape: 'rect',
      color: '#2563EB',
      strokeWidth: 2,
      fill: 'none',
      x1: 100,
      y1: 100,
      x2: 180,
      y2: 160,
      bounds: { minX: 0, minY: 0, maxX: 0, maxY: 0 },
    };
    rect.bounds = computeElementBounds(rect);

    const lasso = [
      { x: 50, y: 50 },
      { x: 250, y: 50 },
      { x: 250, y: 220 },
      { x: 50, y: 220 },
    ];
    expect(isElementInLasso(rect, lasso)).toBe(true);

    const farLasso = [
      { x: 500, y: 500 },
      { x: 600, y: 500 },
      { x: 600, y: 600 },
    ];
    expect(isElementInLasso(rect, farLasso)).toBe(false);

    const moved = translateElement(rect, 40, -20);
    expect(moved.x1).toBe(140);
    expect(moved.y1).toBe(80);
    expect(moved.bounds.minX).toBeLessThan(140);

    const scaled = scaleElement(rect, 100, 100, 2, 2);
    expect(scaled.x2).toBe(260);
    expect(scaled.y2).toBe(220);
  });

  it('computes centered fit camera for elements', () => {
    const rect: ShapeElement = {
      id: 'r1',
      kind: 'shape',
      shape: 'rect',
      color: '#000',
      strokeWidth: 2,
      fill: 'none',
      x1: 0,
      y1: 0,
      x2: 400,
      y2: 200,
      bounds: { minX: 0, minY: 0, maxX: 400, maxY: 200 },
    };

    const cam = computeFitCamera([rect], 1000, 800, 100);
    expect(cam.zoom).toBe(2);
    // Center of [0..400] is 200 -> mapped to 500 => cam.x = 500 - 200*2 = 100
    expect(cam.x).toBe(100);
    expect(cam.y).toBe(200);
  });
});

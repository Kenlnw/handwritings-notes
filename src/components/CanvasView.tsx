import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  computeElementBounds,
  hitTestSegment,
  isElementInLasso,
  mergeBounds,
  scaleElement,
  translateElement,
} from '../core/geometry';
import { renderCanvas } from '../core/renderer';
import {
  createId,
  isDarkPaper,
  type BBox,
  type Camera,
  type CanvasElement,
  type GuideType,
  type PaperBg,
  type Point,
  type ShapeElement,
  type ShapeKind,
  type StrokeElement,
  type StrokePoint,
  type TextElement,
  type ToolType,
} from '../types/note';

interface CanvasViewProps {
  elements: CanvasElement[];
  camera: Camera;
  bgColor: PaperBg;
  guide: GuideType;
  tool: ToolType;
  color: string;
  strokeSize: number;
  pencilOnly: boolean;
  onCameraChange: (camera: Camera) => void;
  onCommitElements: (next: CanvasElement[]) => void;
  onUndo: () => void;
  onRedo: () => void;
}

type InteractionMode =
  | { kind: 'idle' }
  | { kind: 'pan'; lastX: number; lastY: number }
  | { kind: 'pinch'; lastMidX: number; lastMidY: number; lastDist: number }
  | { kind: 'draw-stroke'; pointerId: number; startedAt: number; draft: StrokeElement }
  | { kind: 'draw-shape'; pointerId: number; startedAt: number; draft: ShapeElement }
  | { kind: 'erase'; pointerId: number; lastWorld: Point; working: CanvasElement[]; changed: boolean }
  | { kind: 'lasso-draw'; pointerId: number; points: Point[] }
  | {
      kind: 'selection-move';
      pointerId: number;
      startWorld: Point;
      baseElements: CanvasElement[];
      workingElements: CanvasElement[];
    }
  | {
      kind: 'selection-scale';
      pointerId: number;
      originX: number;
      originY: number;
      startW: number;
      startH: number;
      corner: 'nw' | 'ne' | 'se' | 'sw';
      baseElements: CanvasElement[];
      workingElements: CanvasElement[];
    };

interface TextEditorState {
  id: string | null;
  worldX: number;
  worldY: number;
  value: string;
  fontSize: number;
  color: string;
}

const MIN_ZOOM = 0.1;
const MAX_ZOOM = 4.0;
const SELECTION_QUICK_COLORS = ['#1E293B', '#2563EB', '#DC2626', '#16A34A', '#9333EA', '#F8FAFC'];

function clampZoom(z: number): number {
  return Math.min(MAX_ZOOM, Math.max(MIN_ZOOM, z));
}

function isShapeTool(tool: ToolType): tool is ShapeKind {
  return tool === 'line' || tool === 'arrow' || tool === 'rect' || tool === 'ellipse';
}

export const CanvasView: React.FC<CanvasViewProps> = ({
  elements,
  camera,
  bgColor,
  guide,
  tool,
  color,
  strokeSize,
  pencilOnly,
  onCameraChange,
  onCommitElements,
  onUndo,
  onRedo,
}) => {
  const containerRef = useRef<HTMLDivElement>(null);
  const canvasRef = useRef<HTMLCanvasElement>(null);
  const textareaRef = useRef<HTMLTextAreaElement>(null);

  const [selectedIds, setSelectedIds] = useState<Set<string>>(new Set());
  const [textEditor, setTextEditor] = useState<TextEditorState | null>(null);
  const [spacePressed, setSpacePressed] = useState(false);

  // Mutable refs for 60-120fps pointer handling without React re-render lag
  const modeRef = useRef<InteractionMode>({ kind: 'idle' });
  const pointersRef = useRef<Map<number, { x: number; y: number; type: string }>>(new Map());
  const draftRef = useRef<CanvasElement | null>(null);
  const workingElementsRef = useRef<CanvasElement[] | null>(null);
  const lassoPointsRef = useRef<Point[]>([]);
  const eraserCursorRef = useRef<Point | null>(null);
  const rafRef = useRef<number | null>(null);

  const latestPropsRef = useRef({
    elements,
    camera,
    bgColor,
    guide,
    tool,
    color,
    strokeSize,
    pencilOnly,
    selectedIds,
    textEditor,
  });
  latestPropsRef.current = {
    elements,
    camera,
    bgColor,
    guide,
    tool,
    color,
    strokeSize,
    pencilOnly,
    selectedIds,
    textEditor,
  };

  // Clear selection when elements no longer contain selected IDs
  useEffect(() => {
    setSelectedIds((prev) => {
      if (prev.size === 0) return prev;
      const valid = new Set(elements.map((e) => e.id));
      let changed = false;
      const next = new Set<string>();
      for (const id of prev) {
        if (valid.has(id)) next.add(id);
        else changed = true;
      }
      return changed ? next : prev;
    });
  }, [elements]);

  const selectionBounds: BBox | null = useMemo(() => {
    if (selectedIds.size === 0) return null;
    const source = workingElementsRef.current ?? elements;
    const selected = source.filter((e) => selectedIds.has(e.id));
    return mergeBounds(selected);
  }, [elements, selectedIds]);

  const scheduleDraw = useCallback(() => {
    if (rafRef.current !== null) return;
    rafRef.current = requestAnimationFrame(() => {
      rafRef.current = null;
      const canvas = canvasRef.current;
      if (!canvas) return;
      const ctx = canvas.getContext('2d');
      if (!ctx) return;

      const dpr = window.devicePixelRatio || 1;
      const width = canvas.width / dpr;
      const height = canvas.height / dpr;
      const p = latestPropsRef.current;
      const activeElements = workingElementsRef.current ?? p.elements;
      const activeSelected = activeElements.filter((e) => p.selectedIds.has(e.id));

      renderCanvas(ctx, width, height, dpr, {
        elements: activeElements,
        draftElement: draftRef.current,
        editingTextId: p.textEditor?.id ?? null,
        camera: p.camera,
        bgColor: p.bgColor,
        guide: p.guide,
        lassoPoints: lassoPointsRef.current,
        selectionBounds: mergeBounds(activeSelected),
        eraserCursor: eraserCursorRef.current,
        eraserRadius: Math.max(10, p.strokeSize * 3) / p.camera.zoom,
      });
    });
  }, []);

  // Resize observer to keep canvas crisp at devicePixelRatio
  useEffect(() => {
    const container = containerRef.current;
    const canvas = canvasRef.current;
    if (!container || !canvas) return;

    const resize = () => {
      const rect = container.getBoundingClientRect();
      const dpr = window.devicePixelRatio || 1;
      canvas.width = Math.max(1, Math.floor(rect.width * dpr));
      canvas.height = Math.max(1, Math.floor(rect.height * dpr));
      canvas.style.width = `${rect.width}px`;
      canvas.style.height = `${rect.height}px`;
      scheduleDraw();
    };

    resize();
    const ro = new ResizeObserver(resize);
    ro.observe(container);
    return () => ro.disconnect();
  }, [scheduleDraw]);

  useEffect(() => {
    scheduleDraw();
  }, [elements, camera, bgColor, guide, selectedIds, textEditor, scheduleDraw]);

  const screenToWorld = useCallback((clientX: number, clientY: number): Point => {
    const canvas = canvasRef.current;
    const rect = canvas?.getBoundingClientRect() ?? { left: 0, top: 0 };
    const { camera: cam } = latestPropsRef.current;
    return {
      x: (clientX - rect.left - cam.x) / cam.zoom,
      y: (clientY - rect.top - cam.y) / cam.zoom,
    };
  }, []);

  const commitTextEditor = useCallback(() => {
    const ed = latestPropsRef.current.textEditor;
    if (!ed) return;
    const trimmed = ed.value.replace(/\s+$/, '');
    const current = latestPropsRef.current.elements;

    if (!trimmed) {
      if (ed.id) {
        onCommitElements(current.filter((el) => el.id !== ed.id));
      }
      setTextEditor(null);
      return;
    }

    if (ed.id) {
      const next = current.map((el) => {
        if (el.id !== ed.id || el.kind !== 'text') return el;
        const updated: TextElement = {
          ...el,
          text: trimmed,
          x: ed.worldX,
          y: ed.worldY,
          fontSize: ed.fontSize,
          color: ed.color,
        };
        updated.bounds = computeElementBounds(updated);
        return updated;
      });
      onCommitElements(next);
    } else {
      const newText: TextElement = {
        id: createId(),
        kind: 'text',
        text: trimmed,
        x: ed.worldX,
        y: ed.worldY,
        fontSize: ed.fontSize,
        color: ed.color,
        bounds: { minX: 0, minY: 0, maxX: 0, maxY: 0 },
      };
      newText.bounds = computeElementBounds(newText);
      onCommitElements([...current, newText]);
    }
    setTextEditor(null);
  }, [onCommitElements]);

  useEffect(() => {
    if (textEditor) {
      requestAnimationFrame(() => textareaRef.current?.focus());
    }
  }, [textEditor]);

  // Keyboard shortcuts (Space pan, Undo/Redo, Delete selection)
  useEffect(() => {
    const onKeyDown = (e: KeyboardEvent) => {
      if (latestPropsRef.current.textEditor) {
        if (e.key === 'Escape') {
          e.preventDefault();
          commitTextEditor();
        }
        return;
      }

      const target = e.target as HTMLElement | null;
      if (target && (target.tagName === 'INPUT' || target.tagName === 'TEXTAREA')) {
        return;
      }

      if (e.code === 'Space') {
        setSpacePressed(true);
      }

      if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'z') {
        e.preventDefault();
        if (e.shiftKey) onRedo();
        else onUndo();
        return;
      }

      if (
        (e.key === 'Backspace' || e.key === 'Delete') &&
        latestPropsRef.current.selectedIds.size > 0
      ) {
        e.preventDefault();
        const sel = latestPropsRef.current.selectedIds;
        onCommitElements(latestPropsRef.current.elements.filter((el) => !sel.has(el.id)));
        setSelectedIds(new Set());
      }
    };

    const onKeyUp = (e: KeyboardEvent) => {
      if (e.code === 'Space') {
        setSpacePressed(false);
      }
    };

    window.addEventListener('keydown', onKeyDown);
    window.addEventListener('keyup', onKeyUp);
    return () => {
      window.removeEventListener('keydown', onKeyDown);
      window.removeEventListener('keyup', onKeyUp);
    };
  }, [commitTextEditor, onCommitElements, onRedo, onUndo]);

  const hitTestSelectionHandle = (
    worldPt: Point,
    b: BBox,
    zoom: number
  ): 'nw' | 'ne' | 'se' | 'sw' | null => {
    const pad = 8 / zoom;
    const x = b.minX - pad;
    const y = b.minY - pad;
    const w = b.maxX - b.minX + pad * 2;
    const h = b.maxY - b.minY + pad * 2;
    const hitR = 16 / zoom;

    const corners: Array<{ key: 'nw' | 'ne' | 'se' | 'sw'; cx: number; cy: number }> = [
      { key: 'nw', cx: x, cy: y },
      { key: 'ne', cx: x + w, cy: y },
      { key: 'se', cx: x + w, cy: y + h },
      { key: 'sw', cx: x, cy: y + h },
    ];
    for (const c of corners) {
      if (Math.hypot(worldPt.x - c.cx, worldPt.y - c.cy) <= hitR) {
        return c.key;
      }
    }
    return null;
  };

  const handlePointerDown = (e: React.PointerEvent<HTMLCanvasElement>) => {
    if (e.button !== 0 && e.button !== 1) return;

    if (latestPropsRef.current.textEditor) {
      commitTextEditor();
      return;
    }

    const canvas = canvasRef.current;
    if (canvas) {
      try {
        canvas.setPointerCapture(e.pointerId);
      } catch {
        // ignore synthetic test pointer errors
      }
    }

    pointersRef.current.set(e.pointerId, {
      x: e.clientX,
      y: e.clientY,
      type: e.pointerType,
    });

    const touchPointers = Array.from(pointersRef.current.values()).filter(
      (pt) => pt.type === 'touch'
    );

    // 2+ fingers -> always switch cleanly to pinch-zoom + 2-finger pan
    if (touchPointers.length >= 2) {
      const prevMode = modeRef.current;
      // Cancel accidental stray single-finger stroke start (<140ms)
      if (
        (prevMode.kind === 'draw-stroke' || prevMode.kind === 'draw-shape') &&
        performance.now() - prevMode.startedAt < 140
      ) {
        draftRef.current = null;
      }
      workingElementsRef.current = null;
      lassoPointsRef.current = [];
      eraserCursorRef.current = null;

      const [p1, p2] = touchPointers;
      modeRef.current = {
        kind: 'pinch',
        lastMidX: (p1.x + p2.x) / 2,
        lastMidY: (p1.y + p2.y) / 2,
        lastDist: Math.max(10, Math.hypot(p2.x - p1.x, p2.y - p1.y)),
      };
      scheduleDraw();
      return;
    }

    const p = latestPropsRef.current;
    const isMiddlePan = e.button === 1;
    const isTouchBlockedByPalmRejection = p.pencilOnly && e.pointerType === 'touch';

    if (p.tool === 'pan' || spacePressed || isMiddlePan || isTouchBlockedByPalmRejection) {
      modeRef.current = { kind: 'pan', lastX: e.clientX, lastY: e.clientY };
      return;
    }

    const worldPt = screenToWorld(e.clientX, e.clientY);

    if (p.tool === 'text') {
      const hitText = [...p.elements]
        .reverse()
        .find(
          (el): el is TextElement =>
            el.kind === 'text' && hitTestSegment(el, worldPt.x, worldPt.y, worldPt.x, worldPt.y, 12 / p.camera.zoom)
        );
      if (hitText) {
        setTextEditor({
          id: hitText.id,
          worldX: hitText.x,
          worldY: hitText.y,
          value: hitText.text,
          fontSize: hitText.fontSize,
          color: hitText.color,
        });
      } else {
        setTextEditor({
          id: null,
          worldX: worldPt.x,
          worldY: worldPt.y,
          value: '',
          fontSize: Math.max(18, Math.round(p.strokeSize * 4.5)),
          color: p.color,
        });
      }
      return;
    }

    if (p.tool === 'lasso') {
      if (p.selectedIds.size > 0) {
        const selectedEls = p.elements.filter((el) => p.selectedIds.has(el.id));
        const b = mergeBounds(selectedEls);
        if (b) {
          const corner = hitTestSelectionHandle(worldPt, b, p.camera.zoom);
          if (corner) {
            const pad = 8 / p.camera.zoom;
            const bx = b.minX - pad;
            const by = b.minY - pad;
            const bw = Math.max(10, b.maxX - b.minX + pad * 2);
            const bh = Math.max(10, b.maxY - b.minY + pad * 2);
            const originX = corner === 'nw' || corner === 'sw' ? bx + bw : bx;
            const originY = corner === 'nw' || corner === 'ne' ? by + bh : by;

            workingElementsRef.current = p.elements;
            modeRef.current = {
              kind: 'selection-scale',
              pointerId: e.pointerId,
              originX,
              originY,
              startW: bw,
              startH: bh,
              corner,
              baseElements: p.elements,
              workingElements: p.elements,
            };
            return;
          }

          const pad = 8 / p.camera.zoom;
          if (
            worldPt.x >= b.minX - pad &&
            worldPt.x <= b.maxX + pad &&
            worldPt.y >= b.minY - pad &&
            worldPt.y <= b.maxY + pad
          ) {
            workingElementsRef.current = p.elements;
            modeRef.current = {
              kind: 'selection-move',
              pointerId: e.pointerId,
              startWorld: worldPt,
              baseElements: p.elements,
              workingElements: p.elements,
            };
            return;
          }
        }
      }

      setSelectedIds(new Set());
      lassoPointsRef.current = [worldPt];
      modeRef.current = {
        kind: 'lasso-draw',
        pointerId: e.pointerId,
        points: [worldPt],
      };
      scheduleDraw();
      return;
    }

    // Deselect when switching to another drawing tool
    if (p.selectedIds.size > 0) {
      setSelectedIds(new Set());
    }

    if (p.tool === 'eraser') {
      const radius = Math.max(10, p.strokeSize * 3) / p.camera.zoom;
      eraserCursorRef.current = worldPt;
      const filtered = p.elements.filter(
        (el) => !hitTestSegment(el, worldPt.x, worldPt.y, worldPt.x, worldPt.y, radius)
      );
      const changed = filtered.length !== p.elements.length;
      workingElementsRef.current = filtered;
      modeRef.current = {
        kind: 'erase',
        pointerId: e.pointerId,
        lastWorld: worldPt,
        working: filtered,
        changed,
      };
      scheduleDraw();
      return;
    }

    if (p.tool === 'pen' || p.tool === 'highlighter') {
      const isHighlighter = p.tool === 'highlighter';
      const pressure = e.pointerType === 'pen' && e.pressure > 0 ? e.pressure : 0.5;
      const size = isHighlighter ? p.strokeSize * 4.5 : p.strokeSize;
      const draft: StrokeElement = {
        id: createId(),
        kind: 'stroke',
        tool: p.tool,
        color: p.color,
        size,
        opacity: isHighlighter ? 0.36 : 1,
        points: [{ x: worldPt.x, y: worldPt.y, pressure }],
        bounds: { minX: worldPt.x, minY: worldPt.y, maxX: worldPt.x, maxY: worldPt.y },
      };
      draftRef.current = draft;
      modeRef.current = {
        kind: 'draw-stroke',
        pointerId: e.pointerId,
        startedAt: performance.now(),
        draft,
      };
      scheduleDraw();
      return;
    }

    if (isShapeTool(p.tool)) {
      const draft: ShapeElement = {
        id: createId(),
        kind: 'shape',
        shape: p.tool,
        color: p.color,
        strokeWidth: Math.max(2, p.strokeSize * 0.75),
        fill: 'none',
        x1: worldPt.x,
        y1: worldPt.y,
        x2: worldPt.x,
        y2: worldPt.y,
        bounds: { minX: worldPt.x, minY: worldPt.y, maxX: worldPt.x, maxY: worldPt.y },
      };
      draftRef.current = draft;
      modeRef.current = {
        kind: 'draw-shape',
        pointerId: e.pointerId,
        startedAt: performance.now(),
        draft,
      };
      scheduleDraw();
    }
  };

  const handlePointerMove = (e: React.PointerEvent<HTMLCanvasElement>) => {
    if (pointersRef.current.has(e.pointerId)) {
      const existing = pointersRef.current.get(e.pointerId)!;
      pointersRef.current.set(e.pointerId, {
        ...existing,
        x: e.clientX,
        y: e.clientY,
      });
    }

    const mode = modeRef.current;
    const p = latestPropsRef.current;

    if (mode.kind === 'pinch') {
      const touchPointers = Array.from(pointersRef.current.values()).filter(
        (pt) => pt.type === 'touch'
      );
      if (touchPointers.length < 2) return;
      const [p1, p2] = touchPointers;
      const midX = (p1.x + p2.x) / 2;
      const midY = (p1.y + p2.y) / 2;
      const dist = Math.max(10, Math.hypot(p2.x - p1.x, p2.y - p1.y));

      const rect = canvasRef.current?.getBoundingClientRect() ?? { left: 0, top: 0 };
      const localMidX = midX - rect.left;
      const localMidY = midY - rect.top;

      const scaleFactor = dist / mode.lastDist;
      const nextZoom = clampZoom(p.camera.zoom * scaleFactor);

      const worldAtMidX = (localMidX - p.camera.x) / p.camera.zoom;
      const worldAtMidY = (localMidY - p.camera.y) / p.camera.zoom;

      const dx = midX - mode.lastMidX;
      const dy = midY - mode.lastMidY;

      mode.lastMidX = midX;
      mode.lastMidY = midY;
      mode.lastDist = dist;

      onCameraChange({
        x: localMidX - worldAtMidX * nextZoom + dx,
        y: localMidY - worldAtMidY * nextZoom + dy,
        zoom: nextZoom,
      });
      return;
    }

    if (mode.kind === 'pan') {
      const dx = e.clientX - mode.lastX;
      const dy = e.clientY - mode.lastY;
      mode.lastX = e.clientX;
      mode.lastY = e.clientY;
      onCameraChange({
        ...p.camera,
        x: p.camera.x + dx,
        y: p.camera.y + dy,
      });
      return;
    }

    if (mode.kind === 'draw-stroke' && mode.pointerId === e.pointerId) {
      const nativeEv = e.nativeEvent as PointerEvent;
      const coalesced =
        typeof nativeEv.getCoalescedEvents === 'function' ? nativeEv.getCoalescedEvents() : null;
      const events = coalesced && coalesced.length > 0 ? coalesced : [nativeEv];
      const minDist = 1.5 / p.camera.zoom;

      for (const ev of events) {
        const w = screenToWorld(ev.clientX, ev.clientY);
        const pts = mode.draft.points;
        const prev = pts[pts.length - 1];
        if (!prev || Math.hypot(w.x - prev.x, w.y - prev.y) >= minDist) {
          const pressure = ev.pointerType === 'pen' && ev.pressure > 0 ? ev.pressure : 0.5;
          pts.push({ x: w.x, y: w.y, pressure });
        }
      }
      mode.draft.bounds = computeElementBounds(mode.draft);
      draftRef.current = mode.draft;
      scheduleDraw();
      return;
    }

    if (mode.kind === 'draw-shape' && mode.pointerId === e.pointerId) {
      const w = screenToWorld(e.clientX, e.clientY);
      let x2 = w.x;
      let y2 = w.y;
      if (e.shiftKey) {
        const dx = x2 - mode.draft.x1;
        const dy = y2 - mode.draft.y1;
        if (mode.draft.shape === 'rect' || mode.draft.shape === 'ellipse') {
          const side = Math.max(Math.abs(dx), Math.abs(dy));
          x2 = mode.draft.x1 + Math.sign(dx || 1) * side;
          y2 = mode.draft.y1 + Math.sign(dy || 1) * side;
        } else {
          // Snap line/arrow to 45 deg increments
          const angle = Math.round(Math.atan2(dy, dx) / (Math.PI / 4)) * (Math.PI / 4);
          const len = Math.hypot(dx, dy);
          x2 = mode.draft.x1 + Math.cos(angle) * len;
          y2 = mode.draft.y1 + Math.sin(angle) * len;
        }
      }
      mode.draft.x2 = x2;
      mode.draft.y2 = y2;
      mode.draft.bounds = computeElementBounds(mode.draft);
      draftRef.current = mode.draft;
      scheduleDraw();
      return;
    }

    if (mode.kind === 'erase' && mode.pointerId === e.pointerId) {
      const w = screenToWorld(e.clientX, e.clientY);
      const radius = Math.max(10, p.strokeSize * 3) / p.camera.zoom;
      eraserCursorRef.current = w;
      const next = mode.working.filter(
        (el) => !hitTestSegment(el, mode.lastWorld.x, mode.lastWorld.y, w.x, w.y, radius)
      );
      if (next.length !== mode.working.length) {
        mode.working = next;
        mode.changed = true;
        workingElementsRef.current = next;
      }
      mode.lastWorld = w;
      scheduleDraw();
      return;
    }

    if (mode.kind === 'lasso-draw' && mode.pointerId === e.pointerId) {
      const w = screenToWorld(e.clientX, e.clientY);
      const last = mode.points[mode.points.length - 1];
      if (!last || Math.hypot(w.x - last.x, w.y - last.y) >= 4 / p.camera.zoom) {
        mode.points.push(w);
        lassoPointsRef.current = mode.points;
        scheduleDraw();
      }
      return;
    }

    if (mode.kind === 'selection-move' && mode.pointerId === e.pointerId) {
      const w = screenToWorld(e.clientX, e.clientY);
      const dx = w.x - mode.startWorld.x;
      const dy = w.y - mode.startWorld.y;
      const next = mode.baseElements.map((el) =>
        p.selectedIds.has(el.id) ? translateElement(el, dx, dy) : el
      );
      mode.workingElements = next;
      workingElementsRef.current = next;
      scheduleDraw();
      return;
    }

    if (mode.kind === 'selection-scale' && mode.pointerId === e.pointerId) {
      const w = screenToWorld(e.clientX, e.clientY);
      const rawDx = w.x - mode.originX;
      const rawDy = w.y - mode.originY;
      const sx =
        mode.corner === 'ne' || mode.corner === 'se'
          ? Math.max(0.15, rawDx / mode.startW)
          : Math.max(0.15, -rawDx / mode.startW);
      const sy =
        mode.corner === 'se' || mode.corner === 'sw'
          ? Math.max(0.15, rawDy / mode.startH)
          : Math.max(0.15, -rawDy / mode.startH);

      const uniform = e.shiftKey ? Math.max(sx, sy) : null;
      const finalSx = uniform ?? sx;
      const finalSy = uniform ?? sy;

      const next = mode.baseElements.map((el) =>
        p.selectedIds.has(el.id)
          ? scaleElement(el, mode.originX, mode.originY, finalSx, finalSy)
          : el
      );
      mode.workingElements = next;
      workingElementsRef.current = next;
      scheduleDraw();
    }
  };

  const handlePointerUpOrCancel = (e: React.PointerEvent<HTMLCanvasElement>) => {
    pointersRef.current.delete(e.pointerId);

    const mode = modeRef.current;
    const p = latestPropsRef.current;

    if (mode.kind === 'pinch') {
      const touchLeft = Array.from(pointersRef.current.values()).filter(
        (pt) => pt.type === 'touch'
      ).length;
      if (touchLeft < 2) {
        modeRef.current = { kind: 'idle' };
      }
      return;
    }

    if (mode.kind === 'pan') {
      modeRef.current = { kind: 'idle' };
      return;
    }

    if (mode.kind === 'draw-stroke' && mode.pointerId === e.pointerId) {
      const finished = mode.draft;
      draftRef.current = null;
      modeRef.current = { kind: 'idle' };

      if (finished.points.length === 1) {
        const pt: StrokePoint = finished.points[0];
        finished.points.push({ x: pt.x + 0.2, y: pt.y + 0.2, pressure: pt.pressure });
      }
      finished.bounds = computeElementBounds(finished);
      onCommitElements([...p.elements, finished]);
      scheduleDraw();
      return;
    }

    if (mode.kind === 'draw-shape' && mode.pointerId === e.pointerId) {
      const finished = mode.draft;
      draftRef.current = null;
      modeRef.current = { kind: 'idle' };

      if (Math.hypot(finished.x2 - finished.x1, finished.y2 - finished.y1) >= 4) {
        finished.bounds = computeElementBounds(finished);
        onCommitElements([...p.elements, finished]);
      }
      scheduleDraw();
      return;
    }

    if (mode.kind === 'erase' && mode.pointerId === e.pointerId) {
      eraserCursorRef.current = null;
      const working = mode.working;
      const changed = mode.changed;
      workingElementsRef.current = null;
      modeRef.current = { kind: 'idle' };
      if (changed) {
        onCommitElements(working);
      }
      scheduleDraw();
      return;
    }

    if (mode.kind === 'lasso-draw' && mode.pointerId === e.pointerId) {
      const poly = mode.points;
      lassoPointsRef.current = [];
      modeRef.current = { kind: 'idle' };

      if (poly.length >= 3) {
        const matched = new Set<string>();
        for (const el of p.elements) {
          if (isElementInLasso(el, poly)) {
            matched.add(el.id);
          }
        }
        setSelectedIds(matched);
      } else if (poly.length > 0) {
        // Tap to select topmost element under tap
        const pt = poly[0];
        const hit = [...p.elements]
          .reverse()
          .find((el) => hitTestSegment(el, pt.x, pt.y, pt.x, pt.y, 10 / p.camera.zoom));
        setSelectedIds(hit ? new Set([hit.id]) : new Set());
      }
      scheduleDraw();
      return;
    }

    if (
      (mode.kind === 'selection-move' || mode.kind === 'selection-scale') &&
      mode.pointerId === e.pointerId
    ) {
      const finalEls = mode.workingElements;
      workingElementsRef.current = null;
      modeRef.current = { kind: 'idle' };
      onCommitElements(finalEls);
      scheduleDraw();
    }
  };

  const handleWheel = (e: React.WheelEvent<HTMLCanvasElement>) => {
    e.preventDefault();
    const { camera: cam } = latestPropsRef.current;

    if (e.ctrlKey || e.metaKey) {
      const rect = canvasRef.current?.getBoundingClientRect() ?? { left: 0, top: 0 };
      const sx = e.clientX - rect.left;
      const sy = e.clientY - rect.top;
      const factor = Math.exp(-e.deltaY * 0.008);
      const nextZoom = clampZoom(cam.zoom * factor);
      const wx = (sx - cam.x) / cam.zoom;
      const wy = (sy - cam.y) / cam.zoom;
      onCameraChange({
        x: sx - wx * nextZoom,
        y: sy - wy * nextZoom,
        zoom: nextZoom,
      });
    } else {
      onCameraChange({
        ...cam,
        x: cam.x - e.deltaX,
        y: cam.y - e.deltaY,
      });
    }
  };

  const recolorSelection = (newColor: string) => {
    const next = elements.map((el) =>
      selectedIds.has(el.id) ? { ...el, color: newColor } : el
    );
    onCommitElements(next);
  };

  const duplicateSelection = () => {
    const copies: CanvasElement[] = [];
    const newIds = new Set<string>();
    for (const el of elements) {
      if (!selectedIds.has(el.id)) continue;
      const cloned = translateElement({ ...el, id: createId() }, 28, 28);
      copies.push(cloned);
      newIds.add(cloned.id);
    }
    if (copies.length > 0) {
      onCommitElements([...elements, ...copies]);
      setSelectedIds(newIds);
    }
  };

  const deleteSelection = () => {
    onCommitElements(elements.filter((el) => !selectedIds.has(el.id)));
    setSelectedIds(new Set());
  };

  // Position of floating mini-bar over lasso selection
  const selectionBarStyle = useMemo(() => {
    if (!selectionBounds || selectedIds.size === 0) return null;
    const screenX =
      ((selectionBounds.minX + selectionBounds.maxX) / 2) * camera.zoom + camera.x;
    const screenY = selectionBounds.minY * camera.zoom + camera.y - 52;
    return {
      left: `${Math.max(120, screenX)}px`,
      top: `${Math.max(78, screenY)}px`,
    };
  }, [selectionBounds, selectedIds.size, camera]);

  const dark = isDarkPaper(bgColor);

  return (
    <div ref={containerRef} className="canvas-container">
      <canvas
        ref={canvasRef}
        className={`ink-canvas ${tool === 'pan' || spacePressed ? 'cursor-grab' : 'cursor-crosshair'}`}
        onPointerDown={handlePointerDown}
        onPointerMove={handlePointerMove}
        onPointerUp={handlePointerUpOrCancel}
        onPointerCancel={handlePointerUpOrCancel}
        onWheel={handleWheel}
        onContextMenu={(e) => e.preventDefault()}
      />

      {selectionBarStyle && (
        <div className="selection-bar" style={selectionBarStyle}>
          {SELECTION_QUICK_COLORS.map((c) => (
            <button
              key={c}
              type="button"
              className="sel-color-dot"
              style={{ backgroundColor: c }}
              title={`Recolor ${c}`}
              onClick={() => recolorSelection(c)}
            />
          ))}
          <span className="sel-divider" />
          <button type="button" className="sel-btn" onClick={duplicateSelection}>
            Duplicate
          </button>
          <button type="button" className="sel-btn sel-btn-danger" onClick={deleteSelection}>
            Delete
          </button>
        </div>
      )}

      {textEditor && (
        <textarea
          ref={textareaRef}
          className="inline-text-editor"
          value={textEditor.value}
          placeholder="Type note or mindmap label..."
          onChange={(e) =>
            setTextEditor((prev) => (prev ? { ...prev, value: e.target.value } : null))
          }
          onBlur={commitTextEditor}
          onKeyDown={(e) => {
            if ((e.metaKey || e.ctrlKey) && e.key === 'Enter') {
              e.preventDefault();
              commitTextEditor();
            } else if (e.key === 'Escape') {
              e.preventDefault();
              commitTextEditor();
            }
          }}
          style={{
            left: `${textEditor.worldX * camera.zoom + camera.x}px`,
            top: `${textEditor.worldY * camera.zoom + camera.y}px`,
            fontSize: `${textEditor.fontSize * camera.zoom}px`,
            lineHeight: 1.3,
            color: textEditor.color,
            background: dark ? 'rgba(28, 28, 30, 0.72)' : 'rgba(255, 255, 255, 0.85)',
          }}
        />
      )}
    </div>
  );
};

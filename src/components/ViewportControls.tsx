import React from 'react';
import { Maximize2, Minus, Plus } from 'lucide-react';

interface ViewportControlsProps {
  zoom: number;
  onZoomIn: () => void;
  onZoomOut: () => void;
  onResetZoom: () => void;
  onFitContent: () => void;
}

export const ViewportControls: React.FC<ViewportControlsProps> = ({
  zoom,
  onZoomIn,
  onZoomOut,
  onResetZoom,
  onFitContent,
}) => {
  return (
    <div className="viewport-controls">
      <button
        type="button"
        className="vp-btn"
        onClick={onZoomOut}
        title="Zoom out"
        aria-label="Zoom out"
      >
        <Minus size={15} />
      </button>
      <button
        type="button"
        className="vp-btn vp-pct"
        onClick={onResetZoom}
        title="Reset zoom to 100%"
      >
        {Math.round(zoom * 100)}%
      </button>
      <button
        type="button"
        className="vp-btn"
        onClick={onZoomIn}
        title="Zoom in"
        aria-label="Zoom in"
      >
        <Plus size={15} />
      </button>
      <span className="vp-sep" />
      <button
        type="button"
        className="vp-btn"
        onClick={onFitContent}
        title="Fit all strokes & mindmap into view"
        aria-label="Fit to content"
      >
        <Maximize2 size={15} />
      </button>
    </div>
  );
};

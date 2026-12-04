import React from 'react';
import {
  ArrowUpRight,
  Circle,
  Eraser,
  Hand,
  Highlighter,
  Lasso,
  Minus,
  Pen,
  Redo2,
  Square,
  Type,
  Undo2,
} from 'lucide-react';
import { isDarkPaper, type PaperBg, type ToolType } from '../types/note';

interface ToolbarProps {
  tool: ToolType;
  color: string;
  strokeSize: number;
  bgColor: PaperBg;
  canUndo: boolean;
  canRedo: boolean;
  onToolChange: (tool: ToolType) => void;
  onColorChange: (color: string) => void;
  onStrokeSizeChange: (size: number) => void;
  onUndo: () => void;
  onRedo: () => void;
}

const LIGHT_COLORS = ['#1E293B', '#2563EB', '#DC2626', '#16A34A', '#9333EA', '#D97706'];
const DARK_COLORS = ['#F8FAFC', '#60A5FA', '#F87171', '#4ADE80', '#C084FC', '#FBBF24'];
const SIZE_PRESETS = [
  { label: 'S', size: 2.5 },
  { label: 'M', size: 4.5 },
  { label: 'L', size: 8 },
  { label: 'XL', size: 13 },
];

export const Toolbar: React.FC<ToolbarProps> = ({
  tool,
  color,
  strokeSize,
  bgColor,
  canUndo,
  canRedo,
  onToolChange,
  onColorChange,
  onStrokeSizeChange,
  onUndo,
  onRedo,
}) => {
  const palette = isDarkPaper(bgColor) ? DARK_COLORS : LIGHT_COLORS;

  const toolItems: Array<{ id: ToolType; title: string; icon: React.ReactNode }> = [
    { id: 'pen', title: 'Pen', icon: <Pen size={18} /> },
    { id: 'highlighter', title: 'Highlighter', icon: <Highlighter size={18} /> },
    { id: 'eraser', title: 'Stroke Eraser', icon: <Eraser size={18} /> },
    { id: 'lasso', title: 'Lasso Select', icon: <Lasso size={18} /> },
    { id: 'line', title: 'Line', icon: <Minus size={18} /> },
    { id: 'arrow', title: 'Arrow', icon: <ArrowUpRight size={18} /> },
    { id: 'rect', title: 'Rectangle', icon: <Square size={18} /> },
    { id: 'ellipse', title: 'Ellipse', icon: <Circle size={18} /> },
    { id: 'text', title: 'Text', icon: <Type size={18} /> },
    { id: 'pan', title: 'Pan Canvas', icon: <Hand size={18} /> },
  ];

  return (
    <div className="floating-toolbar" role="toolbar" aria-label="Drawing tools">
      <div className="toolbar-group">
        {toolItems.map((item) => (
          <button
            key={item.id}
            type="button"
            className={`tool-btn ${tool === item.id ? 'active' : ''}`}
            title={item.title}
            aria-label={item.title}
            onClick={() => onToolChange(item.id)}
          >
            {item.icon}
          </button>
        ))}
      </div>

      <span className="toolbar-sep" />

      <div className="toolbar-group" aria-label="Colors">
        {palette.map((swatch) => (
          <button
            key={swatch}
            type="button"
            className={`color-swatch ${color.toLowerCase() === swatch.toLowerCase() ? 'active' : ''}`}
            style={{ backgroundColor: swatch }}
            title={`Color ${swatch}`}
            aria-label={`Color ${swatch}`}
            onClick={() => onColorChange(swatch)}
          />
        ))}
        <label className="custom-color-wrap" title="Custom color">
          <input
            type="color"
            value={color}
            onChange={(e) => onColorChange(e.target.value)}
            aria-label="Custom color picker"
          />
          <span className="custom-color-ring" style={{ backgroundColor: color }} />
        </label>
      </div>

      <span className="toolbar-sep" />

      <div className="toolbar-group" aria-label="Stroke width">
        {SIZE_PRESETS.map((preset) => (
          <button
            key={preset.label}
            type="button"
            className={`size-btn ${Math.abs(strokeSize - preset.size) < 0.6 ? 'active' : ''}`}
            onClick={() => onStrokeSizeChange(preset.size)}
            title={`Size ${preset.label}`}
          >
            {preset.label}
          </button>
        ))}
      </div>

      <span className="toolbar-sep" />

      <div className="toolbar-group">
        <button
          type="button"
          className="tool-btn"
          disabled={!canUndo}
          onClick={onUndo}
          title="Undo (Ctrl/Cmd+Z)"
          aria-label="Undo"
        >
          <Undo2 size={18} />
        </button>
        <button
          type="button"
          className="tool-btn"
          disabled={!canRedo}
          onClick={onRedo}
          title="Redo (Ctrl/Cmd+Shift+Z)"
          aria-label="Redo"
        >
          <Redo2 size={18} />
        </button>
      </div>
    </div>
  );
};

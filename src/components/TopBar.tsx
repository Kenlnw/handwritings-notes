import React, { useEffect, useState } from 'react';
import {
  CloudUpload,
  Download,
  FileText,
  Palette,
  PanelLeft,
  PenTool,
  RefreshCw,
} from 'lucide-react';
import type { GuideType, PaperBg } from '../types/note';

interface TopBarProps {
  notePath: string;
  isDirty: boolean;
  pencilOnly: boolean;
  bgColor: PaperBg;
  guide: GuideType;
  pendingSyncCount: number;
  isSyncing: boolean;
  onToggleSidebar: () => void;
  onRenameNote: (newPath: string) => void;
  onTogglePencilOnly: () => void;
  onChangeBgColor: (bg: PaperBg) => void;
  onChangeGuide: (guide: GuideType) => void;
  onExportSvg: () => void;
  onSyncNow: () => void;
}

const PAPER_OPTIONS: Array<{ value: PaperBg; label: string }> = [
  { value: '#FAF9F6', label: 'Warm Paper' },
  { value: '#FFFFFF', label: 'Pure White' },
  { value: '#1C1C1E', label: 'Charcoal' },
  { value: '#0F172A', label: 'Midnight' },
];

const GUIDE_OPTIONS: Array<{ value: GuideType; label: string }> = [
  { value: 'dots', label: 'Dots' },
  { value: 'grid', label: 'Grid' },
  { value: 'ruled', label: 'Ruled' },
  { value: 'none', label: 'Blank' },
];

export const TopBar: React.FC<TopBarProps> = ({
  notePath,
  isDirty,
  pencilOnly,
  bgColor,
  guide,
  pendingSyncCount,
  isSyncing,
  onToggleSidebar,
  onRenameNote,
  onTogglePencilOnly,
  onChangeBgColor,
  onChangeGuide,
  onExportSvg,
  onSyncNow,
}) => {
  const [editingTitle, setEditingTitle] = useState(false);
  const [titleDraft, setTitleDraft] = useState(notePath);
  const [paperMenuOpen, setPaperMenuOpen] = useState(false);

  useEffect(() => {
    setTitleDraft(notePath);
    setEditingTitle(false);
  }, [notePath]);

  const commitTitle = () => {
    setEditingTitle(false);
    const trimmed = titleDraft.trim();
    if (trimmed && trimmed !== notePath) {
      onRenameNote(trimmed);
    } else {
      setTitleDraft(notePath);
    }
  };

  return (
    <header className="top-bar">
      <div className="top-left">
        <button
          type="button"
          className="pill-btn icon-only"
          onClick={onToggleSidebar}
          title="Toggle notes sidebar"
          aria-label="Toggle notes sidebar"
        >
          <PanelLeft size={18} />
        </button>

        <div className="note-title-pill">
          <FileText size={15} className="muted-icon" />
          {editingTitle ? (
            <input
              type="text"
              className="title-input"
              value={titleDraft}
              autoFocus
              onChange={(e) => setTitleDraft(e.target.value)}
              onBlur={commitTitle}
              onKeyDown={(e) => {
                if (e.key === 'Enter') commitTitle();
                if (e.key === 'Escape') {
                  setTitleDraft(notePath);
                  setEditingTitle(false);
                }
              }}
            />
          ) : (
            <button
              type="button"
              className="title-display-btn"
              onClick={() => setEditingTitle(true)}
              title="Tap to rename or move note (e.g. Folder/Name.svg)"
            >
              <span>{notePath}</span>
              {isDirty && <span className="dirty-dot" title="Unsynced local changes" />}
            </button>
          )}
        </div>
      </div>

      <div className="top-right">
        <button
          type="button"
          className={`pill-btn ${pencilOnly ? 'pill-active' : ''}`}
          onClick={onTogglePencilOnly}
          title="Palm rejection: Pencil draws, fingers pan & zoom"
        >
          <PenTool size={16} />
          <span className="hide-sm">{pencilOnly ? 'Pencil Only' : 'Touch + Pencil'}</span>
        </button>

        <div className="popover-anchor">
          <button
            type="button"
            className={`pill-btn ${paperMenuOpen ? 'pill-active' : ''}`}
            onClick={() => setPaperMenuOpen((v) => !v)}
            title="Paper background & guide"
          >
            <Palette size={16} />
            <span className="hide-sm">Paper</span>
          </button>

          {paperMenuOpen && (
            <div className="paper-popover" onMouseLeave={() => setPaperMenuOpen(false)}>
              <div className="popover-label">Paper Background (saved in .svg)</div>
              <div className="paper-grid">
                {PAPER_OPTIONS.map((opt) => (
                  <button
                    key={opt.value}
                    type="button"
                    className={`paper-chip ${bgColor === opt.value ? 'active' : ''}`}
                    onClick={() => onChangeBgColor(opt.value)}
                  >
                    <span className="paper-swatch" style={{ backgroundColor: opt.value }} />
                    <span>{opt.label}</span>
                  </button>
                ))}
              </div>

              <div className="popover-label">Canvas Guide</div>
              <div className="guide-row">
                {GUIDE_OPTIONS.map((opt) => (
                  <button
                    key={opt.value}
                    type="button"
                    className={`guide-chip ${guide === opt.value ? 'active' : ''}`}
                    onClick={() => onChangeGuide(opt.value)}
                  >
                    {opt.label}
                  </button>
                ))}
              </div>
            </div>
          )}
        </div>

        <button
          type="button"
          className="pill-btn"
          onClick={onExportSvg}
          title="Export or share portable .svg file"
        >
          <Download size={16} />
          <span className="hide-sm">Export .svg</span>
        </button>

        <button
          type="button"
          className="pill-btn sync-btn"
          disabled={isSyncing}
          onClick={onSyncNow}
          title="Sync with GitHub repository"
        >
          {isSyncing ? <RefreshCw size={16} className="spin" /> : <CloudUpload size={16} />}
          <span>{isSyncing ? 'Syncing...' : 'Sync'}</span>
          {pendingSyncCount > 0 && <span className="sync-badge">{pendingSyncCount}</span>}
        </button>
      </div>
    </header>
  );
};

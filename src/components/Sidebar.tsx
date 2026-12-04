import React, { useMemo, useRef, useState } from 'react';
import {
  ChevronDown,
  ChevronRight,
  FilePlus,
  FileText,
  Folder,
  FolderPlus,
  Search,
  Settings,
  Trash2,
  Upload,
  X,
} from 'lucide-react';
import type { StoredNote } from '../types/note';

interface SidebarProps {
  open: boolean;
  notes: StoredNote[];
  activePath: string;
  lastSyncMessage: string | null;
  onClose: () => void;
  onSelectNote: (path: string) => void;
  onCreateNote: (folder?: string) => void;
  onCreateFolder: (folderName: string) => void;
  onDeleteNote: (path: string) => void;
  onImportFiles: (files: FileList) => void;
  onOpenSyncSettings: () => void;
}

interface TreeNode {
  folders: Map<string, TreeNode>;
  notes: StoredNote[];
}

function buildTree(notes: StoredNote[], extraFolders: string[]): TreeNode {
  const root: TreeNode = { folders: new Map(), notes: [] };

  const ensureFolder = (parts: string[]): TreeNode => {
    let curr = root;
    for (const part of parts) {
      if (!curr.folders.has(part)) {
        curr.folders.set(part, { folders: new Map(), notes: [] });
      }
      curr = curr.folders.get(part)!;
    }
    return curr;
  };

  for (const folder of extraFolders) {
    const parts = folder.split('/').filter(Boolean);
    if (parts.length > 0) ensureFolder(parts);
  }

  for (const note of notes) {
    const parts = note.path.split('/').filter(Boolean);
    const dirParts = parts.slice(0, -1);
    const parent = ensureFolder(dirParts);
    parent.notes.push(note);
  }

  return root;
}

export const Sidebar: React.FC<SidebarProps> = ({
  open,
  notes,
  activePath,
  lastSyncMessage,
  onClose,
  onSelectNote,
  onCreateNote,
  onCreateFolder,
  onDeleteNote,
  onImportFiles,
  onOpenSyncSettings,
}) => {
  const [search, setSearch] = useState('');
  const [collapsed, setCollapsed] = useState<Set<string>>(new Set());
  const [extraFolders, setExtraFolders] = useState<string[]>([]);
  const [newFolderMode, setNewFolderMode] = useState(false);
  const [folderDraft, setFolderDraft] = useState('');
  const fileInputRef = useRef<HTMLInputElement>(null);

  const filteredNotes = useMemo(() => {
    const q = search.trim().toLowerCase();
    if (!q) return notes;
    return notes.filter((n) => n.path.toLowerCase().includes(q));
  }, [notes, search]);

  const tree = useMemo(
    () => buildTree(filteredNotes, search.trim() ? [] : extraFolders),
    [filteredNotes, extraFolders, search]
  );

  const toggleFolder = (folderKey: string) => {
    setCollapsed((prev) => {
      const next = new Set(prev);
      if (next.has(folderKey)) next.delete(folderKey);
      else next.add(folderKey);
      return next;
    });
  };

  const handleAddFolder = () => {
    const clean = folderDraft.trim().replace(/^\/+|\/+$/g, '');
    if (clean) {
      setExtraFolders((prev) => (prev.includes(clean) ? prev : [...prev, clean]));
      onCreateFolder(clean);
    }
    setFolderDraft('');
    setNewFolderMode(false);
  };

  const renderNode = (node: TreeNode, prefix: string, depth: number): React.ReactNode => {
    const folderNames = Array.from(node.folders.keys()).sort((a, b) => a.localeCompare(b));

    return (
      <>
        {folderNames.map((name) => {
          const fullKey = prefix ? `${prefix}/${name}` : name;
          const isCollapsed = collapsed.has(fullKey);
          const child = node.folders.get(name)!;
          return (
            <div key={fullKey}>
              <div
                className="tree-folder-row"
                style={{ paddingLeft: `${12 + depth * 14}px` }}
                onClick={() => toggleFolder(fullKey)}
              >
                {isCollapsed ? <ChevronRight size={14} /> : <ChevronDown size={14} />}
                <Folder size={15} className="folder-icon" />
                <span className="tree-label">{name}</span>
                <button
                  type="button"
                  className="tree-mini-btn"
                  title={`New note in ${fullKey}`}
                  onClick={(e) => {
                    e.stopPropagation();
                    onCreateNote(fullKey);
                  }}
                >
                  <FilePlus size={14} />
                </button>
              </div>
              {!isCollapsed && renderNode(child, fullKey, depth + 1)}
            </div>
          );
        })}

        {node.notes.map((note) => {
          const fileName = note.path.split('/').pop() || note.path;
          const isActive = note.path === activePath;
          return (
            <div
              key={note.path}
              className={`tree-note-row ${isActive ? 'active' : ''}`}
              style={{ paddingLeft: `${26 + depth * 14}px` }}
              onClick={() => onSelectNote(note.path)}
            >
              <FileText size={14} className="note-icon" />
              <span className="tree-label">{fileName.replace(/\.svg$/i, '')}</span>
              {note.localDirty && <span className="dirty-dot" title="Unsynced" />}
              <button
                type="button"
                className="tree-mini-btn danger"
                title="Delete note"
                onClick={(e) => {
                  e.stopPropagation();
                  onDeleteNote(note.path);
                }}
              >
                <Trash2 size={13} />
              </button>
            </div>
          );
        })}
      </>
    );
  };

  if (!open) return null;

  return (
    <aside className="sidebar-drawer" aria-label="Notes browser">
      <div className="sidebar-header">
        <span className="sidebar-brand">InkSVG Notes</span>
        <button
          type="button"
          className="icon-btn"
          onClick={onClose}
          title="Close sidebar"
          aria-label="Close sidebar"
        >
          <X size={18} />
        </button>
      </div>

      <div className="sidebar-actions">
        <button type="button" className="primary-btn" onClick={() => onCreateNote()}>
          <FilePlus size={15} />
          <span>New Note</span>
        </button>
        <button
          type="button"
          className="secondary-btn"
          onClick={() => setNewFolderMode((v) => !v)}
          title="New folder"
        >
          <FolderPlus size={15} />
        </button>
        <button
          type="button"
          className="secondary-btn"
          onClick={() => fileInputRef.current?.click()}
          title="Import .svg file(s)"
        >
          <Upload size={15} />
        </button>
        <input
          ref={fileInputRef}
          type="file"
          accept=".svg,image/svg+xml"
          multiple
          hidden
          onChange={(e) => {
            if (e.target.files && e.target.files.length > 0) {
              onImportFiles(e.target.files);
              e.target.value = '';
            }
          }}
        />
      </div>

      {newFolderMode && (
        <div className="new-folder-box">
          <input
            type="text"
            placeholder="Folder name (e.g. Study/Math)"
            value={folderDraft}
            autoFocus
            onChange={(e) => setFolderDraft(e.target.value)}
            onKeyDown={(e) => {
              if (e.key === 'Enter') handleAddFolder();
              if (e.key === 'Escape') setNewFolderMode(false);
            }}
          />
          <button type="button" className="secondary-btn" onClick={handleAddFolder}>
            Add
          </button>
        </div>
      )}

      <div className="search-box">
        <Search size={14} className="muted-icon" />
        <input
          type="text"
          placeholder="Search notes..."
          value={search}
          onChange={(e) => setSearch(e.target.value)}
        />
      </div>

      <div className="tree-scroll">
        {filteredNotes.length === 0 && extraFolders.length === 0 ? (
          <div className="empty-tree">No matching .svg notes</div>
        ) : (
          renderNode(tree, '', 0)
        )}
      </div>

      <div className="sidebar-footer">
        <button type="button" className="settings-row-btn" onClick={onOpenSyncSettings}>
          <Settings size={15} />
          <span>GitHub Sync Settings</span>
        </button>
        {lastSyncMessage && <div className="sync-status-text">{lastSyncMessage}</div>}
      </div>
    </aside>
  );
};

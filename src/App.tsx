import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { CanvasView } from './components/CanvasView';
import { Sidebar } from './components/Sidebar';
import { SyncSettingsModal } from './components/SyncSettingsModal';
import { Toolbar } from './components/Toolbar';
import { TopBar } from './components/TopBar';
import { ViewportControls } from './components/ViewportControls';
import { exportNoteSvg, readImportedSvgFiles } from './core/fileIO';
import { computeFitCamera } from './core/geometry';
import { syncWithGitHub } from './core/githubSync';
import {
  deleteNoteSoft,
  getNote,
  getSetting,
  hardDeleteNote,
  listNotes,
  normalizeNotePath,
  renameNote,
  saveNote,
  seedWelcomeNoteIfEmpty,
  setSetting,
} from './core/storage';
import { parseSvgToNote, serializeNoteToSvg } from './core/svg';
import {
  isDarkPaper,
  type Camera,
  type CanvasElement,
  type GitHubConfig,
  type GuideType,
  type PaperBg,
  type StoredNote,
  type ToolType,
} from './types/note';

const DEFAULT_GH_CONFIG: GitHubConfig = {
  owner: '',
  repo: '',
  branch: 'main',
  basePath: '',
  token: '',
};

const MAX_HISTORY = 50;

export const App: React.FC = () => {
  const [notes, setNotes] = useState<StoredNote[]>([]);
  const [allNotesIncludingDeleted, setAllNotesIncludingDeleted] = useState<StoredNote[]>([]);
  const [activePath, setActivePath] = useState<string>('');
  const [elements, setElements] = useState<CanvasElement[]>([]);
  const [bgColor, setBgColor] = useState<PaperBg>('#FAF9F6');
  const [guide, setGuide] = useState<GuideType>('dots');
  const [camera, setCamera] = useState<Camera>({ x: 0, y: 0, zoom: 1 });

  const [tool, setTool] = useState<ToolType>('pen');
  const [color, setColor] = useState<string>('#1E293B');
  const [strokeSize, setStrokeSize] = useState<number>(4.5);
  const [pencilOnly, setPencilOnly] = useState<boolean>(true);

  const [sidebarOpen, setSidebarOpen] = useState<boolean>(false);
  const [syncModalOpen, setSyncModalOpen] = useState<boolean>(false);
  const [ghConfig, setGhConfig] = useState<GitHubConfig>(DEFAULT_GH_CONFIG);
  const [isSyncing, setIsSyncing] = useState<boolean>(false);
  const [lastSyncMessage, setLastSyncMessage] = useState<string | null>(null);
  const [toast, setToast] = useState<string | null>(null);

  const [undoStack, setUndoStack] = useState<CanvasElement[][]>([]);
  const [redoStack, setRedoStack] = useState<CanvasElement[][]>([]);

  const saveTimerRef = useRef<number | null>(null);
  const pendingSaveRef = useRef<{
    path: string;
    elements: CanvasElement[];
    bgColor: PaperBg;
    guide: GuideType;
  } | null>(null);

  const showToast = useCallback((msg: string) => {
    setToast(msg);
  }, []);

  useEffect(() => {
    if (!toast) return;
    const t = window.setTimeout(() => setToast(null), 3200);
    return () => window.clearTimeout(t);
  }, [toast]);

  const refreshNotesList = useCallback(async () => {
    const [visible, withDeleted] = await Promise.all([listNotes(false), listNotes(true)]);
    setNotes(visible);
    setAllNotesIncludingDeleted(withDeleted);
    return visible;
  }, []);

  const openNote = useCallback((note: StoredNote) => {
    const parsed = parseSvgToNote(note.svg);
    setActivePath(note.path);
    setElements(parsed.elements);
    setBgColor(note.bgColor ?? parsed.bgColor);
    setGuide(note.guide ?? parsed.guide);
    setColor(isDarkPaper(note.bgColor ?? parsed.bgColor) ? '#F8FAFC' : '#1E293B');
    setUndoStack([]);
    setRedoStack([]);
    setCamera(
      computeFitCamera(parsed.elements, window.innerWidth, window.innerHeight, 90)
    );
    void setSetting('lastActivePath', note.path);
  }, []);

  const flushPendingSave = useCallback(async () => {
    if (saveTimerRef.current !== null) {
      window.clearTimeout(saveTimerRef.current);
      saveTimerRef.current = null;
    }
    const pending = pendingSaveRef.current;
    if (!pending) return;
    pendingSaveRef.current = null;

    const existing = await getNote(pending.path);
    const svg = serializeNoteToSvg(pending.elements, pending.bgColor, pending.guide);
    const updated: StoredNote = {
      path: pending.path,
      svg,
      bgColor: pending.bgColor,
      guide: pending.guide,
      updatedAt: Date.now(),
      remoteSha: existing?.remoteSha ?? null,
      localDirty: true,
      deleted: false,
    };
    await saveNote(updated);
    await refreshNotesList();
  }, [refreshNotesList]);

  const scheduleSave = useCallback(
    (path: string, nextEls: CanvasElement[], nextBg: PaperBg, nextGuide: GuideType) => {
      if (!path) return;
      pendingSaveRef.current = {
        path,
        elements: nextEls,
        bgColor: nextBg,
        guide: nextGuide,
      };
      if (saveTimerRef.current !== null) {
        window.clearTimeout(saveTimerRef.current);
      }
      saveTimerRef.current = window.setTimeout(() => {
        void flushPendingSave();
      }, 300);
    },
    [flushPendingSave]
  );

  // Initial boot: seed welcome mindmap if empty, restore settings & last note
  useEffect(() => {
    let cancelled = false;
    (async () => {
      await seedWelcomeNoteIfEmpty();
      const [visible, savedConfig, savedPencilOnly, lastPath] = await Promise.all([
        refreshNotesList(),
        getSetting<GitHubConfig>('githubConfig'),
        getSetting<boolean>('pencilOnly'),
        getSetting<string>('lastActivePath'),
      ]);

      if (cancelled) return;
      if (savedConfig) setGhConfig(savedConfig);
      if (typeof savedPencilOnly === 'boolean') setPencilOnly(savedPencilOnly);

      const target =
        visible.find((n) => n.path === lastPath) ?? visible[0];
      if (target) {
        openNote(target);
      } else {
        const fresh: StoredNote = {
          path: 'Inbox/Note 1.svg',
          svg: serializeNoteToSvg([], '#FAF9F6', 'dots'),
          bgColor: '#FAF9F6',
          guide: 'dots',
          updatedAt: Date.now(),
          remoteSha: null,
          localDirty: true,
          deleted: false,
        };
        await saveNote(fresh);
        await refreshNotesList();
        openNote(fresh);
      }
    })();

    return () => {
      cancelled = true;
    };
  }, [openNote, refreshNotesList]);

  // Flush pending IndexedDB write when app goes to background on iPad
  useEffect(() => {
    const onVisChange = () => {
      if (document.visibilityState === 'hidden') {
        void flushPendingSave();
      }
    };
    document.addEventListener('visibilitychange', onVisChange);
    return () => document.removeEventListener('visibilitychange', onVisChange);
  }, [flushPendingSave]);

  const commitElements = useCallback(
    (next: CanvasElement[]) => {
      setUndoStack((prev) => [...prev.slice(-(MAX_HISTORY - 1)), elements]);
      setRedoStack([]);
      setElements(next);
      scheduleSave(activePath, next, bgColor, guide);
    },
    [activePath, bgColor, elements, guide, scheduleSave]
  );

  const handleUndo = useCallback(() => {
    if (undoStack.length === 0) return;
    const previous = undoStack[undoStack.length - 1];
    setUndoStack((prev) => prev.slice(0, -1));
    setRedoStack((prev) => [...prev, elements]);
    setElements(previous);
    scheduleSave(activePath, previous, bgColor, guide);
  }, [activePath, bgColor, elements, guide, scheduleSave, undoStack]);

  const handleRedo = useCallback(() => {
    if (redoStack.length === 0) return;
    const next = redoStack[redoStack.length - 1];
    setRedoStack((prev) => prev.slice(0, -1));
    setUndoStack((prev) => [...prev, elements]);
    setElements(next);
    scheduleSave(activePath, next, bgColor, guide);
  }, [activePath, bgColor, elements, guide, redoStack, scheduleSave]);

  const handleSelectNote = async (path: string) => {
    if (path === activePath) {
      if (window.innerWidth < 720) setSidebarOpen(false);
      return;
    }
    await flushPendingSave();
    const note = await getNote(path);
    if (note) {
      openNote(note);
      if (window.innerWidth < 720) setSidebarOpen(false);
    }
  };

  const handleCreateNote = async (folder?: string) => {
    await flushPendingSave();
    const existingSet = new Set(notes.map((n) => n.path));
    const prefix = folder ? `${folder.replace(/^\/+|\/+$/g, '')}/` : '';
    let idx = 1;
    let candidate = `${prefix}Note ${idx}.svg`;
    while (existingSet.has(candidate)) {
      idx++;
      candidate = `${prefix}Note ${idx}.svg`;
    }
    const created: StoredNote = {
      path: candidate,
      svg: serializeNoteToSvg([], '#FAF9F6', 'dots'),
      bgColor: '#FAF9F6',
      guide: 'dots',
      updatedAt: Date.now(),
      remoteSha: null,
      localDirty: true,
      deleted: false,
    };
    await saveNote(created);
    await refreshNotesList();
    openNote(created);
    if (window.innerWidth < 720) setSidebarOpen(false);
  };

  const handleCreateFolder = (folderName: string) => {
    showToast(`Folder "${folderName}" ready — tap + next to it to add a note.`);
  };

  const handleRenameNote = async (rawNewPath: string) => {
    await flushPendingSave();
    const normalized = normalizeNotePath(rawNewPath);
    if (normalized === activePath) return;
    if (notes.some((n) => n.path === normalized)) {
      showToast(`A note named "${normalized}" already exists.`);
      return;
    }
    const renamed = await renameNote(activePath, normalized);
    if (renamed) {
      await refreshNotesList();
      setActivePath(renamed.path);
      void setSetting('lastActivePath', renamed.path);
      showToast(`Renamed to ${renamed.path}`);
    }
  };

  const handleDeleteNote = async (path: string) => {
    if (pendingSaveRef.current?.path === path) {
      pendingSaveRef.current = null;
    }
    await deleteNoteSoft(path);
    const remaining = await refreshNotesList();
    if (path === activePath) {
      if (remaining.length > 0) {
        openNote(remaining[0]);
      } else {
        await handleCreateNote('Inbox');
      }
    }
  };

  const handleImportFiles = async (fileList: FileList) => {
    const imported = await readImportedSvgFiles(fileList);
    if (imported.length === 0) {
      showToast('Please select valid .svg files.');
      return;
    }
    const existing = new Set(notes.map((n) => n.path));
    let lastOpened: StoredNote | null = null;
    for (const item of imported) {
      let path = normalizeNotePath(item.name);
      while (existing.has(path)) {
        path = path.replace(/\.svg$/i, ' (imported).svg');
      }
      existing.add(path);
      const parsed = parseSvgToNote(item.svg);
      const stored: StoredNote = {
        path,
        svg: item.svg,
        bgColor: parsed.bgColor,
        guide: parsed.guide,
        updatedAt: Date.now(),
        remoteSha: null,
        localDirty: true,
        deleted: false,
      };
      await saveNote(stored);
      lastOpened = stored;
    }
    await refreshNotesList();
    if (lastOpened) openNote(lastOpened);
    showToast(`Imported ${imported.length} .svg file(s).`);
  };

  const handleChangeBgColor = (nextBg: PaperBg) => {
    const wasDark = isDarkPaper(bgColor);
    const willBeDark = isDarkPaper(nextBg);
    setBgColor(nextBg);
    if (wasDark !== willBeDark) {
      setColor(willBeDark ? '#F8FAFC' : '#1E293B');
    }
    scheduleSave(activePath, elements, nextBg, guide);
  };

  const handleChangeGuide = (nextGuide: GuideType) => {
    setGuide(nextGuide);
    scheduleSave(activePath, elements, bgColor, nextGuide);
  };

  const handleTogglePencilOnly = () => {
    const next = !pencilOnly;
    setPencilOnly(next);
    void setSetting('pencilOnly', next);
    showToast(next ? 'Pencil Only: fingers pan & zoom' : 'Touch + Pencil: fingers can draw');
  };

  const handleExportSvg = async () => {
    await flushPendingSave();
    const svg = serializeNoteToSvg(elements, bgColor, guide);
    await exportNoteSvg(activePath || 'note.svg', svg);
  };

  const handleSaveSyncSettings = async (cfg: GitHubConfig) => {
    setGhConfig(cfg);
    await setSetting('githubConfig', cfg);
    showToast('GitHub sync settings saved.');
  };

  const handleSyncNow = async () => {
    if (!ghConfig.owner || !ghConfig.repo || !ghConfig.token) {
      setSyncModalOpen(true);
      return;
    }
    setIsSyncing(true);
    try {
      await flushPendingSave();
      const result = await syncWithGitHub(ghConfig, {
        listNotes,
        saveNote,
        hardDeleteNote,
      });
      const updatedNotes = await refreshNotesList();
      const refreshedActive = updatedNotes.find((n) => n.path === activePath);
      if (refreshedActive) {
        const parsed = parseSvgToNote(refreshedActive.svg);
        setElements(parsed.elements);
        setBgColor(refreshedActive.bgColor);
        setGuide(refreshedActive.guide);
      }
      setLastSyncMessage(result.message);
      showToast(result.message);
    } catch (err) {
      const msg = err instanceof Error ? err.message : 'GitHub sync failed.';
      setLastSyncMessage(`Sync failed: ${msg}`);
      showToast(`Sync failed: ${msg}`);
    } finally {
      setIsSyncing(false);
    }
  };

  const activeNote = useMemo(
    () => notes.find((n) => n.path === activePath),
    [notes, activePath]
  );

  const pendingSyncCount = useMemo(
    () => allNotesIncludingDeleted.filter((n) => n.localDirty).length,
    [allNotesIncludingDeleted]
  );

  const zoomAroundCenter = (factor: number) => {
    const cx = window.innerWidth / 2;
    const cy = window.innerHeight / 2;
    const nextZoom = Math.min(4, Math.max(0.1, camera.zoom * factor));
    const wx = (cx - camera.x) / camera.zoom;
    const wy = (cy - camera.y) / camera.zoom;
    setCamera({
      x: cx - wx * nextZoom,
      y: cy - wy * nextZoom,
      zoom: nextZoom,
    });
  };

  return (
    <div className="app-shell">
      <Sidebar
        open={sidebarOpen}
        notes={notes}
        activePath={activePath}
        lastSyncMessage={lastSyncMessage}
        onClose={() => setSidebarOpen(false)}
        onSelectNote={handleSelectNote}
        onCreateNote={handleCreateNote}
        onCreateFolder={handleCreateFolder}
        onDeleteNote={handleDeleteNote}
        onImportFiles={handleImportFiles}
        onOpenSyncSettings={() => setSyncModalOpen(true)}
      />

      <main className="workspace-area">
        <TopBar
          notePath={activePath || 'Untitled.svg'}
          isDirty={Boolean(activeNote?.localDirty || pendingSaveRef.current)}
          pencilOnly={pencilOnly}
          bgColor={bgColor}
          guide={guide}
          pendingSyncCount={pendingSyncCount}
          isSyncing={isSyncing}
          onToggleSidebar={() => setSidebarOpen((v) => !v)}
          onRenameNote={handleRenameNote}
          onTogglePencilOnly={handleTogglePencilOnly}
          onChangeBgColor={handleChangeBgColor}
          onChangeGuide={handleChangeGuide}
          onExportSvg={handleExportSvg}
          onSyncNow={handleSyncNow}
        />

        <CanvasView
          elements={elements}
          camera={camera}
          bgColor={bgColor}
          guide={guide}
          tool={tool}
          color={color}
          strokeSize={strokeSize}
          pencilOnly={pencilOnly}
          onCameraChange={setCamera}
          onCommitElements={commitElements}
          onUndo={handleUndo}
          onRedo={handleRedo}
        />

        <Toolbar
          tool={tool}
          color={color}
          strokeSize={strokeSize}
          bgColor={bgColor}
          canUndo={undoStack.length > 0}
          canRedo={redoStack.length > 0}
          onToolChange={setTool}
          onColorChange={setColor}
          onStrokeSizeChange={setStrokeSize}
          onUndo={handleUndo}
          onRedo={handleRedo}
        />

        <ViewportControls
          zoom={camera.zoom}
          onZoomIn={() => zoomAroundCenter(1.25)}
          onZoomOut={() => zoomAroundCenter(0.8)}
          onResetZoom={() => {
            const cx = window.innerWidth / 2;
            const cy = window.innerHeight / 2;
            const wx = (cx - camera.x) / camera.zoom;
            const wy = (cy - camera.y) / camera.zoom;
            setCamera({ x: cx - wx, y: cy - wy, zoom: 1 });
          }}
          onFitContent={() =>
            setCamera(computeFitCamera(elements, window.innerWidth, window.innerHeight, 80))
          }
        />
      </main>

      <SyncSettingsModal
        open={syncModalOpen}
        config={ghConfig}
        onClose={() => setSyncModalOpen(false)}
        onSave={handleSaveSyncSettings}
      />

      {toast && <div className="toast-banner">{toast}</div>}
    </div>
  );
};

export default App;

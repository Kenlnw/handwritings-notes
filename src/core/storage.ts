import { computeElementBounds } from './geometry';
import { serializeNoteToSvg } from './svg';
import type { CanvasElement, ShapeElement, StoredNote, TextElement } from '../types/note';

const DB_NAME = 'inksvg-db';
const DB_VERSION = 1;
const STORE_NOTES = 'notes';
const STORE_SETTINGS = 'settings';

let dbPromise: Promise<IDBDatabase> | null = null;

export function openDb(): Promise<IDBDatabase> {
  if (dbPromise) return dbPromise;
  dbPromise = new Promise((resolve, reject) => {
    const req = indexedDB.open(DB_NAME, DB_VERSION);
    req.onupgradeneeded = () => {
      const db = req.result;
      if (!db.objectStoreNames.contains(STORE_NOTES)) {
        db.createObjectStore(STORE_NOTES, { keyPath: 'path' });
      }
      if (!db.objectStoreNames.contains(STORE_SETTINGS)) {
        db.createObjectStore(STORE_SETTINGS, { keyPath: 'key' });
      }
    };
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(req.error);
  });
  return dbPromise;
}

function reqPromise<T>(req: IDBRequest<T>): Promise<T> {
  return new Promise((resolve, reject) => {
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(req.error);
  });
}

function txDone(tx: IDBTransaction): Promise<void> {
  return new Promise((resolve, reject) => {
    tx.oncomplete = () => resolve();
    tx.onerror = () => reject(tx.error);
    tx.onabort = () => reject(tx.error);
  });
}

export async function listNotes(includeDeleted = false): Promise<StoredNote[]> {
  const db = await openDb();
  const tx = db.transaction(STORE_NOTES, 'readonly');
  const all = await reqPromise(tx.objectStore(STORE_NOTES).getAll() as IDBRequest<StoredNote[]>);
  return all
    .filter((n) => includeDeleted || !n.deleted)
    .sort((a, b) => a.path.localeCompare(b.path));
}

export async function getNote(path: string): Promise<StoredNote | undefined> {
  const db = await openDb();
  const tx = db.transaction(STORE_NOTES, 'readonly');
  return reqPromise(tx.objectStore(STORE_NOTES).get(path) as IDBRequest<StoredNote | undefined>);
}

export async function saveNote(note: StoredNote): Promise<void> {
  const db = await openDb();
  const tx = db.transaction(STORE_NOTES, 'readwrite');
  tx.objectStore(STORE_NOTES).put(note);
  await txDone(tx);
}

export async function hardDeleteNote(path: string): Promise<void> {
  const db = await openDb();
  const tx = db.transaction(STORE_NOTES, 'readwrite');
  tx.objectStore(STORE_NOTES).delete(path);
  await txDone(tx);
}

/**
 * Soft-deletes synced notes (keeping a tombstone for the next GitHub Sync),
 * or hard-deletes notes that have never been synced remotely.
 */
export async function deleteNoteSoft(path: string): Promise<void> {
  const existing = await getNote(path);
  if (!existing) return;
  if (!existing.remoteSha) {
    await hardDeleteNote(path);
    return;
  }
  await saveNote({
    ...existing,
    deleted: true,
    localDirty: true,
    updatedAt: Date.now(),
  });
}

export async function renameNote(oldPath: string, newPath: string): Promise<StoredNote | null> {
  const normalizedOld = normalizeNotePath(oldPath);
  const normalizedNew = normalizeNotePath(newPath);
  if (normalizedOld === normalizedNew) return (await getNote(normalizedOld)) ?? null;

  const existing = await getNote(normalizedOld);
  if (!existing || existing.deleted) return null;

  const renamed: StoredNote = {
    ...existing,
    path: normalizedNew,
    remoteSha: null,
    localDirty: true,
    deleted: false,
    updatedAt: Date.now(),
  };

  await saveNote(renamed);
  await deleteNoteSoft(normalizedOld);
  return renamed;
}

export async function getSetting<T>(key: string): Promise<T | undefined> {
  const db = await openDb();
  const tx = db.transaction(STORE_SETTINGS, 'readonly');
  const row = await reqPromise(
    tx.objectStore(STORE_SETTINGS).get(key) as IDBRequest<{ key: string; value: T } | undefined>
  );
  return row?.value;
}

export async function setSetting<T>(key: string, value: T): Promise<void> {
  const db = await openDb();
  const tx = db.transaction(STORE_SETTINGS, 'readwrite');
  tx.objectStore(STORE_SETTINGS).put({ key, value });
  await txDone(tx);
}

export function normalizeNotePath(rawPath: string): string {
  const cleaned = rawPath
    .replace(/\\/g, '/')
    .split('/')
    .map((s) => s.trim())
    .filter((s) => s.length > 0 && s !== '.' && s !== '..')
    .join('/');
  if (!cleaned) return 'Untitled.svg';
  return cleaned.toLowerCase().endsWith('.svg') ? cleaned : `${cleaned}.svg`;
}

export async function seedWelcomeNoteIfEmpty(): Promise<StoredNote | null> {
  const alreadySeeded = await getSetting<boolean>('welcomeSeeded');
  const notes = await listNotes(true);
  if (alreadySeeded || notes.length > 0) return null;

  const makeShape = (
    id: string,
    shape: ShapeElement['shape'],
    x1: number,
    y1: number,
    x2: number,
    y2: number,
    color: string,
    fill = 'none'
  ): ShapeElement => {
    const el: ShapeElement = {
      id,
      kind: 'shape',
      shape,
      color,
      strokeWidth: 2.5,
      fill,
      x1,
      y1,
      x2,
      y2,
      bounds: { minX: 0, minY: 0, maxX: 0, maxY: 0 },
    };
    el.bounds = computeElementBounds(el);
    return el;
  };

  const makeText = (
    id: string,
    text: string,
    x: number,
    y: number,
    fontSize: number,
    color: string
  ): TextElement => {
    const el: TextElement = {
      id,
      kind: 'text',
      text,
      x,
      y,
      fontSize,
      color,
      bounds: { minX: 0, minY: 0, maxX: 0, maxY: 0 },
    };
    el.bounds = computeElementBounds(el);
    return el;
  };

  const elements: CanvasElement[] = [
    makeShape('w-center', 'rect', 360, 250, 620, 340, '#2563EB', '#EFF6FF'),
    makeText('w-title', 'InkSVG Mindmap', 392, 280, 24, '#1E3A8A'),

    makeShape('w-arr1', 'arrow', 360, 295, 220, 210, '#64748B'),
    makeShape('w-box1', 'ellipse', 40, 150, 225, 235, '#0F766E', '#F0FDFA'),
    makeText('w-t1', 'Pure .svg\nEverywhere', 78, 170, 18, '#115E59'),

    makeShape('w-arr2', 'arrow', 620, 295, 760, 210, '#64748B'),
    makeShape('w-box2', 'ellipse', 755, 150, 965, 235, '#9333EA', '#FAF5FF'),
    makeText('w-t2', 'Infinite\nCanvas', 820, 170, 18, '#6B21A8'),

    makeShape('w-arr3', 'arrow', 490, 340, 490, 445, '#64748B'),
    makeShape('w-box3', 'rect', 330, 448, 650, 528, '#D97706', '#FFFBEB'),
    makeText('w-t3', 'Pinch to zoom • Pencil draws', 360, 474, 18, '#92400E'),
  ];

  const welcome: StoredNote = {
    path: 'Inbox/Welcome Mindmap.svg',
    svg: serializeNoteToSvg(elements, '#FAF9F6', 'dots'),
    bgColor: '#FAF9F6',
    guide: 'dots',
    updatedAt: Date.now(),
    remoteSha: null,
    localDirty: true,
    deleted: false,
  };

  await saveNote(welcome);
  await setSetting('welcomeSeeded', true);
  return welcome;
}

import { parseSvgToNote } from './svg';
import type { GitHubConfig, StoredNote } from '../types/note';

export interface SyncStoreApi {
  listNotes: (includeDeleted?: boolean) => Promise<StoredNote[]>;
  saveNote: (note: StoredNote) => Promise<void>;
  hardDeleteNote: (path: string) => Promise<void>;
}

export interface SyncResult {
  pulled: number;
  pushed: number;
  deleted: number;
  conflicts: number;
  message: string;
}

interface GitTreeItem {
  path: string;
  mode: string;
  type: 'blob' | 'tree' | 'commit';
  sha: string;
}

const API_BASE = 'https://api.github.com';

function normalizeBasePath(basePath: string): string {
  return basePath
    .replace(/\\/g, '/')
    .split('/')
    .map((s) => s.trim())
    .filter(Boolean)
    .join('/');
}

function toRepoPath(notePath: string, basePath: string): string {
  const cleanNote = notePath.replace(/^\/+/, '');
  return basePath ? `${basePath}/${cleanNote}` : cleanNote;
}

function toNotePath(repoPath: string, basePath: string): string | null {
  if (!repoPath.toLowerCase().endsWith('.svg')) return null;
  if (!basePath) return repoPath;
  const prefix = `${basePath}/`;
  if (!repoPath.startsWith(prefix)) return null;
  return repoPath.slice(prefix.length);
}

/**
 * Decodes GitHub base64 blob content safely as UTF-8.
 */
export function decodeBase64Utf8(b64: string): string {
  const clean = b64.replace(/\s+/g, '');
  const binary = atob(clean);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) {
    bytes[i] = binary.charCodeAt(i);
  }
  return new TextDecoder('utf-8').decode(bytes);
}

function buildConflictPath(notePath: string, now = new Date()): string {
  const pad = (n: number) => String(n).padStart(2, '0');
  const stamp = `${now.getFullYear()}-${pad(now.getMonth() + 1)}-${pad(now.getDate())} ${pad(now.getHours())}-${pad(now.getMinutes())}`;
  const lastSlash = notePath.lastIndexOf('/');
  const dir = lastSlash >= 0 ? notePath.slice(0, lastSlash + 1) : '';
  const file = lastSlash >= 0 ? notePath.slice(lastSlash + 1) : notePath;
  const stem = file.toLowerCase().endsWith('.svg') ? file.slice(0, -4) : file;
  return `${dir}${stem} (conflict ${stamp}).svg`;
}

async function ghFetch<T>(
  fetchImpl: typeof fetch,
  config: GitHubConfig,
  endpoint: string,
  init?: RequestInit
): Promise<{ status: number; data: T }> {
  const res = await fetchImpl(`${API_BASE}${endpoint}`, {
    ...init,
    headers: {
      Accept: 'application/vnd.github+json',
      Authorization: `Bearer ${config.token.trim()}`,
      'X-GitHub-Api-Version': '2022-11-28',
      ...(init?.body ? { 'Content-Type': 'application/json' } : {}),
      ...init?.headers,
    },
  });

  const text = await res.text();
  let data = {} as T;
  if (text) {
    try {
      data = JSON.parse(text) as T;
    } catch {
      // ignore non-JSON body
    }
  }

  if (!res.ok) {
    const msg =
      (data as { message?: string })?.message || `GitHub API error (${res.status})`;
    const err = new Error(msg) as Error & { status?: number };
    err.status = res.status;
    throw err;
  }

  return { status: res.status, data };
}

export async function testGitHubConnection(
  config: GitHubConfig,
  fetchImpl: typeof fetch = fetch
): Promise<{ ok: boolean; message: string }> {
  const owner = config.owner.trim();
  const repo = config.repo.trim();
  const branch = config.branch.trim() || 'main';
  if (!owner || !repo || !config.token.trim()) {
    return { ok: false, message: 'Owner, repo, and token are required.' };
  }

  try {
    const { data: repoData } = await ghFetch<{ private: boolean; full_name: string }>(
      fetchImpl,
      config,
      `/repos/${encodeURIComponent(owner)}/${encodeURIComponent(repo)}`
    );

    try {
      await ghFetch<{ object: { sha: string } }>(
        fetchImpl,
        config,
        `/repos/${encodeURIComponent(owner)}/${encodeURIComponent(repo)}/git/ref/heads/${encodeURIComponent(branch)}`
      );
      return {
        ok: true,
        message: `Connected to ${repoData.full_name} (${branch}).`,
      };
    } catch (err) {
      const status = (err as { status?: number }).status;
      if (status === 404 || status === 409) {
        return {
          ok: true,
          message: `Connected to ${repoData.full_name}. Branch "${branch}" does not exist yet — first sync will initialize it if the repo has a root commit, or create a README in GitHub first.`,
        };
      }
      throw err;
    }
  } catch (err) {
    return {
      ok: false,
      message: err instanceof Error ? err.message : 'Connection failed.',
    };
  }
}

export async function syncWithGitHub(
  config: GitHubConfig,
  store: SyncStoreApi,
  fetchImpl: typeof fetch = fetch
): Promise<SyncResult> {
  const owner = config.owner.trim();
  const repo = config.repo.trim();
  const branch = config.branch.trim() || 'main';
  const basePath = normalizeBasePath(config.basePath || '');

  if (!owner || !repo || !config.token.trim()) {
    throw new Error('GitHub sync is not configured. Open Settings to enter repo & token.');
  }

  const repoPrefix = `/repos/${encodeURIComponent(owner)}/${encodeURIComponent(repo)}`;

  // 1. Fetch branch ref -> commit -> recursive tree
  const { data: refData } = await ghFetch<{ object: { sha: string } }>(
    fetchImpl,
    config,
    `${repoPrefix}/git/ref/heads/${encodeURIComponent(branch)}`
  );
  const headCommitSha = refData.object.sha;

  const { data: commitData } = await ghFetch<{ tree: { sha: string } }>(
    fetchImpl,
    config,
    `${repoPrefix}/git/commits/${headCommitSha}`
  );
  const baseTreeSha = commitData.tree.sha;

  const { data: treeData } = await ghFetch<{ tree: GitTreeItem[] }>(
    fetchImpl,
    config,
    `${repoPrefix}/git/trees/${baseTreeSha}?recursive=1`
  );

  const remoteNotes = new Map<string, GitTreeItem>();
  for (const item of treeData.tree) {
    if (item.type !== 'blob') continue;
    const notePath = toNotePath(item.path, basePath);
    if (notePath) {
      remoteNotes.set(notePath, item);
    }
  }

  // 2. Diff local vs remote
  const allLocal = await store.listNotes(true);
  const localMap = new Map<string, StoredNote>();
  for (const n of allLocal) {
    localMap.set(n.path, n);
  }

  let pulled = 0;
  let conflicts = 0;
  let deleted = 0;

  const pullBlobText = async (sha: string): Promise<string> => {
    const { data: blob } = await ghFetch<{ content: string; encoding: string }>(
      fetchImpl,
      config,
      `${repoPrefix}/git/blobs/${sha}`
    );
    return blob.encoding === 'base64' ? decodeBase64Utf8(blob.content) : blob.content;
  };

  // Process remote entries
  for (const [notePath, remoteItem] of remoteNotes.entries()) {
    const local = localMap.get(notePath);

    if (!local) {
      // Remote-only note -> pull
      const svg = await pullBlobText(remoteItem.sha);
      const parsed = parseSvgToNote(svg);
      const pulledNote: StoredNote = {
        path: notePath,
        svg,
        bgColor: parsed.bgColor,
        guide: parsed.guide,
        updatedAt: Date.now(),
        remoteSha: remoteItem.sha,
        localDirty: false,
        deleted: false,
      };
      await store.saveNote(pulledNote);
      localMap.set(notePath, pulledNote);
      pulled++;
      continue;
    }

    if (!local.localDirty && local.remoteSha !== remoteItem.sha) {
      // Clean local note updated remotely -> pull new version
      const svg = await pullBlobText(remoteItem.sha);
      const parsed = parseSvgToNote(svg);
      const updated: StoredNote = {
        path: notePath,
        svg,
        bgColor: parsed.bgColor,
        guide: parsed.guide,
        updatedAt: Date.now(),
        remoteSha: remoteItem.sha,
        localDirty: false,
        deleted: false,
      };
      await store.saveNote(updated);
      localMap.set(notePath, updated);
      pulled++;
      continue;
    }

    if (local.localDirty && local.remoteSha !== remoteItem.sha) {
      // Both sides changed (or created independently with same path) -> preserve both
      const svg = await pullBlobText(remoteItem.sha);
      const parsed = parseSvgToNote(svg);

      if (!local.deleted) {
        let conflictPath = buildConflictPath(notePath);
        while (localMap.has(conflictPath) || remoteNotes.has(conflictPath)) {
          conflictPath = buildConflictPath(conflictPath);
        }
        const conflictNote: StoredNote = {
          ...local,
          path: conflictPath,
          remoteSha: null,
          localDirty: true,
          deleted: false,
        };
        await store.saveNote(conflictNote);
        localMap.set(conflictPath, conflictNote);
        conflicts++;
      }

      const remoteWinner: StoredNote = {
        path: notePath,
        svg,
        bgColor: parsed.bgColor,
        guide: parsed.guide,
        updatedAt: Date.now(),
        remoteSha: remoteItem.sha,
        localDirty: false,
        deleted: false,
      };
      await store.saveNote(remoteWinner);
      localMap.set(notePath, remoteWinner);
      pulled++;
    }
  }

  // Clean local notes that were deleted remotely
  for (const local of Array.from(localMap.values())) {
    if (!local.localDirty && local.remoteSha && !remoteNotes.has(local.path)) {
      await store.hardDeleteNote(local.path);
      localMap.delete(local.path);
      deleted++;
    }
  }

  // 3. Batch push dirty/new/deleted local notes in a single commit
  const toPush: StoredNote[] = [];
  const toDeleteRemote: StoredNote[] = [];

  for (const local of localMap.values()) {
    if (!local.localDirty) continue;
    if (local.deleted) {
      if (remoteNotes.has(local.path)) {
        toDeleteRemote.push(local);
      } else {
        await store.hardDeleteNote(local.path);
      }
    } else {
      toPush.push(local);
    }
  }

  let pushed = 0;

  if (toPush.length > 0 || toDeleteRemote.length > 0) {
    const treeEntries: Array<{
      path: string;
      mode: '100644';
      type: 'blob';
      sha: string | null;
    }> = [];

    const pushedShas = new Map<string, string>();

    for (const note of toPush) {
      const { data: createdBlob } = await ghFetch<{ sha: string }>(
        fetchImpl,
        config,
        `${repoPrefix}/git/blobs`,
        {
          method: 'POST',
          body: JSON.stringify({
            content: note.svg,
            encoding: 'utf-8',
          }),
        }
      );
      pushedShas.set(note.path, createdBlob.sha);
      treeEntries.push({
        path: toRepoPath(note.path, basePath),
        mode: '100644',
        type: 'blob',
        sha: createdBlob.sha,
      });
    }

    for (const delNote of toDeleteRemote) {
      treeEntries.push({
        path: toRepoPath(delNote.path, basePath),
        mode: '100644',
        type: 'blob',
        sha: null,
      });
    }

    const { data: newTree } = await ghFetch<{ sha: string }>(
      fetchImpl,
      config,
      `${repoPrefix}/git/trees`,
      {
        method: 'POST',
        body: JSON.stringify({
          base_tree: baseTreeSha,
          tree: treeEntries,
        }),
      }
    );

    const summaryParts: string[] = [];
    if (toPush.length > 0) summaryParts.push(`~${toPush.length}`);
    if (toDeleteRemote.length > 0) summaryParts.push(`-${toDeleteRemote.length}`);

    const { data: newCommit } = await ghFetch<{ sha: string }>(
      fetchImpl,
      config,
      `${repoPrefix}/git/commits`,
      {
        method: 'POST',
        body: JSON.stringify({
          message: `Sync InkSVG notes (${summaryParts.join(' ')})`,
          tree: newTree.sha,
          parents: [headCommitSha],
        }),
      }
    );

    await ghFetch(
      fetchImpl,
      config,
      `${repoPrefix}/git/refs/heads/${encodeURIComponent(branch)}`,
      {
        method: 'PATCH',
        body: JSON.stringify({ sha: newCommit.sha, force: false }),
      }
    );

    for (const note of toPush) {
      await store.saveNote({
        ...note,
        remoteSha: pushedShas.get(note.path) ?? note.remoteSha,
        localDirty: false,
        deleted: false,
      });
      pushed++;
    }

    for (const delNote of toDeleteRemote) {
      await store.hardDeleteNote(delNote.path);
      deleted++;
    }
  }

  const msgParts: string[] = [];
  if (pushed > 0) msgParts.push(`${pushed} pushed`);
  if (pulled > 0) msgParts.push(`${pulled} pulled`);
  if (deleted > 0) msgParts.push(`${deleted} deleted`);
  if (conflicts > 0) msgParts.push(`${conflicts} conflict copy saved`);

  return {
    pulled,
    pushed,
    deleted,
    conflicts,
    message: msgParts.length > 0 ? `Synced: ${msgParts.join(', ')}.` : 'Everything is up to date.',
  };
}

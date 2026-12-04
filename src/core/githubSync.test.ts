import { describe, expect, it } from 'vitest';
import { syncWithGitHub, type SyncStoreApi } from './githubSync';
import { serializeNoteToSvg } from './svg';
import type { GitHubConfig, StoredNote } from '../types/note';

function encodeUtf8Base64(text: string): string {
  const bytes = new TextEncoder().encode(text);
  let binary = '';
  for (const b of bytes) binary += String.fromCharCode(b);
  return btoa(binary);
}

function createMemoryStore(initial: StoredNote[]): SyncStoreApi & { map: Map<string, StoredNote> } {
  const map = new Map<string, StoredNote>(initial.map((n) => [n.path, n]));
  return {
    map,
    async listNotes(includeDeleted = false) {
      return Array.from(map.values()).filter((n) => includeDeleted || !n.deleted);
    },
    async saveNote(note) {
      map.set(note.path, note);
    },
    async hardDeleteNote(path) {
      map.delete(path);
    },
  };
}

const CONFIG: GitHubConfig = {
  owner: 'alice',
  repo: 'notes',
  branch: 'main',
  basePath: '',
  token: 'test-token',
};

describe('GitHub sync engine', () => {
  it('pulls remote UTF-8 notes, pushes dirty notes, deletes tombstones, and keeps conflict copies', async () => {
    const remoteNewSvg = serializeNoteToSvg([], '#FFFFFF', 'dots').replace(
      '</svg>',
      '  <text x="10" y="20" font-size="20" fill="#000"><tspan x="10" y="40">日本語メモ 📝</tspan></text>\n</svg>'
    );
    const remoteConflictWinnerSvg = serializeNoteToSvg([], '#1C1C1E', 'grid');
    const localConflictSvg = serializeNoteToSvg([], '#FAF9F6', 'ruled');
    const localNewSvg = serializeNoteToSvg([], '#FAF9F6', 'dots');

    const store = createMemoryStore([
      // 1. Local dirty + remote SHA changed => conflict!
      {
        path: 'Work/Plan.svg',
        svg: localConflictSvg,
        bgColor: '#FAF9F6',
        guide: 'ruled',
        updatedAt: 100,
        remoteSha: 'sha-old-plan',
        localDirty: true,
        deleted: false,
      },
      // 2. Local new note => push
      {
        path: 'Inbox/New.svg',
        svg: localNewSvg,
        bgColor: '#FAF9F6',
        guide: 'dots',
        updatedAt: 200,
        remoteSha: null,
        localDirty: true,
        deleted: false,
      },
      // 3. Local deleted note that exists remotely => delete remotely
      {
        path: 'Inbox/ToDelete.svg',
        svg: localNewSvg,
        bgColor: '#FAF9F6',
        guide: 'dots',
        updatedAt: 250,
        remoteSha: 'sha-del',
        localDirty: true,
        deleted: true,
      },
      // 4. Clean local note missing from remote => hard-delete locally
      {
        path: 'Inbox/GoneRemotely.svg',
        svg: localNewSvg,
        bgColor: '#FAF9F6',
        guide: 'dots',
        updatedAt: 50,
        remoteSha: 'sha-gone',
        localDirty: false,
        deleted: false,
      },
    ]);

    const captured: {
      treePayload: { tree: Array<{ path: string; sha: string | null }> } | null;
      commitPayload: { message: string } | null;
    } = { treePayload: null, commitPayload: null };
    let blobSeq = 0;

    const mockFetch = (async (url: string, init?: RequestInit) => {
      const method = init?.method ?? 'GET';
      const u = String(url);

      const okJson = (body: unknown) =>
        new Response(JSON.stringify(body), {
          status: 200,
          headers: { 'Content-Type': 'application/json' },
        });

      if (u.endsWith('/git/ref/heads/main') && method === 'GET') {
        return okJson({ object: { sha: 'commit-head-1' } });
      }
      if (u.endsWith('/git/commits/commit-head-1') && method === 'GET') {
        return okJson({ tree: { sha: 'tree-base-1' } });
      }
      if (u.includes('/git/trees/tree-base-1?recursive=1') && method === 'GET') {
        return okJson({
          tree: [
            { path: 'Work/Plan.svg', mode: '100644', type: 'blob', sha: 'sha-new-plan' },
            { path: 'Study/RemoteOnly.svg', mode: '100644', type: 'blob', sha: 'sha-remote-only' },
            { path: 'Inbox/ToDelete.svg', mode: '100644', type: 'blob', sha: 'sha-del' },
            { path: 'README.md', mode: '100644', type: 'blob', sha: 'sha-readme' },
          ],
        });
      }
      if (u.endsWith('/git/blobs/sha-new-plan')) {
        return okJson({ content: encodeUtf8Base64(remoteConflictWinnerSvg), encoding: 'base64' });
      }
      if (u.endsWith('/git/blobs/sha-remote-only')) {
        return okJson({ content: encodeUtf8Base64(remoteNewSvg), encoding: 'base64' });
      }
      if (u.endsWith('/git/blobs') && method === 'POST') {
        blobSeq++;
        return okJson({ sha: `pushed-blob-${blobSeq}` });
      }
      if (u.endsWith('/git/trees') && method === 'POST') {
        captured.treePayload = JSON.parse(String(init?.body));
        return okJson({ sha: 'tree-new-2' });
      }
      if (u.endsWith('/git/commits') && method === 'POST') {
        captured.commitPayload = JSON.parse(String(init?.body));
        return okJson({ sha: 'commit-head-2' });
      }
      if (u.endsWith('/git/refs/heads/main') && method === 'PATCH') {
        return okJson({ object: { sha: 'commit-head-2' } });
      }

      throw new Error(`Unexpected fetch: ${method} ${u}`);
    }) as typeof fetch;

    const result = await syncWithGitHub(CONFIG, store, mockFetch);

    expect(result.pulled).toBe(2); // RemoteOnly + remote winner of Work/Plan
    expect(result.conflicts).toBe(1);
    expect(result.pushed).toBe(2); // Inbox/New.svg + Work/Plan (conflict ...).svg
    expect(result.deleted).toBe(2); // GoneRemotely (local) + ToDelete (remote)

    // UTF-8 Japanese + emoji preserved
    const remoteOnly = store.map.get('Study/RemoteOnly.svg');
    expect(remoteOnly?.svg).toContain('日本語メモ 📝');
    expect(remoteOnly?.localDirty).toBe(false);

    // Conflict copy created & pushed, remote winner stored cleanly
    const conflictEntries = Array.from(store.map.keys()).filter((k) =>
      k.startsWith('Work/Plan (conflict ')
    );
    expect(conflictEntries).toHaveLength(1);
    expect(store.map.get(conflictEntries[0])?.localDirty).toBe(false);
    expect(store.map.get('Work/Plan.svg')?.bgColor).toBe('#1C1C1E');

    // Deleted entries purged from store
    expect(store.map.has('Inbox/ToDelete.svg')).toBe(false);
    expect(store.map.has('Inbox/GoneRemotely.svg')).toBe(false);

    // Single batch commit included deletion tombstone sha: null
    expect(
      captured.treePayload?.tree.some((t) => t.path === 'Inbox/ToDelete.svg' && t.sha === null)
    ).toBe(true);
    expect(captured.commitPayload?.message).toContain('Sync InkSVG notes');
  });
});

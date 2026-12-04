import React, { useState } from 'react';
import { CheckCircle2, AlertCircle, X } from 'lucide-react';
import { testGitHubConnection } from '../core/githubSync';
import type { GitHubConfig } from '../types/note';

interface SyncSettingsModalProps {
  open: boolean;
  config: GitHubConfig;
  onClose: () => void;
  onSave: (config: GitHubConfig) => void;
}

export const SyncSettingsModal: React.FC<SyncSettingsModalProps> = ({
  open,
  config,
  onClose,
  onSave,
}) => {
  const [draft, setDraft] = useState<GitHubConfig>(config);
  const [testing, setTesting] = useState(false);
  const [testResult, setTestResult] = useState<{ ok: boolean; message: string } | null>(null);

  if (!open) return null;

  const handleTest = async () => {
    setTesting(true);
    setTestResult(null);
    const res = await testGitHubConnection(draft);
    setTestResult(res);
    setTesting(false);
  };

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    onSave({
      owner: draft.owner.trim(),
      repo: draft.repo.trim(),
      branch: draft.branch.trim() || 'main',
      basePath: draft.basePath.trim(),
      token: draft.token.trim(),
    });
    onClose();
  };

  return (
    <div className="modal-backdrop" onClick={onClose}>
      <div className="modal-card" onClick={(e) => e.stopPropagation()}>
        <div className="modal-header">
          <h2>GitHub Private Repo Sync</h2>
          <button type="button" className="icon-btn" onClick={onClose} aria-label="Close">
            <X size={18} />
          </button>
        </div>

        <p className="modal-hint">
          Your notes stay saved locally in IndexedDB as portable <code>.svg</code> files. Tapping{' '}
          <strong>Sync</strong> batches all local edits into one commit and pulls remote changes.
        </p>

        <form onSubmit={handleSubmit} className="modal-form">
          <div className="form-row-2">
            <label>
              <span>GitHub Username / Owner</span>
              <input
                type="text"
                required
                placeholder="your-username"
                value={draft.owner}
                onChange={(e) => setDraft({ ...draft, owner: e.target.value })}
              />
            </label>
            <label>
              <span>Private Repository Name</span>
              <input
                type="text"
                required
                placeholder="my-handwriting-notes"
                value={draft.repo}
                onChange={(e) => setDraft({ ...draft, repo: e.target.value })}
              />
            </label>
          </div>

          <div className="form-row-2">
            <label>
              <span>Branch</span>
              <input
                type="text"
                placeholder="main"
                value={draft.branch}
                onChange={(e) => setDraft({ ...draft, branch: e.target.value })}
              />
            </label>
            <label>
              <span>Subfolder (optional)</span>
              <input
                type="text"
                placeholder="notes"
                value={draft.basePath}
                onChange={(e) => setDraft({ ...draft, basePath: e.target.value })}
              />
            </label>
          </div>

          <label>
            <span>Fine-Grained Personal Access Token (stored locally on this device)</span>
            <input
              type="password"
              required
              placeholder="github_pat_..."
              value={draft.token}
              onChange={(e) => setDraft({ ...draft, token: e.target.value })}
            />
          </label>

          <details className="pat-guide">
            <summary>How to create a safe token (1 minute)</summary>
            <ol>
              <li>Create a private GitHub repo initialized with a README.</li>
              <li>
                Open GitHub Settings → Developer settings → Personal access tokens →{' '}
                <strong>Fine-grained tokens</strong>.
              </li>
              <li>
                Scope it to <strong>Only select repositories</strong> (your notes repo) with{' '}
                <strong>Contents: Read and write</strong>.
              </li>
            </ol>
          </details>

          {testResult && (
            <div className={`test-banner ${testResult.ok ? 'ok' : 'err'}`}>
              {testResult.ok ? <CheckCircle2 size={16} /> : <AlertCircle size={16} />}
              <span>{testResult.message}</span>
            </div>
          )}

          <div className="modal-actions">
            <button
              type="button"
              className="secondary-btn"
              disabled={testing}
              onClick={handleTest}
            >
              {testing ? 'Testing...' : 'Test Connection'}
            </button>
            <div className="spacer" />
            <button type="button" className="secondary-btn" onClick={onClose}>
              Cancel
            </button>
            <button type="submit" className="primary-btn">
              Save Settings
            </button>
          </div>
        </form>
      </div>
    </div>
  );
};

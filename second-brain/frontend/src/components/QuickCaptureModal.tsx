// second-brain/frontend/src/components/QuickCaptureModal.tsx
import { useState } from 'react';
import { Upload, X } from 'lucide-react';
import { api } from '../lib/api';

const CATEGORIES = [
  { value: '', label: 'Auto-classify' },
  { value: 'core_context', label: 'Core Context' },
  { value: 'decisions', label: 'Decisions' },
  { value: 'ongoing_tasks', label: 'Ongoing Tasks' },
  { value: 'ideas', label: 'Ideas & Plans' },
  { value: 'research', label: 'Research & Findings' },
  { value: 'tech_specs', label: 'Technical Specs' },
  { value: 'meetings', label: 'Meeting Records' },
  { value: 'lessons_learned', label: 'Lessons Learned' },
  { value: 'unresolved_questions', label: 'Unresolved Questions' },
];

export function QuickCaptureModal({
  open,
  onClose,
  onCaptured,
}: {
  open: boolean;
  onClose: () => void;
  onCaptured: () => void;
}) {
  const [mode, setMode] = useState<'text' | 'file'>('text');
  const [title, setTitle] = useState('');
  const [content, setContent] = useState('');
  const [sourceType, setSourceType] = useState('note');
  const [category, setCategory] = useState('');
  const [file, setFile] = useState<File | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');

  if (!open) return null;

  const submit = async (e: React.FormEvent) => {
    e.preventDefault();
    setError('');
    setBusy(true);
    try {
      if (mode === 'text') {
        if (!content.trim()) throw new Error('Enter some content to capture.');
        await api.ingestText({
          title: title.trim() || content.trim().slice(0, 60),
          content,
          source_type: sourceType,
          category: category || undefined,
        });
      } else {
        if (!file) throw new Error('Select a file (MD, PDF, DOCX, TXT, code, or image for OCR).');
        const fd = new FormData();
        fd.append('file', file);
        if (title.trim()) fd.append('title', title.trim());
        if (category) fd.append('category', category);
        await api.ingestFile(fd);
      }
      setTitle('');
      setContent('');
      setFile(null);
      onCaptured();
      onClose();
    } catch (err) {
      setError(err instanceof Error ? err.message : String(err));
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/70 p-4">
      <div className="w-full max-w-xl rounded-xl border border-[#232938] bg-[#12151c] shadow-2xl">
        <div className="flex items-center justify-between border-b border-[#1f2430] px-5 py-3.5">
          <div className="flex items-center gap-3">
            <h2 className="text-sm font-semibold text-zinc-100">Quick Capture</h2>
            <div className="flex rounded-md bg-[#0b0d10] p-0.5 text-xs">
              <button
                type="button"
                onClick={() => setMode('text')}
                className={`rounded px-2.5 py-1 ${mode === 'text' ? 'bg-[#1f2636] text-white' : 'text-zinc-400'}`}
              >
                Note / Idea / Link
              </button>
              <button
                type="button"
                onClick={() => setMode('file')}
                className={`rounded px-2.5 py-1 ${mode === 'file' ? 'bg-[#1f2636] text-white' : 'text-zinc-400'}`}
              >
                File / Screenshot (OCR)
              </button>
            </div>
          </div>
          <button onClick={onClose} className="text-zinc-400 hover:text-zinc-200">
            <X className="h-4 w-4" />
          </button>
        </div>

        <form onSubmit={submit} className="space-y-3.5 p-5">
          <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
            <input
              value={title}
              onChange={(e) => setTitle(e.target.value)}
              placeholder="Title (optional — auto-derived if blank)"
              className="rounded-lg border border-[#232938] bg-[#0b0d10] px-3 py-2 text-sm text-zinc-100 placeholder:text-zinc-500 focus:border-indigo-500 focus:outline-none"
            />
            <select
              value={category}
              onChange={(e) => setCategory(e.target.value)}
              className="rounded-lg border border-[#232938] bg-[#0b0d10] px-3 py-2 text-sm text-zinc-200 focus:border-indigo-500 focus:outline-none"
            >
              {CATEGORIES.map((c) => (
                <option key={c.value} value={c.value}>
                  {c.label}
                </option>
              ))}
            </select>
          </div>

          {mode === 'text' ? (
            <>
              <div className="flex gap-2 text-xs">
                {['note', 'idea', 'meeting', 'link', 'code'].map((t) => (
                  <button
                    key={t}
                    type="button"
                    onClick={() => setSourceType(t)}
                    className={`rounded-md border px-2.5 py-1 capitalize ${
                      sourceType === t
                        ? 'border-indigo-500 bg-indigo-500/15 text-indigo-300'
                        : 'border-[#232938] text-zinc-400 hover:text-zinc-200'
                    }`}
                  >
                    {t}
                  </button>
                ))}
              </div>
              <textarea
                rows={6}
                value={content}
                onChange={(e) => setContent(e.target.value)}
                placeholder="Paste thoughts, meeting notes, architecture rationale, links, or code snippets..."
                className="w-full rounded-lg border border-[#232938] bg-[#0b0d10] p-3 text-sm text-zinc-100 placeholder:text-zinc-500 focus:border-indigo-500 focus:outline-none"
              />
            </>
          ) : (
            <label className="flex cursor-pointer flex-col items-center justify-center gap-2 rounded-lg border border-dashed border-[#2b3347] bg-[#0b0d10] p-8 text-center hover:border-indigo-500/70">
              <Upload className="h-5 w-5 text-zinc-400" />
              <span className="text-sm text-zinc-300">
                {file ? file.name : 'Choose MD, PDF, DOCX, TXT, Source Code, or Image (OCR)'}
              </span>
              <input
                type="file"
                className="hidden"
                onChange={(e) => setFile(e.target.files?.[0] || null)}
              />
            </label>
          )}

          {error && <p className="text-xs text-red-400">{error}</p>}

          <div className="flex justify-end gap-2 pt-1">
            <button
              type="button"
              onClick={onClose}
              className="rounded-lg border border-[#232938] px-3.5 py-1.5 text-xs text-zinc-300 hover:bg-[#1a1f2b]"
            >
              Cancel
            </button>
            <button
              type="submit"
              disabled={busy}
              className="rounded-lg bg-indigo-600 px-4 py-1.5 text-xs font-medium text-white hover:bg-indigo-500 disabled:opacity-50"
            >
              {busy ? 'Indexing...' : 'Capture & Index'}
            </button>
          </div>
        </form>
      </div>
    </div>
  );
}

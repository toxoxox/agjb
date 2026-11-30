// second-brain/frontend/src/App.tsx
import { useCallback, useEffect, useState } from 'react';
import {
  AlertTriangle,
  BookOpen,
  Brain,
  CheckSquare,
  Clock,
  FileText,
  GitBranch,
  LayoutDashboard,
  Plus,
  RefreshCw,
  Search,
  Send,
  Sparkles,
} from 'lucide-react';
import {
  api,
  type ChatMsg,
  type DashboardData,
  type DecisionItem,
  type DocItem,
  type GraphEdgeItem,
  type GraphNodeItem,
  type SearchHit,
  type TaskItem,
  type TimelineItem,
} from './lib/api';
import { GraphCanvas } from './components/GraphCanvas';
import { QuickCaptureModal } from './components/QuickCaptureModal';

type Tab = 'dashboard' | 'ask' | 'knowledge' | 'decisions' | 'graph' | 'timeline' | 'context' | 'tasks';

export default function App() {
  const [tab, setTab] = useState<Tab>('dashboard');
  const [captureOpen, setCaptureOpen] = useState(false);

  const [dashboard, setDashboard] = useState<DashboardData | null>(null);
  const [docs, setDocs] = useState<DocItem[]>([]);
  const [decisions, setDecisions] = useState<DecisionItem[]>([]);
  const [graphData, setGraphData] = useState<{ nodes: GraphNodeItem[]; edges: GraphEdgeItem[] }>({
    nodes: [],
    edges: [],
  });
  const [selectedNode, setSelectedNode] = useState<GraphNodeItem | null>(null);
  const [timeline, setTimeline] = useState<TimelineItem[]>([]);
  const [tasks, setTasks] = useState<TaskItem[]>([]);
  const [contextDoc, setContextDoc] = useState<{
    current: { version: number; content: string; trigger_reason: string; created_at: string };
    versions: { id: string; version: number; trigger_reason: string; created_at: string }[];
  } | null>(null);

  // Search & Assistant
  const [query, setQuery] = useState('');
  const [searchResults, setSearchResults] = useState<SearchHit[]>([]);
  const [chatHistory, setChatHistory] = useState<ChatMsg[]>([]);
  const [question, setQuestion] = useState('');
  const [asking, setAsking] = useState(false);

  // Decision form
  const [decTitle, setDecTitle] = useState('');
  const [decSolution, setDecSolution] = useState('');
  const [decContext, setDecContext] = useState('');
  const [decReasoning, setDecReasoning] = useState('');

  // Task form
  const [taskTitle, setTaskTitle] = useState('');
  const [taskPriority, setTaskPriority] = useState('medium');

  const loadAll = useCallback(async () => {
    try {
      const [d, docRes, decRes, gRes, tRes, taskRes, ctxRes, chatRes] = await Promise.all([
        api.dashboard(),
        api.documents(),
        api.decisions(),
        api.graph(),
        api.timeline(),
        api.tasks(),
        api.context(),
        api.chatHistory(),
      ]);
      setDashboard(d);
      setDocs(docRes.documents);
      setDecisions(decRes.decisions);
      setGraphData(gRes);
      setTimeline(tRes.events);
      setTasks(taskRes.tasks);
      setContextDoc(ctxRes);
      setChatHistory(chatRes.messages);
    } catch (err) {
      console.error('Failed to load Second Brain data:', err);
    }
  }, []);

  useEffect(() => {
    loadAll();
  }, [loadAll]);

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'k') {
        e.preventDefault();
        setCaptureOpen((v) => !v);
      }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, []);

  const runSearch = async (e?: React.FormEvent) => {
    e?.preventDefault();
    if (!query.trim()) return;
    const res = await api.search(query.trim());
    setSearchResults(res.results);
  };

  const handleAsk = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!question.trim() || asking) return;
    setAsking(true);
    try {
      await api.askAssistant(question.trim());
      setQuestion('');
      const hist = await api.chatHistory();
      setChatHistory(hist.messages);
    } finally {
      setAsking(false);
    }
  };

  const handleCreateDecision = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!decTitle.trim() || !decSolution.trim()) return;
    await api.createDecision({
      title: decTitle.trim(),
      chosen_solution: decSolution.trim(),
      context: decContext.trim(),
      reasoning: decReasoning.trim(),
      alternatives: [],
    });
    setDecTitle('');
    setDecSolution('');
    setDecContext('');
    setDecReasoning('');
    loadAll();
  };

  const handleCreateTask = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!taskTitle.trim()) return;
    await api.createTask({ title: taskTitle.trim(), description: '', priority: taskPriority });
    setTaskTitle('');
    loadAll();
  };

  const navItems: { id: Tab; label: string; icon: React.ReactNode }[] = [
    { id: 'dashboard', label: 'Dashboard', icon: <LayoutDashboard className="h-4 w-4" /> },
    { id: 'ask', label: 'Ask & Search', icon: <Search className="h-4 w-4" /> },
    { id: 'knowledge', label: 'Knowledge', icon: <BookOpen className="h-4 w-4" /> },
    { id: 'decisions', label: 'Decisions', icon: <GitBranch className="h-4 w-4" /> },
    { id: 'graph', label: 'Graph', icon: <Brain className="h-4 w-4" /> },
    { id: 'timeline', label: 'Timeline', icon: <Clock className="h-4 w-4" /> },
    { id: 'context', label: 'Project Context', icon: <FileText className="h-4 w-4" /> },
    { id: 'tasks', label: 'Tasks', icon: <CheckSquare className="h-4 w-4" /> },
  ];

  return (
    <div className="flex min-h-screen bg-[#0b0d10] text-[#e6e8ec]">
      {/* Sidebar */}
      <aside className="flex w-56 shrink-0 flex-col border-r border-[#1b1f2a] bg-[#0e1116] p-3">
        <div className="mb-4 flex items-center gap-2 px-2 py-1.5">
          <Brain className="h-5 w-5 text-indigo-400" />
          <span className="text-sm font-semibold tracking-tight text-zinc-100">Second Brain</span>
        </div>

        <button
          onClick={() => setCaptureOpen(true)}
          className="mb-4 flex items-center justify-between rounded-lg bg-indigo-600 px-3 py-2 text-xs font-medium text-white hover:bg-indigo-500"
        >
          <span className="flex items-center gap-1.5">
            <Plus className="h-3.5 w-3.5" /> Quick Capture
          </span>
          <kbd className="rounded bg-indigo-700/80 px-1.5 py-0.5 text-[10px]">Ctrl+K</kbd>
        </button>

        <nav className="space-y-0.5">
          {navItems.map((item) => (
            <button
              key={item.id}
              onClick={() => setTab(item.id)}
              className={`flex w-full items-center gap-2.5 rounded-lg px-2.5 py-2 text-xs font-medium ${
                tab === item.id
                  ? 'bg-[#191f2c] text-white'
                  : 'text-zinc-400 hover:bg-[#141821] hover:text-zinc-200'
              }`}
            >
              {item.icon}
              {item.label}
            </button>
          ))}
        </nav>

        <div className="mt-auto border-t border-[#1b1f2a] pt-3 text-[11px] text-zinc-500">
          {dashboard && (
            <div className="space-y-1 px-2">
              <div className="flex justify-between">
                <span>Documents</span>
                <span className="text-zinc-300">{dashboard.counts.documents}</span>
              </div>
              <div className="flex justify-between">
                <span>Decisions</span>
                <span className="text-zinc-300">{dashboard.counts.decisions}</span>
              </div>
              <div className="flex justify-between">
                <span>Graph Entities</span>
                <span className="text-zinc-300">{dashboard.counts.graph_nodes}</span>
              </div>
            </div>
          )}
        </div>
      </aside>

      {/* Main Content */}
      <main className="flex-1 overflow-y-auto p-6">
        <div className="mx-auto max-w-5xl">
          {/* DASHBOARD */}
          {tab === 'dashboard' && dashboard && (
            <div className="space-y-6">
              <div className="flex items-center justify-between">
                <div>
                  <h1 className="text-lg font-semibold text-zinc-100">Project Intelligence Overview</h1>
                  <p className="text-xs text-zinc-400">
                    Grounded memory, active decisions, and next actions.
                  </p>
                </div>
                <button
                  onClick={loadAll}
                  className="flex items-center gap-1.5 rounded-lg border border-[#232938] px-3 py-1.5 text-xs text-zinc-300 hover:bg-[#151923]"
                >
                  <RefreshCw className="h-3.5 w-3.5" /> Refresh
                </button>
              </div>

              {dashboard.counts.active_conflicts > 0 && (
                <div className="flex items-center gap-2.5 rounded-lg border border-amber-500/40 bg-amber-500/10 px-4 py-2.5 text-xs text-amber-200">
                  <AlertTriangle className="h-4 w-4 shrink-0 text-amber-400" />
                  <span>
                    {dashboard.counts.active_conflicts} active decision conflict(s) flagged. Review them in the{' '}
                    <button onClick={() => setTab('decisions')} className="underline">
                      Decisions
                    </button>{' '}
                    view.
                  </span>
                </div>
              )}

              <div className="grid grid-cols-1 gap-4 md:grid-cols-2">
                {/* Recent Knowledge */}
                <section className="rounded-xl border border-[#1d2230] bg-[#11141b] p-4">
                  <h2 className="mb-3 text-xs font-semibold uppercase tracking-wider text-zinc-400">
                    Recently Added Knowledge
                  </h2>
                  {dashboard.recentDocuments.length === 0 ? (
                    <p className="text-xs text-zinc-500">No documents yet. Press Ctrl+K to capture.</p>
                  ) : (
                    <ul className="space-y-2.5">
                      {dashboard.recentDocuments.map((d) => (
                        <li key={d.id} className="border-b border-[#1b202c] pb-2 last:border-0 last:pb-0">
                          <div className="flex items-center justify-between text-xs">
                            <span className="font-medium text-zinc-200">{d.title}</span>
                            <span className="rounded bg-[#1a2030] px-1.5 py-0.5 text-[10px] text-zinc-400">
                              {d.source_type}
                            </span>
                          </div>
                          <p className="mt-0.5 line-clamp-1 text-[11px] text-zinc-500">{d.summary}</p>
                        </li>
                      ))}
                    </ul>
                  )}
                </section>

                {/* Active Decisions */}
                <section className="rounded-xl border border-[#1d2230] bg-[#11141b] p-4">
                  <h2 className="mb-3 text-xs font-semibold uppercase tracking-wider text-zinc-400">
                    Active Decisions
                  </h2>
                  {dashboard.importantDecisions.length === 0 ? (
                    <p className="text-xs text-zinc-500">No decisions tracked yet.</p>
                  ) : (
                    <ul className="space-y-2.5">
                      {dashboard.importantDecisions.map((dec) => (
                        <li key={dec.id} className="border-b border-[#1b202c] pb-2 last:border-0 last:pb-0">
                          <div className="flex items-center justify-between text-xs">
                            <span className="font-medium text-zinc-200">{dec.title}</span>
                            {dec.conflict_flag && (
                              <span className="rounded bg-amber-500/20 px-1.5 py-0.5 text-[10px] text-amber-300">
                                Conflict
                              </span>
                            )}
                          </div>
                          <p className="mt-0.5 line-clamp-1 text-[11px] text-zinc-400">{dec.chosen_solution}</p>
                        </li>
                      ))}
                    </ul>
                  )}
                </section>

                {/* Pending Tasks */}
                <section className="rounded-xl border border-[#1d2230] bg-[#11141b] p-4">
                  <h2 className="mb-3 text-xs font-semibold uppercase tracking-wider text-zinc-400">
                    Pending Tasks
                  </h2>
                  {dashboard.pendingTasks.length === 0 ? (
                    <p className="text-xs text-zinc-500">No open tasks.</p>
                  ) : (
                    <ul className="space-y-2">
                      {dashboard.pendingTasks.map((t) => (
                        <li key={t.id} className="flex items-center justify-between text-xs">
                          <span className="text-zinc-200">{t.title}</span>
                          <span className="rounded bg-[#1a2030] px-1.5 py-0.5 text-[10px] uppercase text-zinc-400">
                            {t.priority}
                          </span>
                        </li>
                      ))}
                    </ul>
                  )}
                </section>

                {/* Suggested Connections */}
                <section className="rounded-xl border border-[#1d2230] bg-[#11141b] p-4">
                  <h2 className="mb-3 text-xs font-semibold uppercase tracking-wider text-zinc-400">
                    Suggested Knowledge Connections
                  </h2>
                  {dashboard.suggestedConnections.length === 0 ? (
                    <p className="text-xs text-zinc-500">Add more documents to surface cross-links.</p>
                  ) : (
                    <ul className="space-y-2.5">
                      {dashboard.suggestedConnections.map((s, idx) => (
                        <li key={idx} className="flex items-center justify-between gap-2 text-xs">
                          <div className="min-w-0">
                            <div className="truncate text-zinc-200">
                              {s.source_title} ↔ {s.target_title}
                            </div>
                            <div className="text-[11px] text-zinc-500">{s.reason}</div>
                          </div>
                          <button
                            onClick={async () => {
                              await api.linkNodes(s.source_node_id, s.target_node_id, 'relates_to', s.reason);
                              loadAll();
                            }}
                            className="shrink-0 rounded border border-[#2a3144] px-2 py-1 text-[11px] text-indigo-300 hover:bg-[#1a2030]"
                          >
                            Link
                          </button>
                        </li>
                      ))}
                    </ul>
                  )}
                </section>
              </div>
            </div>
          )}

          {/* ASK & HYBRID SEARCH */}
          {tab === 'ask' && (
            <div className="grid grid-cols-1 gap-6 lg:grid-cols-2">
              {/* Grounded AI Assistant */}
              <div className="flex h-[78vh] flex-col rounded-xl border border-[#1d2230] bg-[#11141b]">
                <div className="flex items-center gap-2 border-b border-[#1d2230] px-4 py-3">
                  <Sparkles className="h-4 w-4 text-indigo-400" />
                  <h2 className="text-sm font-semibold">Grounded Project Assistant</h2>
                </div>
                <div className="flex-1 space-y-4 overflow-y-auto p-4">
                  {chatHistory.length === 0 && (
                    <p className="text-xs text-zinc-500">
                      Ask about architecture decisions, unresolved issues, project history, or contradictions. Every
                      answer is grounded in stored evidence.
                    </p>
                  )}
                  {chatHistory.map((m) => (
                    <div
                      key={m.id}
                      className={`rounded-lg p-3 text-xs leading-relaxed ${
                        m.role === 'user'
                          ? 'ml-8 bg-indigo-600/20 text-indigo-100'
                          : 'mr-4 border border-[#1f2533] bg-[#0d1016] text-zinc-200'
                      }`}
                    >
                      <div className="whitespace-pre-wrap">{m.content}</div>
                      {m.citations && m.citations.length > 0 && (
                        <div className="mt-2.5 border-t border-[#1e2432] pt-2">
                          <div className="mb-1 text-[10px] font-semibold uppercase text-zinc-500">Sources</div>
                          <div className="flex flex-wrap gap-1.5">
                            {m.citations.map((c, i) => (
                              <span
                                key={i}
                                className="rounded bg-[#171c28] px-2 py-0.5 text-[10px] text-indigo-300"
                              >
                                {c.title} ({c.source_type})
                              </span>
                            ))}
                          </div>
                        </div>
                      )}
                    </div>
                  ))}
                </div>
                <form onSubmit={handleAsk} className="flex gap-2 border-t border-[#1d2230] p-3">
                  <input
                    value={question}
                    onChange={(e) => setQuestion(e.target.value)}
                    placeholder="Ask: Why did we choose this architecture?"
                    className="flex-1 rounded-lg border border-[#232938] bg-[#0b0d10] px-3 py-2 text-xs text-zinc-100 focus:border-indigo-500 focus:outline-none"
                  />
                  <button
                    type="submit"
                    disabled={asking}
                    className="rounded-lg bg-indigo-600 px-3 py-2 text-xs text-white hover:bg-indigo-500 disabled:opacity-50"
                  >
                    <Send className="h-3.5 w-3.5" />
                  </button>
                </form>
              </div>

              {/* Hybrid Search */}
              <div className="flex h-[78vh] flex-col rounded-xl border border-[#1d2230] bg-[#11141b]">
                <div className="border-b border-[#1d2230] px-4 py-3">
                  <h2 className="text-sm font-semibold">Hybrid Retrieval (FTS5 + Vector + Graph)</h2>
                </div>
                <form onSubmit={runSearch} className="flex gap-2 border-b border-[#1d2230] p-3">
                  <input
                    value={query}
                    onChange={(e) => setQuery(e.target.value)}
                    placeholder="Search across documents, code, decisions, and entities..."
                    className="flex-1 rounded-lg border border-[#232938] bg-[#0b0d10] px-3 py-2 text-xs text-zinc-100 focus:border-indigo-500 focus:outline-none"
                  />
                  <button
                    type="submit"
                    className="rounded-lg border border-[#2a3144] bg-[#171c28] px-3 py-2 text-xs text-zinc-200 hover:bg-[#1f2636]"
                  >
                    Search
                  </button>
                </form>
                <div className="flex-1 space-y-3 overflow-y-auto p-4">
                  {searchResults.length === 0 ? (
                    <p className="text-xs text-zinc-500">Enter a query to run hybrid RRF search.</p>
                  ) : (
                    searchResults.map((r) => (
                      <div key={r.chunk_id} className="rounded-lg border border-[#1f2533] bg-[#0d1016] p-3">
                        <div className="flex items-center justify-between text-xs">
                          <span className="font-medium text-zinc-100">{r.document_title}</span>
                          <span className="text-[10px] text-indigo-300">
                            {r.match_sources.join(' + ')} · {r.score}
                          </span>
                        </div>
                        <p className="mt-1.5 text-xs text-zinc-400">{r.snippet}</p>
                      </div>
                    ))
                  )}
                </div>
              </div>
            </div>
          )}

          {/* KNOWLEDGE */}
          {tab === 'knowledge' && (
            <div className="space-y-4">
              <div className="flex items-center justify-between">
                <h1 className="text-lg font-semibold">Knowledge Base ({docs.length})</h1>
                <button
                  onClick={() => setCaptureOpen(true)}
                  className="rounded-lg bg-indigo-600 px-3 py-1.5 text-xs font-medium text-white hover:bg-indigo-500"
                >
                  + Ingest Document / Note
                </button>
              </div>
              <div className="space-y-2.5">
                {docs.map((d) => (
                  <div key={d.id} className="rounded-xl border border-[#1d2230] bg-[#11141b] p-4">
                    <div className="flex items-center justify-between">
                      <h3 className="text-sm font-medium text-zinc-100">{d.title}</h3>
                      <div className="flex gap-1.5 text-[10px]">
                        <span className="rounded bg-[#1a2030] px-2 py-0.5 text-zinc-300">{d.source_type}</span>
                        <span className="rounded bg-indigo-500/15 px-2 py-0.5 text-indigo-300">
                          {d.category.replace('_', ' ')}
                        </span>
                      </div>
                    </div>
                    <p className="mt-1.5 text-xs text-zinc-400">{d.summary}</p>
                  </div>
                ))}
              </div>
            </div>
          )}

          {/* DECISIONS */}
          {tab === 'decisions' && (
            <div className="space-y-6">
              <h1 className="text-lg font-semibold">Decision Tracker (ADR & Conflict Detection)</h1>
              <form
                onSubmit={handleCreateDecision}
                className="grid grid-cols-1 gap-3 rounded-xl border border-[#1d2230] bg-[#11141b] p-4 md:grid-cols-2"
              >
                <input
                  value={decTitle}
                  onChange={(e) => setDecTitle(e.target.value)}
                  placeholder="Decision title (e.g., Primary Storage Engine)"
                  className="rounded-lg border border-[#232938] bg-[#0b0d10] px-3 py-2 text-xs text-zinc-100"
                />
                <input
                  value={decSolution}
                  onChange={(e) => setDecSolution(e.target.value)}
                  placeholder="Chosen solution (e.g., SQLite with FTS5 + Float32 vectors)"
                  className="rounded-lg border border-[#232938] bg-[#0b0d10] px-3 py-2 text-xs text-zinc-100"
                />
                <input
                  value={decContext}
                  onChange={(e) => setDecContext(e.target.value)}
                  placeholder="Context / constraints"
                  className="rounded-lg border border-[#232938] bg-[#0b0d10] px-3 py-2 text-xs text-zinc-100"
                />
                <input
                  value={decReasoning}
                  onChange={(e) => setDecReasoning(e.target.value)}
                  placeholder="Reasoning / tradeoffs"
                  className="rounded-lg border border-[#232938] bg-[#0b0d10] px-3 py-2 text-xs text-zinc-100"
                />
                <div className="md:col-span-2 flex justify-end">
                  <button
                    type="submit"
                    className="rounded-lg bg-indigo-600 px-4 py-1.5 text-xs font-medium text-white hover:bg-indigo-500"
                  >
                    Record Decision
                  </button>
                </div>
              </form>

              <div className="space-y-3">
                {decisions.map((d) => (
                  <div key={d.id} className="rounded-xl border border-[#1d2230] bg-[#11141b] p-4">
                    <div className="flex items-center justify-between">
                      <h3 className="text-sm font-medium text-zinc-100">{d.title}</h3>
                      <div className="flex items-center gap-2">
                        <span className="rounded bg-[#1a2030] px-2 py-0.5 text-[10px] uppercase text-zinc-300">
                          {d.status}
                        </span>
                        {d.status === 'active' && (
                          <button
                            onClick={async () => {
                              await api.updateDecision(d.id, { status: 'revised', note: 'Marked revised from UI' });
                              loadAll();
                            }}
                            className="text-[11px] text-zinc-400 hover:text-zinc-200"
                          >
                            Mark Revised
                          </button>
                        )}
                      </div>
                    </div>
                    <p className="mt-1.5 text-xs text-zinc-200">
                      <span className="text-zinc-500">Chosen:</span> {d.chosen_solution}
                    </p>
                    {d.reasoning && (
                      <p className="mt-1 text-xs text-zinc-400">
                        <span className="text-zinc-500">Reasoning:</span> {d.reasoning}
                      </p>
                    )}
                    {d.conflict_flag && (
                      <div className="mt-2 rounded border border-amber-500/40 bg-amber-500/10 px-3 py-1.5 text-xs text-amber-200">
                        {d.conflict_flag}
                      </div>
                    )}
                  </div>
                ))}
              </div>
            </div>
          )}

          {/* GRAPH */}
          {tab === 'graph' && (
            <div className="space-y-4">
              <div className="flex items-center justify-between">
                <div>
                  <h1 className="text-lg font-semibold">Knowledge Graph</h1>
                  <p className="text-xs text-zinc-400">
                    {graphData.nodes.length} entities · {graphData.edges.length} contextual relationships. Click a node
                    to inspect.
                  </p>
                </div>
              </div>
              <GraphCanvas nodes={graphData.nodes} edges={graphData.edges} onSelectNode={setSelectedNode} />
              {selectedNode && (
                <div className="rounded-xl border border-[#1d2230] bg-[#11141b] p-4 text-xs">
                  <div className="flex items-center gap-2">
                    <span className="font-semibold text-zinc-100">{selectedNode.label}</span>
                    <span className="rounded bg-[#1a2030] px-2 py-0.5 text-[10px] uppercase text-indigo-300">
                      {selectedNode.type}
                    </span>
                  </div>
                  {selectedNode.description && <p className="mt-1.5 text-zinc-400">{selectedNode.description}</p>}
                </div>
              )}
            </div>
          )}

          {/* TIMELINE */}
          {tab === 'timeline' && (
            <div className="space-y-4">
              <h1 className="text-lg font-semibold">Project Timeline & History</h1>
              <div className="space-y-2 border-l border-[#232938] pl-4">
                {timeline.map((ev) => (
                  <div key={ev.id} className="rounded-lg border border-[#1d2230] bg-[#11141b] p-3">
                    <div className="flex items-center justify-between text-xs">
                      <span className="font-medium text-zinc-100">{ev.title}</span>
                      <span className="text-[10px] text-zinc-500">{new Date(ev.created_at).toLocaleString()}</span>
                    </div>
                    {ev.description && <p className="mt-1 text-xs text-zinc-400">{ev.description}</p>}
                  </div>
                ))}
              </div>
            </div>
          )}

          {/* LIVING PROJECT CONTEXT */}
          {tab === 'context' && contextDoc && (
            <div className="space-y-4">
              <div className="flex items-center justify-between">
                <div>
                  <h1 className="text-lg font-semibold">Living Project Context (v{contextDoc.current.version})</h1>
                  <p className="text-xs text-zinc-400">
                    Trigger: {contextDoc.current.trigger_reason} ·{' '}
                    {new Date(contextDoc.current.created_at).toLocaleString()}
                  </p>
                </div>
                <button
                  onClick={async () => {
                    await api.refreshContext();
                    loadAll();
                  }}
                  className="rounded-lg border border-[#232938] px-3 py-1.5 text-xs text-zinc-200 hover:bg-[#171c28]"
                >
                  Regenerate Snapshot
                </button>
              </div>
              <pre className="whitespace-pre-wrap rounded-xl border border-[#1d2230] bg-[#11141b] p-5 font-sans text-xs leading-relaxed text-zinc-200">
                {contextDoc.current.content}
              </pre>
            </div>
          )}

          {/* TASKS */}
          {tab === 'tasks' && (
            <div className="space-y-4">
              <h1 className="text-lg font-semibold">Tasks & Next Priorities</h1>
              <form onSubmit={handleCreateTask} className="flex gap-2">
                <input
                  value={taskTitle}
                  onChange={(e) => setTaskTitle(e.target.value)}
                  placeholder="Add a project task..."
                  className="flex-1 rounded-lg border border-[#232938] bg-[#11141b] px-3 py-2 text-xs text-zinc-100"
                />
                <select
                  value={taskPriority}
                  onChange={(e) => setTaskPriority(e.target.value)}
                  className="rounded-lg border border-[#232938] bg-[#11141b] px-3 py-2 text-xs text-zinc-200"
                >
                  <option value="high">High</option>
                  <option value="medium">Medium</option>
                  <option value="low">Low</option>
                </select>
                <button
                  type="submit"
                  className="rounded-lg bg-indigo-600 px-4 py-2 text-xs font-medium text-white hover:bg-indigo-500"
                >
                  Add Task
                </button>
              </form>
              <div className="space-y-2">
                {tasks.map((t) => (
                  <div
                    key={t.id}
                    className="flex items-center justify-between rounded-lg border border-[#1d2230] bg-[#11141b] px-4 py-3 text-xs"
                  >
                    <span className={t.status === 'done' ? 'text-zinc-500 line-through' : 'text-zinc-100'}>
                      {t.title}
                    </span>
                    <button
                      onClick={async () => {
                        await api.updateTask(t.id, t.status === 'done' ? 'open' : 'done');
                        loadAll();
                      }}
                      className="rounded border border-[#2a3144] px-2.5 py-1 text-[11px] text-zinc-300 hover:bg-[#1a2030]"
                    >
                      {t.status === 'done' ? 'Reopen' : 'Complete'}
                    </button>
                  </div>
                ))}
              </div>
            </div>
          )}
        </div>
      </main>

      <QuickCaptureModal
        open={captureOpen}
        onClose={() => setCaptureOpen(false)}
        onCaptured={loadAll}
      />
    </div>
  );
}

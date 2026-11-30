// second-brain/frontend/src/lib/api.ts

const API_BASE = '/api';

async function req<T>(path: string, init?: RequestInit): Promise<T> {
  const res = await fetch(`${API_BASE}${path}`, init);
  if (!res.ok) {
    const text = await res.text();
    throw new Error(text || `HTTP ${res.status}`);
  }
  return res.json() as Promise<T>;
}

export interface DashboardData {
  counts: {
    documents: number;
    decisions: number;
    active_conflicts: number;
    graph_nodes: number;
    graph_edges: number;
    open_tasks: number;
  };
  recentDocuments: DocItem[];
  importantDecisions: DecisionItem[];
  pendingTasks: TaskItem[];
  unresolvedIssues: MemoryItem[];
  recentActivity: TimelineItem[];
  suggestedConnections: {
    source_title: string;
    target_title: string;
    source_node_id: string;
    target_node_id: string;
    reason: string;
  }[];
}

export interface DocItem {
  id: string;
  title: string;
  source_type: string;
  category: string;
  summary: string;
  content: string;
  tags: string[];
  created_at: string;
}

export interface DecisionItem {
  id: string;
  title: string;
  context: string;
  chosen_solution: string;
  alternatives: string[];
  reasoning: string;
  status: 'active' | 'revised' | 'deprecated';
  conflict_flag: string | null;
  decided_at: string;
}

export interface MemoryItem {
  id: string;
  category: string;
  title: string;
  content: string;
  confidence: string;
  version: number;
  updated_at: string;
}

export interface TaskItem {
  id: string;
  title: string;
  description: string;
  status: string;
  priority: string;
  created_at: string;
}

export interface TimelineItem {
  id: string;
  event_type: string;
  title: string;
  description: string;
  created_at: string;
}

export interface SearchHit {
  chunk_id: string;
  document_id: string;
  document_title: string;
  source_type: string;
  category: string;
  snippet: string;
  score: number;
  match_sources: string[];
  related_nodes: string[];
  created_at: string;
}

export interface GraphNodeItem {
  id: string;
  label: string;
  type: string;
  description: string;
}

export interface GraphEdgeItem {
  id: string;
  source_node_id: string;
  target_node_id: string;
  relation: string;
  evidence: string;
  weight: number;
}

export interface ChatMsg {
  id: string;
  role: 'user' | 'assistant';
  content: string;
  citations: {
    document_id: string;
    title: string;
    source_type: string;
    snippet: string;
    score: number;
  }[];
  created_at: string;
}

export const api = {
  dashboard: () => req<DashboardData>('/dashboard'),
  documents: (category = '') =>
    req<{ documents: DocItem[] }>(`/documents${category ? `?category=${encodeURIComponent(category)}` : ''}`),
  ingestText: (body: {
    title: string;
    content: string;
    source_type: string;
    category?: string;
    tags?: string[];
  }) =>
    req('/ingest/text', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
    }),
  ingestFile: (formData: FormData) =>
    req('/ingest/file', {
      method: 'POST',
      body: formData,
    }),
  search: (q: string, category = '') =>
    req<{ results: SearchHit[] }>(
      `/search?q=${encodeURIComponent(q)}${category ? `&category=${encodeURIComponent(category)}` : ''}`
    ),
  graph: (type = '') =>
    req<{ nodes: GraphNodeItem[]; edges: GraphEdgeItem[] }>(
      `/graph${type ? `?type=${encodeURIComponent(type)}` : ''}`
    ),
  linkNodes: (source_node_id: string, target_node_id: string, relation = 'relates_to', evidence = 'Confirmed link') =>
    req('/graph/edges', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ source_node_id, target_node_id, relation, evidence }),
    }),
  decisions: () => req<{ decisions: DecisionItem[] }>('/decisions'),
  createDecision: (body: {
    title: string;
    context: string;
    chosen_solution: string;
    alternatives: string[];
    reasoning: string;
  }) =>
    req<{ decision: DecisionItem }>('/decisions', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
    }),
  updateDecision: (id: string, patch: { status?: string; note?: string; conflict_flag?: string | null }) =>
    req(`/decisions/${id}`, {
      method: 'PATCH',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(patch),
    }),
  memories: (category = '') =>
    req<{ memories: MemoryItem[] }>(`/memories${category ? `?category=${encodeURIComponent(category)}` : ''}`),
  tasks: () => req<{ tasks: TaskItem[] }>('/tasks'),
  createTask: (body: { title: string; description: string; priority: string }) =>
    req('/tasks', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
    }),
  updateTask: (id: string, status: string) =>
    req(`/tasks/${id}`, {
      method: 'PATCH',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ status }),
    }),
  timeline: () => req<{ events: TimelineItem[] }>('/timeline'),
  context: () =>
    req<{
      current: { version: number; content: string; trigger_reason: string; created_at: string };
      versions: { id: string; version: number; trigger_reason: string; created_at: string }[];
    }>('/context'),
  refreshContext: () =>
    req('/context/refresh', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ reason: 'Manual refresh from UI' }),
    }),
  chatHistory: () => req<{ messages: ChatMsg[] }>('/assistant/history'),
  askAssistant: (question: string) =>
    req<{
      id: string;
      answer: string;
      citations: ChatMsg['citations'];
      evidence_status: string;
      mode: string;
    }>('/assistant/ask', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ question }),
    }),
};

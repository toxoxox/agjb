// second-brain/backend/src/server.ts
import express from 'express';
import cors from 'cors';
import multer from 'multer';
import crypto from 'node:crypto';
import path from 'node:path';
import fs from 'node:fs';
import { db, UPLOADS_DIR } from './db/database.js';
import {
  ingestDocument,
  listDocuments,
  parseUploadedFile,
  suggestCategory,
} from './ingestion/ingestService.js';
import { hybridSearch } from './retrieval/hybridSearch.js';
import { getFullGraph, getSuggestedConnections, upsertEdge } from './graph/graphService.js';
import {
  createDecision,
  getDecisionRevisions,
  listDecisions,
  updateDecision,
} from './decisions/decisionService.js';
import {
  createMemory,
  getMemoryRevisions,
  listMemories,
  logTimelineEvent,
  updateMemoryWithRevision,
} from './memory/memoryService.js';
import {
  getLatestProjectContext,
  listProjectContextVersions,
  refreshProjectContext,
} from './context/contextService.js';
import { askAssistant, listChatHistory } from './ai/assistantService.js';
import type { MemoryCategory, SourceType } from './types.js';

const app = express();
const PORT = Number(process.env.PORT || 3141);

app.use(cors());
app.use(express.json({ limit: '10mb' }));

const upload = multer({
  dest: UPLOADS_DIR,
  limits: { fileSize: 25 * 1024 * 1024 },
});

// Health
app.get('/api/health', (_req, res) => {
  res.json({ ok: true, status: 'ready', timestamp: new Date().toISOString() });
});

// Dashboard summary
app.get('/api/dashboard', (_req, res) => {
  const counts = {
    documents: (db.prepare(`SELECT COUNT(*) AS c FROM documents`).get() as { c: number }).c,
    decisions: (db.prepare(`SELECT COUNT(*) AS c FROM decisions`).get() as { c: number }).c,
    active_conflicts: (
      db.prepare(`SELECT COUNT(*) AS c FROM decisions WHERE conflict_flag IS NOT NULL AND status = 'active'`).get() as {
        c: number;
      }
    ).c,
    graph_nodes: (db.prepare(`SELECT COUNT(*) AS c FROM graph_nodes`).get() as { c: number }).c,
    graph_edges: (db.prepare(`SELECT COUNT(*) AS c FROM graph_edges`).get() as { c: number }).c,
    open_tasks: (db.prepare(`SELECT COUNT(*) AS c FROM tasks WHERE status != 'done'`).get() as { c: number }).c,
  };

  const recentDocuments = listDocuments().slice(0, 6);
  const importantDecisions = listDecisions('active').slice(0, 5);
  const pendingTasks = db
    .prepare(`SELECT * FROM tasks WHERE status != 'done' ORDER BY created_at DESC LIMIT 6`)
    .all();
  const unresolvedIssues = listMemories('unresolved_questions').slice(0, 5);
  const recentActivity = db
    .prepare(`SELECT * FROM timeline_events ORDER BY created_at DESC LIMIT 10`)
    .all();
  const suggestedConnections = getSuggestedConnections(5);

  res.json({
    counts,
    recentDocuments,
    importantDecisions,
    pendingTasks,
    unresolvedIssues,
    recentActivity,
    suggestedConnections,
  });
});

// Documents & Ingestion
app.get('/api/documents', (req, res) => {
  const category = typeof req.query.category === 'string' ? req.query.category : undefined;
  const sourceType = typeof req.query.source_type === 'string' ? req.query.source_type : undefined;
  res.json({ documents: listDocuments(category, sourceType) });
});

app.get('/api/documents/:id', (req, res) => {
  const row = db.prepare(`SELECT * FROM documents WHERE id = ?`).get(req.params.id) as
    | Record<string, unknown>
    | undefined;
  if (!row) return res.status(404).json({ error: 'Document not found' });
  res.json({
    document: {
      ...row,
      tags: JSON.parse(String(row.tags || '[]')),
      metadata: JSON.parse(String(row.metadata || '{}')),
    },
  });
});

app.post('/api/ingest/text', async (req, res) => {
  try {
    const { title, content, source_type, category, tags } = req.body as {
      title?: string;
      content?: string;
      source_type?: SourceType;
      category?: MemoryCategory;
      tags?: string[];
    };
    if (!content || !content.trim()) {
      return res.status(400).json({ error: 'content is required' });
    }
    const result = await ingestDocument({
      title: title?.trim() || content.trim().slice(0, 60),
      content,
      source_type: source_type || 'note',
      category,
      tags,
    });
    refreshProjectContext(`Ingested: ${result.document.title}`);
    res.status(201).json(result);
  } catch (err) {
    res.status(500).json({ error: String(err) });
  }
});

app.post('/api/ingest/file', upload.single('file'), async (req, res) => {
  try {
    if (!req.file) return res.status(400).json({ error: 'file is required' });
    const parsed = await parseUploadedFile(req.file.path, req.file.originalname);
    const title = (req.body.title as string) || req.file.originalname;
    const category = (req.body.category as MemoryCategory) || suggestCategory(title, parsed.content, parsed.sourceType);
    const result = await ingestDocument({
      title,
      content: parsed.content,
      source_type: parsed.sourceType,
      category,
      file_path: req.file.path,
      metadata: { originalName: req.file.originalname, size: req.file.size },
    });
    refreshProjectContext(`File ingested: ${title}`);
    res.status(201).json(result);
  } catch (err) {
    res.status(500).json({ error: String(err) });
  }
});

// Hybrid Search
app.get('/api/search', async (req, res) => {
  try {
    const q = typeof req.query.q === 'string' ? req.query.q.trim() : '';
    if (!q) return res.json({ results: [] });
    const category = (typeof req.query.category === 'string' ? req.query.category : '') as MemoryCategory | '';
    const source_type = (typeof req.query.source_type === 'string' ? req.query.source_type : '') as SourceType | '';
    const limit = Number(req.query.limit || 12);
    const results = await hybridSearch(q, { category, source_type, limit });
    res.json({ results });
  } catch (err) {
    res.status(500).json({ error: String(err) });
  }
});

// Knowledge Graph
app.get('/api/graph', (req, res) => {
  const type = typeof req.query.type === 'string' ? req.query.type : undefined;
  res.json(getFullGraph(type));
});

app.post('/api/graph/edges', (req, res) => {
  const { source_node_id, target_node_id, relation, evidence } = req.body as {
    source_node_id: string;
    target_node_id: string;
    relation?: 'relates_to' | 'depends_on' | 'supports' | 'contradicts' | 'blocks';
    evidence?: string;
  };
  if (!source_node_id || !target_node_id) {
    return res.status(400).json({ error: 'source_node_id and target_node_id required' });
  }
  const edge = upsertEdge(source_node_id, target_node_id, relation || 'relates_to', evidence || 'Manual link');
  res.status(201).json({ edge });
});

// Decisions
app.get('/api/decisions', (req, res) => {
  const status = typeof req.query.status === 'string' ? req.query.status : undefined;
  res.json({ decisions: listDecisions(status) });
});

app.post('/api/decisions', (req, res) => {
  const { title, context, chosen_solution, alternatives, reasoning, related_document_ids } = req.body;
  if (!title || !chosen_solution) {
    return res.status(400).json({ error: 'title and chosen_solution are required' });
  }
  const decision = createDecision({
    title,
    context,
    chosen_solution,
    alternatives: Array.isArray(alternatives) ? alternatives : [],
    reasoning,
    related_document_ids: Array.isArray(related_document_ids) ? related_document_ids : [],
  });
  refreshProjectContext(`Decision added: ${title}`);
  res.status(201).json({ decision });
});

app.patch('/api/decisions/:id', (req, res) => {
  const updated = updateDecision(req.params.id, req.body);
  if (!updated) return res.status(404).json({ error: 'Decision not found' });
  refreshProjectContext(`Decision updated: ${updated.title}`);
  res.json({ decision: updated });
});

app.get('/api/decisions/:id/revisions', (req, res) => {
  res.json({ revisions: getDecisionRevisions(req.params.id) });
});

// Structured Memory
app.get('/api/memories', (req, res) => {
  const category = typeof req.query.category === 'string' ? req.query.category : undefined;
  res.json({ memories: listMemories(category) });
});

app.post('/api/memories', (req, res) => {
  const { category, title, content, confidence } = req.body;
  if (!category || !title || !content) {
    return res.status(400).json({ error: 'category, title, content required' });
  }
  const memory = createMemory({ category, title, content, confidence });
  res.status(201).json({ memory });
});

app.patch('/api/memories/:id', (req, res) => {
  const { content, change_reason } = req.body;
  if (!content) return res.status(400).json({ error: 'content is required' });
  const updated = updateMemoryWithRevision(req.params.id, content, change_reason);
  if (!updated) return res.status(404).json({ error: 'Memory not found' });
  res.json({ memory: updated });
});

app.get('/api/memories/:id/revisions', (req, res) => {
  res.json({ revisions: getMemoryRevisions(req.params.id) });
});

// Tasks
app.get('/api/tasks', (_req, res) => {
  const tasks = db.prepare(`SELECT * FROM tasks ORDER BY created_at DESC`).all();
  res.json({ tasks });
});

app.post('/api/tasks', (req, res) => {
  const { title, description, priority } = req.body;
  if (!title) return res.status(400).json({ error: 'title is required' });
  const id = crypto.randomUUID();
  const now = new Date().toISOString();
  db.prepare(
    `INSERT INTO tasks (id, title, description, status, priority, created_at, updated_at)
     VALUES (?, ?, ?, 'open', ?, ?, ?)`
  ).run(id, title, description || '', priority || 'medium', now, now);
  logTimelineEvent('task_update', `Task created: ${title}`, description || '', id, 'task');
  res.status(201).json({ id, title, description: description || '', status: 'open', priority: priority || 'medium' });
});

app.patch('/api/tasks/:id', (req, res) => {
  const { status, priority } = req.body;
  const existing = db.prepare(`SELECT * FROM tasks WHERE id = ?`).get(req.params.id) as
    | { id: string; title: string; status: string; priority: string }
    | undefined;
  if (!existing) return res.status(404).json({ error: 'Task not found' });
  const nextStatus = status || existing.status;
  const nextPriority = priority || existing.priority;
  const now = new Date().toISOString();
  db.prepare(`UPDATE tasks SET status = ?, priority = ?, updated_at = ? WHERE id = ?`).run(
    nextStatus,
    nextPriority,
    now,
    req.params.id
  );
  logTimelineEvent('task_update', `Task ${nextStatus}: ${existing.title}`, '', existing.id, 'task');
  res.json({ ...existing, status: nextStatus, priority: nextPriority, updated_at: now });
});

// Timeline
app.get('/api/timeline', (_req, res) => {
  const events = db.prepare(`SELECT * FROM timeline_events ORDER BY created_at DESC LIMIT 100`).all();
  res.json({ events });
});

// Living Project Context
app.get('/api/context', (_req, res) => {
  res.json({
    current: getLatestProjectContext(),
    versions: listProjectContextVersions(),
  });
});

app.post('/api/context/refresh', (req, res) => {
  const reason = (req.body?.reason as string) || 'Manual refresh';
  const current = refreshProjectContext(reason);
  res.json({ current, versions: listProjectContextVersions() });
});

// Grounded AI Assistant
app.get('/api/assistant/history', (_req, res) => {
  res.json({ messages: listChatHistory(40) });
});

app.post('/api/assistant/ask', async (req, res) => {
  try {
    const question = (req.body?.question as string)?.trim();
    if (!question) return res.status(400).json({ error: 'question is required' });
    const response = await askAssistant(question);
    res.json(response);
  } catch (err) {
    res.status(500).json({ error: String(err) });
  }
});

// Serve built frontend in production if present
const distDir = path.resolve(path.dirname(new URL(import.meta.url).pathname.replace(/^\/([A-Z]:)/, '$1')), '../../frontend/dist');
if (fs.existsSync(distDir)) {
  app.use(express.static(distDir));
  app.use((_req, res) => {
    res.sendFile(path.join(distDir, 'index.html'));
  });
}

app.listen(PORT, () => {
  console.log(`[second-brain] API listening on http://localhost:${PORT}`);
});

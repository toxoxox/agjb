// second-brain/backend/src/graph/graphService.ts
import crypto from 'node:crypto';
import { db } from '../db/database.js';
import type { EdgeType, GraphEdge, GraphNode, NodeType } from '../types.js';

export function upsertNode(
  label: string,
  type: NodeType,
  description = '',
  sourceId: string | null = null,
  metadata: Record<string, unknown> = {}
): GraphNode {
  const cleanLabel = label.trim().slice(0, 120);
  const existing = db
    .prepare(`SELECT * FROM graph_nodes WHERE label = ? AND type = ?`)
    .get(cleanLabel, type) as
    | {
        id: string;
        label: string;
        type: NodeType;
        description: string;
        source_id: string | null;
        metadata: string;
        created_at: string;
      }
    | undefined;

  if (existing) {
    if (description && !existing.description) {
      db.prepare(`UPDATE graph_nodes SET description = ? WHERE id = ?`).run(description, existing.id);
      existing.description = description;
    }
    return { ...existing, metadata: JSON.parse(existing.metadata || '{}') };
  }

  const id = crypto.randomUUID();
  const now = new Date().toISOString();
  db.prepare(
    `INSERT INTO graph_nodes (id, label, type, description, source_id, metadata, created_at)
     VALUES (?, ?, ?, ?, ?, ?, ?)`
  ).run(id, cleanLabel, type, description, sourceId, JSON.stringify(metadata), now);

  return {
    id,
    label: cleanLabel,
    type,
    description,
    source_id: sourceId,
    metadata,
    created_at: now,
  };
}

export function upsertEdge(
  sourceNodeId: string,
  targetNodeId: string,
  relation: EdgeType,
  evidence = '',
  sourceDocumentId: string | null = null,
  weight = 1.0
): GraphEdge | null {
  if (sourceNodeId === targetNodeId) return null;
  const existing = db
    .prepare(
      `SELECT * FROM graph_edges WHERE source_node_id = ? AND target_node_id = ? AND relation = ?`
    )
    .get(sourceNodeId, targetNodeId, relation) as GraphEdge | undefined;

  if (existing) {
    db.prepare(`UPDATE graph_edges SET weight = weight + 0.25 WHERE id = ?`).run(existing.id);
    return { ...existing, weight: existing.weight + 0.25 };
  }

  const id = crypto.randomUUID();
  const now = new Date().toISOString();
  db.prepare(
    `INSERT INTO graph_edges (id, source_node_id, target_node_id, relation, weight, evidence, source_document_id, created_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?)`
  ).run(id, sourceNodeId, targetNodeId, relation, weight, evidence.slice(0, 300), sourceDocumentId, now);

  return {
    id,
    source_node_id: sourceNodeId,
    target_node_id: targetNodeId,
    relation,
    weight,
    evidence,
    source_document_id: sourceDocumentId,
    created_at: now,
  };
}

// Deterministic contextual entity & relationship extraction from ingested text
export function extractAndLinkEntities(
  documentId: string,
  title: string,
  content: string,
  tags: string[]
): { nodes: GraphNode[]; edges: GraphEdge[] } {
  const docNode = upsertNode(title, 'document', content.slice(0, 180), documentId);
  const createdNodes: GraphNode[] = [docNode];
  const createdEdges: GraphEdge[] = [];

  const lines = content.split(/\r?\n/);

  const patterns: { regex: RegExp; type: NodeType; relation: EdgeType }[] = [
    { regex: /\b(?:decision|decided|chose|selected)\s*[:\-]\s*(.{4,90})/i, type: 'decision', relation: 'derived_from' },
    { regex: /\b(?:problem|issue|bug|blocker|error)\s*[:\-]\s*(.{4,90})/i, type: 'problem', relation: 'mentions' },
    { regex: /\b(?:feature|module|system|component)\s*[:\-]\s*(.{4,90})/i, type: 'feature', relation: 'implements' },
    { regex: /\b(?:task|todo|action item)\s*[:\-]\s*(.{4,90})/i, type: 'task', relation: 'derived_from' },
    { regex: /\b(?:idea|proposal|concept)\s*[:\-]\s*(.{4,90})/i, type: 'idea', relation: 'derived_from' },
    { regex: /\b(?:milestone|release|phase)\s*[:\-]\s*(.{4,90})/i, type: 'milestone', relation: 'relates_to' },
    { regex: /\b(?:research|finding|benchmark)\s*[:\-]\s*(.{4,90})/i, type: 'research', relation: 'supports' },
    { regex: /\b(?:owner|author|by|attendees?)\s*[:\-]\s*([A-Z][a-z]+(?:\s+[A-Z][a-z]+)?)/, type: 'person', relation: 'decided_by' },
  ];

  for (const line of lines) {
    const trimmed = line.trim();
    if (!trimmed) continue;
    for (const p of patterns) {
      const m = trimmed.match(p.regex);
      if (m && m[1]) {
        const label = m[1].replace(/[*`#]/g, '').trim().slice(0, 80);
        if (label.length >= 3) {
          const node = upsertNode(label, p.type, trimmed.slice(0, 200), documentId);
          createdNodes.push(node);
          const edge = upsertEdge(node.id, docNode.id, p.relation, trimmed, documentId);
          if (edge) createdEdges.push(edge);
        }
      }
    }
  }

  // Link shared tags as features/research concepts and cross-link existing nodes mentioned in content
  for (const tag of tags.slice(0, 8)) {
    const clean = tag.trim();
    if (clean.length < 2) continue;
    const tagNode = upsertNode(clean, 'feature', `Tagged concept: ${clean}`, null);
    createdNodes.push(tagNode);
    const edge = upsertEdge(docNode.id, tagNode.id, 'relates_to', `Tagged with ${clean}`, documentId);
    if (edge) createdEdges.push(edge);
  }

  // Cross-link to existing non-document nodes whose labels appear verbatim in this document
  const existingNodes = db
    .prepare(`SELECT id, label, type FROM graph_nodes WHERE type != 'document' LIMIT 250`)
    .all() as { id: string; label: string; type: NodeType }[];

  const lowerContent = content.toLowerCase();
  for (const n of existingNodes) {
    if (n.label.length >= 4 && lowerContent.includes(n.label.toLowerCase())) {
      const edge = upsertEdge(docNode.id, n.id, 'mentions', `Referenced in "${title}"`, documentId);
      if (edge) createdEdges.push(edge);
    }
  }

  return { nodes: createdNodes, edges: createdEdges };
}

export function getFullGraph(typeFilter?: string) {
  const nodesRaw = (
    typeFilter
      ? db.prepare(`SELECT * FROM graph_nodes WHERE type = ? ORDER BY created_at DESC`).all(typeFilter)
      : db.prepare(`SELECT * FROM graph_nodes ORDER BY created_at DESC`).all()
  ) as {
    id: string;
    label: string;
    type: NodeType;
    description: string;
    source_id: string | null;
    metadata: string;
    created_at: string;
  }[];

  const nodeIds = new Set(nodesRaw.map((n) => n.id));
  const edgesRaw = db.prepare(`SELECT * FROM graph_edges ORDER BY weight DESC`).all() as unknown as GraphEdge[];
  const edges = edgesRaw.filter((e) => nodeIds.has(e.source_node_id) && nodeIds.has(e.target_node_id));

  return {
    nodes: nodesRaw.map((n) => ({ ...n, metadata: JSON.parse(n.metadata || '{}') })),
    edges,
  };
}

export function getSuggestedConnections(limit = 6) {
  // Suggest document pairs that share significant keyword overlap but have no direct edge yet
  const docs = db
    .prepare(`SELECT id, title, category, tags FROM documents ORDER BY created_at DESC LIMIT 30`)
    .all() as { id: string; title: string; category: string; tags: string }[];

  const existingEdges = new Set(
    (
      db.prepare(`SELECT source_node_id, target_node_id FROM graph_edges`).all() as {
        source_node_id: string;
        target_node_id: string;
      }[]
    ).flatMap((e) => [`${e.source_node_id}:${e.target_node_id}`, `${e.target_node_id}:${e.source_node_id}`])
  );

  const docNodeMap = new Map<string, string>();
  const docNodes = db
    .prepare(`SELECT id, source_id FROM graph_nodes WHERE type = 'document' AND source_id IS NOT NULL`)
    .all() as { id: string; source_id: string }[];
  for (const dn of docNodes) docNodeMap.set(dn.source_id, dn.id);

  const suggestions: {
    source_title: string;
    target_title: string;
    source_node_id: string;
    target_node_id: string;
    reason: string;
  }[] = [];

  for (let i = 0; i < docs.length; i++) {
    for (let j = i + 1; j < docs.length; j++) {
      const a = docs[i];
      const b = docs[j];
      const na = docNodeMap.get(a.id);
      const nb = docNodeMap.get(b.id);
      if (!na || !nb) continue;
      if (existingEdges.has(`${na}:${nb}`)) continue;

      const tagsA = new Set((JSON.parse(a.tags || '[]') as string[]).map((t) => t.toLowerCase()));
      const tagsB = new Set((JSON.parse(b.tags || '[]') as string[]).map((t) => t.toLowerCase()));
      const shared = [...tagsA].filter((t) => tagsB.has(t));

      if (shared.length > 0 || a.category === b.category) {
        suggestions.push({
          source_title: a.title,
          target_title: b.title,
          source_node_id: na,
          target_node_id: nb,
          reason:
            shared.length > 0
              ? `Shared concepts: ${shared.join(', ')}`
              : `Same memory domain: ${a.category.replace('_', ' ')}`,
        });
      }
      if (suggestions.length >= limit) return suggestions;
    }
  }

  return suggestions;
}

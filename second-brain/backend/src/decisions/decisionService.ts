// second-brain/backend/src/decisions/decisionService.ts
import crypto from 'node:crypto';
import { db } from '../db/database.js';
import { upsertEdge, upsertNode } from '../graph/graphService.js';
import { logTimelineEvent } from '../memory/memoryService.js';
import type { DecisionRecord, DecisionStatus } from '../types.js';

function tokenize(text: string): Set<string> {
  return new Set(
    text
      .toLowerCase()
      .replace(/[^a-z0-9\s]/g, ' ')
      .split(/\s+/)
      .filter((w) => w.length > 3)
  );
}

// Detect potential conflicts with existing active decisions without silently replacing them
function detectConflict(title: string, chosenSolution: string): { id: string; title: string } | null {
  const active = db
    .prepare(`SELECT id, title, chosen_solution FROM decisions WHERE status = 'active'`)
    .all() as { id: string; title: string; chosen_solution: string }[];

  const newTitleTokens = tokenize(title);
  const newSolTokens = tokenize(chosenSolution);

  for (const d of active) {
    const oldTitleTokens = tokenize(d.title);
    let titleOverlap = 0;
    for (const t of newTitleTokens) if (oldTitleTokens.has(t)) titleOverlap++;

    if (titleOverlap >= 2) {
      const oldSolTokens = tokenize(d.chosen_solution);
      let solOverlap = 0;
      for (const t of newSolTokens) if (oldSolTokens.has(t)) solOverlap++;
      const union = new Set([...newSolTokens, ...oldSolTokens]).size || 1;
      const jaccard = solOverlap / union;
      // Same topic (title overlap >= 2) but divergent solution (low similarity)
      if (jaccard < 0.45) {
        return { id: d.id, title: d.title };
      }
    }
  }
  return null;
}

export function createDecision(input: {
  title: string;
  context?: string;
  chosen_solution: string;
  alternatives?: string[];
  reasoning?: string;
  status?: DecisionStatus;
  related_document_ids?: string[];
  decided_at?: string;
}): DecisionRecord {
  const id = crypto.randomUUID();
  const now = new Date().toISOString();
  const decidedAt = input.decided_at || now;
  const status: DecisionStatus = input.status || 'active';
  const alternatives = input.alternatives ?? [];
  const relatedDocs = input.related_document_ids ?? [];

  const conflict = status === 'active' ? detectConflict(input.title, input.chosen_solution) : null;
  const conflictFlag = conflict
    ? `Potential conflict with active decision "${conflict.title}" (${conflict.id})`
    : null;

  db.prepare(
    `INSERT INTO decisions
      (id, title, context, chosen_solution, alternatives, reasoning, status, conflict_flag, related_document_ids, decided_at, created_at, updated_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
  ).run(
    id,
    input.title,
    input.context || '',
    input.chosen_solution,
    JSON.stringify(alternatives),
    input.reasoning || '',
    status,
    conflictFlag,
    JSON.stringify(relatedDocs),
    decidedAt,
    now,
    now
  );

  // Add to Knowledge Graph
  const node = upsertNode(input.title, 'decision', input.chosen_solution, id);
  if (conflict) {
    const oldNode = upsertNode(conflict.title, 'decision', '', conflict.id);
    upsertEdge(node.id, oldNode.id, 'contradicts', conflictFlag || 'Conflicting decision', null);
    logTimelineEvent('conflict_flagged', `Decision conflict flagged: ${input.title}`, conflictFlag || '', id, 'decision');
  }

  for (const docId of relatedDocs) {
    const docNode = db
      .prepare(`SELECT id FROM graph_nodes WHERE type = 'document' AND source_id = ?`)
      .get(docId) as { id: string } | undefined;
    if (docNode) {
      upsertEdge(node.id, docNode.id, 'supports', `Linked to decision "${input.title}"`, docId);
    }
  }

  logTimelineEvent('decision', `Decision recorded: ${input.title}`, input.chosen_solution, id, 'decision');

  return {
    id,
    title: input.title,
    context: input.context || '',
    chosen_solution: input.chosen_solution,
    alternatives,
    reasoning: input.reasoning || '',
    status,
    conflict_flag: conflictFlag,
    related_document_ids: relatedDocs,
    decided_at: decidedAt,
    created_at: now,
    updated_at: now,
  };
}

export function updateDecision(
  id: string,
  patch: {
    status?: DecisionStatus;
    chosen_solution?: string;
    reasoning?: string;
    conflict_flag?: string | null;
    note?: string;
  }
): DecisionRecord | null {
  const row = db.prepare(`SELECT * FROM decisions WHERE id = ?`).get(id) as
    | (Omit<DecisionRecord, 'alternatives' | 'related_document_ids'> & {
        alternatives: string;
        related_document_ids: string;
      })
    | undefined;
  if (!row) return null;

  const now = new Date().toISOString();
  const nextStatus = patch.status ?? row.status;
  const nextSolution = patch.chosen_solution ?? row.chosen_solution;
  const nextReasoning = patch.reasoning ?? row.reasoning;
  const nextConflict = patch.conflict_flag !== undefined ? patch.conflict_flag : row.conflict_flag;

  db.prepare(
    `INSERT INTO decision_revisions (id, decision_id, previous_status, new_status, previous_solution, new_solution, note, created_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?)`
  ).run(crypto.randomUUID(), id, row.status, nextStatus, row.chosen_solution, nextSolution, patch.note || '', now);

  db.prepare(
    `UPDATE decisions SET status = ?, chosen_solution = ?, reasoning = ?, conflict_flag = ?, updated_at = ? WHERE id = ?`
  ).run(nextStatus, nextSolution, nextReasoning, nextConflict, now, id);

  if (nextStatus !== row.status) {
    logTimelineEvent(
      'direction_change',
      `Decision ${nextStatus}: ${row.title}`,
      patch.note || `Status changed from ${row.status} to ${nextStatus}`,
      id,
      'decision'
    );
  }

  return {
    ...row,
    status: nextStatus,
    chosen_solution: nextSolution,
    reasoning: nextReasoning,
    conflict_flag: nextConflict,
    alternatives: JSON.parse(row.alternatives || '[]'),
    related_document_ids: JSON.parse(row.related_document_ids || '[]'),
    updated_at: now,
  };
}

export function listDecisions(status?: string): DecisionRecord[] {
  const rows = (
    status
      ? db.prepare(`SELECT * FROM decisions WHERE status = ? ORDER BY decided_at DESC`).all(status)
      : db.prepare(`SELECT * FROM decisions ORDER BY decided_at DESC`).all()
  ) as (Omit<DecisionRecord, 'alternatives' | 'related_document_ids'> & {
    alternatives: string;
    related_document_ids: string;
  })[];

  return rows.map((r) => ({
    ...r,
    alternatives: JSON.parse(r.alternatives || '[]'),
    related_document_ids: JSON.parse(r.related_document_ids || '[]'),
  }));
}

export function getDecisionRevisions(decisionId: string) {
  return db
    .prepare(`SELECT * FROM decision_revisions WHERE decision_id = ? ORDER BY created_at DESC`)
    .all(decisionId);
}

// second-brain/backend/src/memory/memoryService.ts
import crypto from 'node:crypto';
import { db } from '../db/database.js';
import type { MemoryCategory, MemoryRecord } from '../types.js';

export function logTimelineEvent(
  eventType:
    | 'decision'
    | 'ingestion'
    | 'milestone'
    | 'task_update'
    | 'direction_change'
    | 'discussion'
    | 'memory_revision'
    | 'conflict_flagged',
  title: string,
  description: string,
  entityId: string | null = null,
  entityType: string | null = null
) {
  const id = crypto.randomUUID();
  const now = new Date().toISOString();
  db.prepare(
    `INSERT INTO timeline_events (id, event_type, title, description, entity_id, entity_type, created_at)
     VALUES (?, ?, ?, ?, ?, ?, ?)`
  ).run(id, eventType, title, description.slice(0, 500), entityId, entityType, now);
  return id;
}

export function createMemory(input: {
  category: MemoryCategory;
  title: string;
  content: string;
  confidence?: 'confirmed' | 'assumption' | 'inferred';
  source_document_id?: string | null;
}): MemoryRecord {
  const id = crypto.randomUUID();
  const now = new Date().toISOString();
  const confidence = input.confidence ?? 'confirmed';

  db.prepare(
    `INSERT INTO memories (id, category, title, content, status, confidence, source_document_id, version, created_at, updated_at)
     VALUES (?, ?, ?, ?, 'active', ?, ?, 1, ?, ?)`
  ).run(id, input.category, input.title, input.content, confidence, input.source_document_id ?? null, now, now);

  return {
    id,
    category: input.category,
    title: input.title,
    content: input.content,
    status: 'active',
    confidence,
    source_document_id: input.source_document_id ?? null,
    version: 1,
    created_at: now,
    updated_at: now,
  };
}

// Preserves historical context: never silently overwrites
export function updateMemoryWithRevision(
  id: string,
  newContent: string,
  changeReason = 'Updated from new project information'
): MemoryRecord | null {
  const existing = db.prepare(`SELECT * FROM memories WHERE id = ?`).get(id) as MemoryRecord | undefined;
  if (!existing) return null;

  const now = new Date().toISOString();
  const nextVersion = existing.version + 1;

  db.prepare(
    `INSERT INTO memory_revisions (id, memory_id, version, previous_content, new_content, change_reason, created_at)
     VALUES (?, ?, ?, ?, ?, ?, ?)`
  ).run(crypto.randomUUID(), id, nextVersion, existing.content, newContent, changeReason, now);

  db.prepare(`UPDATE memories SET content = ?, version = ?, updated_at = ? WHERE id = ?`).run(
    newContent,
    nextVersion,
    now,
    id
  );

  logTimelineEvent('memory_revision', `Memory revised: ${existing.title}`, changeReason, id, 'memory');

  return { ...existing, content: newContent, version: nextVersion, updated_at: now };
}

export function listMemories(category?: string): MemoryRecord[] {
  if (category) {
    return db
      .prepare(`SELECT * FROM memories WHERE category = ? ORDER BY updated_at DESC`)
      .all(category) as unknown as MemoryRecord[];
  }
  return db.prepare(`SELECT * FROM memories ORDER BY updated_at DESC`).all() as unknown as MemoryRecord[];
}

export function getMemoryRevisions(memoryId: string) {
  return db
    .prepare(`SELECT * FROM memory_revisions WHERE memory_id = ? ORDER BY version DESC`)
    .all(memoryId);
}

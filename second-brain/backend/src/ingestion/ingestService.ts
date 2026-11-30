// second-brain/backend/src/ingestion/ingestService.ts
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { db } from '../db/database.js';
import { float32ToBuffer, generateEmbedding } from '../retrieval/embeddings.js';
import { extractAndLinkEntities } from '../graph/graphService.js';
import { createMemory, logTimelineEvent } from '../memory/memoryService.js';
import type { DocumentRecord, MemoryCategory, SourceType } from '../types.js';

export function chunkText(text: string, maxChars = 900, overlap = 120): string[] {
  const cleaned = text.replace(/\r\n/g, '\n').trim();
  if (!cleaned) return [];
  if (cleaned.length <= maxChars) return [cleaned];

  const chunks: string[] = [];
  let start = 0;
  while (start < cleaned.length) {
    let end = Math.min(start + maxChars, cleaned.length);
    if (end < cleaned.length) {
      const nl = cleaned.lastIndexOf('\n', end);
      if (nl > start + maxChars * 0.5) end = nl;
    }
    chunks.push(cleaned.slice(start, end).trim());
    if (end >= cleaned.length) break;
    start = Math.max(0, end - overlap);
  }
  return chunks.filter(Boolean);
}

export function suggestCategory(title: string, content: string, sourceType: SourceType): MemoryCategory {
  const text = `${title}\n${content}`.toLowerCase();
  if (sourceType === 'meeting' || /\b(meeting|standup|sync|attendees|agenda)\b/.test(text)) return 'meetings';
  if (sourceType === 'idea' || /\b(idea|brainstorm|concept|proposal|what if)\b/.test(text)) return 'ideas';
  if (sourceType === 'code' || /\b(architecture|schema|endpoint|api|implementation|spec)\b/.test(text)) return 'tech_specs';
  if (/\b(decided|decision|adr|tradeoff|chosen solution)\b/.test(text)) return 'decisions';
  if (/\b(todo|task|blocker|sprint|milestone|next step)\b/.test(text)) return 'ongoing_tasks';
  if (/\b(lesson|postmortem|retrospective|mistake|learned)\b/.test(text)) return 'lessons_learned';
  if (/\b(unresolved|open question|unknown|investigate|tbd)\b/.test(text)) return 'unresolved_questions';
  if (/\b(research|benchmark|paper|study|comparison)\b/.test(text)) return 'research';
  return 'core_context';
}

export function extractAutoTags(title: string, content: string): string[] {
  const tags = new Set<string>();
  const hashMatches = content.match(/#([a-zA-Z0-9_\-]{2,24})/g) || [];
  for (const m of hashMatches) tags.add(m.slice(1).toLowerCase());

  const keywords = [
    'architecture', 'api', 'database', 'sqlite', 'react', 'typescript', 'lua', 'python',
    'ui', 'ux', 'search', 'graph', 'rag', 'memory', 'decision', 'security', 'performance',
    'roadmap', 'bug', 'refactor', 'deployment',
  ];
  const lower = `${title} ${content}`.toLowerCase();
  for (const kw of keywords) {
    if (lower.includes(kw)) tags.add(kw);
    if (tags.size >= 6) break;
  }
  return Array.from(tags);
}

export async function parseUploadedFile(filePath: string, originalName: string): Promise<{
  content: string;
  sourceType: SourceType;
}> {
  const ext = path.extname(originalName).toLowerCase();

  if (ext === '.md' || ext === '.markdown') {
    return { content: fs.readFileSync(filePath, 'utf8'), sourceType: 'markdown' };
  }
  if (ext === '.txt') {
    return { content: fs.readFileSync(filePath, 'utf8'), sourceType: 'txt' };
  }
  if (['.ts', '.tsx', '.js', '.jsx', '.py', '.lua', '.json', '.sql', '.go', '.rs', '.cpp', '.h', '.css', '.html'].includes(ext)) {
    return { content: fs.readFileSync(filePath, 'utf8'), sourceType: 'code' };
  }
  if (ext === '.pdf') {
    const pdfParse = (await import('pdf-parse')).default;
    const data = await pdfParse(fs.readFileSync(filePath));
    return { content: data.text || '[Empty PDF]', sourceType: 'pdf' };
  }
  if (ext === '.docx') {
    const mammoth = await import('mammoth');
    const result = await mammoth.extractRawText({ path: filePath });
    return { content: result.value || '[Empty DOCX]', sourceType: 'docx' };
  }
  if (['.png', '.jpg', '.jpeg', '.webp', '.bmp'].includes(ext)) {
    const Tesseract = await import('tesseract.js');
    const result = await Tesseract.recognize(filePath, 'eng');
    return { content: result.data.text?.trim() || '[No OCR text detected]', sourceType: 'image_ocr' };
  }

  return { content: fs.readFileSync(filePath, 'utf8'), sourceType: 'txt' };
}

export async function ingestDocument(input: {
  title: string;
  content: string;
  source_type?: SourceType;
  category?: MemoryCategory;
  file_path?: string | null;
  tags?: string[];
  metadata?: Record<string, unknown>;
}): Promise<{ document: DocumentRecord; chunkCount: number; graphNodesAdded: number; graphEdgesAdded: number }> {
  const id = crypto.randomUUID();
  const now = new Date().toISOString();
  const sourceType: SourceType = input.source_type ?? 'note';
  const category: MemoryCategory = input.category ?? suggestCategory(input.title, input.content, sourceType);
  const tags = input.tags && input.tags.length > 0 ? input.tags : extractAutoTags(input.title, input.content);
  const summary = input.content.replace(/\s+/g, ' ').trim().slice(0, 260);

  db.prepare(
    `INSERT INTO documents (id, title, source_type, category, file_path, content, summary, tags, metadata, created_at, updated_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
  ).run(
    id,
    input.title.trim() || 'Untitled Entry',
    sourceType,
    category,
    input.file_path ?? null,
    input.content,
    summary,
    JSON.stringify(tags),
    JSON.stringify(input.metadata ?? {}),
    now,
    now
  );

  // Chunk, embed, and index in FTS5
  const chunks = chunkText(input.content);
  for (let i = 0; i < chunks.length; i++) {
    const chunkId = crypto.randomUUID();
    const chunkContent = chunks[i];
    const tokenCount = chunkContent.split(/\s+/).length;
    const emb = await generateEmbedding(`${input.title}\n${chunkContent}`);

    db.prepare(
      `INSERT INTO chunks (id, document_id, chunk_index, content, token_count, embedding, created_at)
       VALUES (?, ?, ?, ?, ?, ?, ?)`
    ).run(chunkId, id, i, chunkContent, tokenCount, float32ToBuffer(emb), now);

    db.prepare(
      `INSERT INTO chunks_fts (chunk_id, document_id, title, content) VALUES (?, ?, ?, ?)`
    ).run(chunkId, id, input.title, chunkContent);
  }

  // Extract entities & relationships into Knowledge Graph
  const graphResult = extractAndLinkEntities(id, input.title, input.content, tags);

  // Mirror into structured memory
  createMemory({
    category,
    title: input.title,
    content: summary,
    confidence: 'confirmed',
    source_document_id: id,
  });

  // Record in Timeline
  logTimelineEvent('ingestion', `Ingested: ${input.title}`, `${sourceType} · ${category.replace('_', ' ')}`, id, 'document');

  return {
    document: {
      id,
      title: input.title,
      source_type: sourceType,
      category,
      file_path: input.file_path ?? null,
      content: input.content,
      summary,
      tags,
      metadata: input.metadata ?? {},
      created_at: now,
      updated_at: now,
    },
    chunkCount: chunks.length,
    graphNodesAdded: graphResult.nodes.length,
    graphEdgesAdded: graphResult.edges.length,
  };
}

export function listDocuments(category?: string, sourceType?: string): DocumentRecord[] {
  let sql = `SELECT * FROM documents WHERE 1=1`;
  const params: string[] = [];
  if (category) {
    sql += ` AND category = ?`;
    params.push(category);
  }
  if (sourceType) {
    sql += ` AND source_type = ?`;
    params.push(sourceType);
  }
  sql += ` ORDER BY created_at DESC`;

  const rows = db.prepare(sql).all(...params) as (Omit<DocumentRecord, 'tags' | 'metadata'> & {
    tags: string;
    metadata: string;
  })[];

  return rows.map((r) => ({
    ...r,
    tags: JSON.parse(r.tags || '[]'),
    metadata: JSON.parse(r.metadata || '{}'),
  }));
}

// second-brain/backend/src/retrieval/hybridSearch.ts
import { db } from '../db/database.js';
import { bufferToFloat32, cosineSimilarity, generateEmbedding } from './embeddings.js';
import type { MemoryCategory, SearchResult, SourceType } from '../types.js';

export interface SearchFilters {
  category?: MemoryCategory | '';
  source_type?: SourceType | '';
  limit?: number;
}

function sanitizeFtsQuery(raw: string): string {
  const terms = raw
    .replace(/[^a-zA-Z0-9_\-\s]/g, ' ')
    .trim()
    .split(/\s+/)
    .filter((t) => t.length > 1)
    .slice(0, 12);
  if (terms.length === 0) return '';
  return terms.map((t) => `"${t}"`).join(' OR ');
}

export async function hybridSearch(query: string, filters: SearchFilters = {}): Promise<SearchResult[]> {
  const limit = Math.min(Math.max(filters.limit ?? 10, 1), 40);
  const k = 60;
  const rrfScores = new Map<string, number>();
  const matchSources = new Map<string, Set<'fts' | 'vector' | 'graph'>>();

  const addHit = (chunkId: string, rank: number, source: 'fts' | 'vector' | 'graph', boost = 1.0) => {
    rrfScores.set(chunkId, (rrfScores.get(chunkId) ?? 0) + boost * (1 / (k + rank)));
    if (!matchSources.has(chunkId)) matchSources.set(chunkId, new Set());
    matchSources.get(chunkId)!.add(source);
  };

  // 1. FTS5 full-text search (BM25)
  const ftsQuery = sanitizeFtsQuery(query);
  if (ftsQuery) {
    try {
      const ftsRows = db
        .prepare(
          `SELECT chunk_id, bm25(chunks_fts) AS rank_score
           FROM chunks_fts
           WHERE chunks_fts MATCH ?
           ORDER BY rank_score
           LIMIT ?`
        )
        .all(ftsQuery, limit * 3) as { chunk_id: string; rank_score: number }[];
      ftsRows.forEach((row, idx) => addHit(row.chunk_id, idx + 1, 'fts', 1.15));
    } catch {
      // Ignore malformed FTS edge cases
    }
  }

  // 2. Vector similarity search
  const queryVec = await generateEmbedding(query);
  const allChunks = db
    .prepare(
      `SELECT c.id, c.document_id, c.embedding, d.category, d.source_type
       FROM chunks c
       JOIN documents d ON d.id = c.document_id
       WHERE c.embedding IS NOT NULL`
    )
    .all() as {
    id: string;
    document_id: string;
    embedding: Uint8Array;
    category: MemoryCategory;
    source_type: SourceType;
  }[];

  const vecScored: { id: string; sim: number }[] = [];
  for (const row of allChunks) {
    if (filters.category && row.category !== filters.category) continue;
    if (filters.source_type && row.source_type !== filters.source_type) continue;
    const vec = bufferToFloat32(row.embedding);
    const sim = cosineSimilarity(queryVec, vec);
    if (sim > 0.05) {
      vecScored.push({ id: row.id, sim });
    }
  }
  vecScored.sort((a, b) => b.sim - a.sim);
  vecScored.slice(0, limit * 3).forEach((item, idx) => addHit(item.id, idx + 1, 'vector', 1.0));

  // 3. Relationship-based retrieval (1-hop graph expansion on matching node labels)
  const qTerms = query
    .toLowerCase()
    .replace(/[^a-z0-9_\-\s]/g, ' ')
    .split(/\s+/)
    .filter((t) => t.length > 2)
    .slice(0, 6);

  const relatedDocIds = new Set<string>();
  const docRelatedNodes = new Map<string, Set<string>>();

  if (qTerms.length > 0) {
    const nodes = db.prepare(`SELECT id, label, type, source_id FROM graph_nodes`).all() as {
      id: string;
      label: string;
      type: string;
      source_id: string | null;
    }[];

    const matchedNodeIds = new Set<string>();
    for (const n of nodes) {
      const lower = n.label.toLowerCase();
      if (qTerms.some((t) => lower.includes(t))) {
        matchedNodeIds.add(n.id);
      }
    }

    if (matchedNodeIds.size > 0) {
      const edges = db
        .prepare(
          `SELECT e.source_node_id, e.target_node_id, e.source_document_id,
                  ns.label AS src_label, nt.label AS tgt_label
           FROM graph_edges e
           JOIN graph_nodes ns ON ns.id = e.source_node_id
           JOIN graph_nodes nt ON nt.id = e.target_node_id`
        )
        .all() as {
        source_node_id: string;
        target_node_id: string;
        source_document_id: string | null;
        src_label: string;
        tgt_label: string;
      }[];

      for (const e of edges) {
        if (matchedNodeIds.has(e.source_node_id) || matchedNodeIds.has(e.target_node_id)) {
          if (e.source_document_id) {
            relatedDocIds.add(e.source_document_id);
            if (!docRelatedNodes.has(e.source_document_id)) {
              docRelatedNodes.set(e.source_document_id, new Set());
            }
            docRelatedNodes.get(e.source_document_id)!.add(e.src_label);
            docRelatedNodes.get(e.source_document_id)!.add(e.tgt_label);
          }
        }
      }
    }
  }

  if (relatedDocIds.size > 0) {
    let rank = 1;
    for (const docId of relatedDocIds) {
      const firstChunk = db
        .prepare(`SELECT id FROM chunks WHERE document_id = ? ORDER BY chunk_index ASC LIMIT 1`)
        .get(docId) as { id: string } | undefined;
      if (firstChunk) {
        addHit(firstChunk.id, rank++, 'graph', 0.85);
      }
    }
  }

  const rankedIds = Array.from(rrfScores.entries())
    .sort((a, b) => b[1] - a[1])
    .slice(0, limit * 2);

  const results: SearchResult[] = [];
  for (const [chunkId, score] of rankedIds) {
    const row = db
      .prepare(
        `SELECT c.id AS chunk_id, c.document_id, c.content, c.created_at,
                d.title AS document_title, d.source_type, d.category
         FROM chunks c
         JOIN documents d ON d.id = c.document_id
         WHERE c.id = ?`
      )
      .get(chunkId) as
      | {
          chunk_id: string;
          document_id: string;
          content: string;
          created_at: string;
          document_title: string;
          source_type: SourceType;
          category: MemoryCategory;
        }
      | undefined;

    if (!row) continue;
    if (filters.category && row.category !== filters.category) continue;
    if (filters.source_type && row.source_type !== filters.source_type) continue;

    results.push({
      chunk_id: row.chunk_id,
      document_id: row.document_id,
      document_title: row.document_title,
      source_type: row.source_type,
      category: row.category,
      snippet: row.content.slice(0, 420),
      score: Number(score.toFixed(4)),
      match_sources: Array.from(matchSources.get(chunkId) ?? []),
      related_nodes: Array.from(docRelatedNodes.get(row.document_id) ?? []).slice(0, 6),
      created_at: row.created_at,
    });

    if (results.length >= limit) break;
  }

  return results;
}

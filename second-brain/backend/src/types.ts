// second-brain/backend/src/types.ts

export type SourceType =
  | 'markdown'
  | 'pdf'
  | 'docx'
  | 'txt'
  | 'image_ocr'
  | 'code'
  | 'note'
  | 'meeting'
  | 'idea'
  | 'link';

export type MemoryCategory =
  | 'core_context'
  | 'decisions'
  | 'ongoing_tasks'
  | 'ideas'
  | 'research'
  | 'tech_specs'
  | 'meetings'
  | 'lessons_learned'
  | 'unresolved_questions';

export type DecisionStatus = 'active' | 'revised' | 'deprecated';

export type NodeType =
  | 'person'
  | 'decision'
  | 'idea'
  | 'task'
  | 'document'
  | 'feature'
  | 'problem'
  | 'research'
  | 'event'
  | 'milestone';

export type EdgeType =
  | 'decided_by'
  | 'depends_on'
  | 'contradicts'
  | 'supports'
  | 'relates_to'
  | 'derived_from'
  | 'blocks'
  | 'implements'
  | 'mentions';

export interface DocumentRecord {
  id: string;
  title: string;
  source_type: SourceType;
  category: MemoryCategory;
  file_path: string | null;
  content: string;
  summary: string;
  tags: string[];
  metadata: Record<string, unknown>;
  created_at: string;
  updated_at: string;
}

export interface ChunkRecord {
  id: string;
  document_id: string;
  chunk_index: number;
  content: string;
  token_count: number;
  created_at: string;
}

export interface MemoryRecord {
  id: string;
  category: MemoryCategory;
  title: string;
  content: string;
  status: string;
  confidence: 'confirmed' | 'assumption' | 'inferred';
  source_document_id: string | null;
  version: number;
  created_at: string;
  updated_at: string;
}

export interface DecisionRecord {
  id: string;
  title: string;
  context: string;
  chosen_solution: string;
  alternatives: string[];
  reasoning: string;
  status: DecisionStatus;
  conflict_flag: string | null;
  related_document_ids: string[];
  decided_at: string;
  created_at: string;
  updated_at: string;
}

export interface GraphNode {
  id: string;
  label: string;
  type: NodeType;
  description: string;
  source_id: string | null;
  metadata: Record<string, unknown>;
  created_at: string;
}

export interface GraphEdge {
  id: string;
  source_node_id: string;
  target_node_id: string;
  relation: EdgeType;
  weight: number;
  evidence: string;
  source_document_id: string | null;
  created_at: string;
}

export interface TimelineEvent {
  id: string;
  event_type:
    | 'decision'
    | 'ingestion'
    | 'milestone'
    | 'task_update'
    | 'direction_change'
    | 'discussion'
    | 'memory_revision'
    | 'conflict_flagged';
  title: string;
  description: string;
  entity_id: string | null;
  entity_type: string | null;
  created_at: string;
}

export interface SearchResult {
  chunk_id: string;
  document_id: string;
  document_title: string;
  source_type: SourceType;
  category: MemoryCategory;
  snippet: string;
  score: number;
  match_sources: ('fts' | 'vector' | 'graph')[];
  related_nodes: string[];
  created_at: string;
}

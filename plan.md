# Project Second Brain — Implementation Plan

## 1. Workspace Audit
- **Existing workspace:** `c:\Users\Earl\OneDrive\Documents\agjb` contains an active Lua/Python project (`*.lua`, `recon_server.py`, `recon_db_server.py`, `recon.db`, `games/`, etc.).
- **Isolation rule:** No existing files will be modified or overwritten. The entire Project Second Brain application will live in a dedicated subdirectory: `second-brain/`.

---

## 2. Research Phase (Post-Approval, Pre-Build)
Before locking dependencies, evaluate and cross-check:
1. **Open-source Second Brain / AI Memory / Graph-RAG projects** (e.g., Khoj, Graphiti/Zep, Mem0, LightRAG, Obsidian/Logseq local-first patterns) to identify proven patterns vs. overengineering.
2. **Storage & Hybrid Retrieval:** SQLite (`better-sqlite3` or Python `sqlite3`) with `FTS5` for full-text search + vector search (`sqlite-vec` or in-process cosine similarity over SQLite-stored float32 embeddings) vs. PostgreSQL + `pgvector`.
3. **File & OCR Parsing:** Lightweight local parsers for Markdown, TXT, PDF (`pdf-parse` / `pypdf`), DOCX (`mammoth` / `python-docx`), codebases (AST/chunking), and images/screenshots (`tesseract.js` / `pytesseract` or vision fallback).
4. **AI / Embeddings Layer:** Provider-agnostic adapter supporting OpenAI-compatible APIs (OpenAI, OpenRouter, Ollama local models) with a deterministic local fallback (TF-IDF / local embeddings) so ingestion, search, and graph extraction work even without an external API key.
5. **Graph Visualization:** Lightweight interactive canvas/SVG graph library (`react-force-graph-2d`, `cytoscape`, or custom D3/Canvas) with filtering, node inspection, and zero bloat.

---

## 3. Target Architecture (`second-brain/`)

```
second-brain/
├── backend/                 # API server, ingestion pipeline, hybrid search, AI service
│   ├── db/                  # SQLite schema, migrations, FTS5 + vector store
│   ├── ingestion/           # Parsers (MD, PDF, DOCX, TXT, OCR, code, notes) + chunker
│   ├── graph/               # Entity & relationship extractor + graph query service
│   ├── memory/              # Categorized memory store + revision history
│   ├── decisions/           # Decision records + conflict detector
│   ├── retrieval/           # Hybrid search (FTS5 + vector + metadata + graph)
│   ├── context/             # Living project context generator & version history
│   ├── ai/                  # Grounded assistant (citations, gap/conflict checks, briefs)
│   └── routes/              # REST API endpoints
├── frontend/                # React + TypeScript + Vite minimal desktop-first UI
│   ├── src/
│   │   ├── views/           # Dashboard, Search/AI, Knowledge, Decisions, Graph, Timeline, Context
│   │   ├── components/      # Quick Capture modal/bar, Citation viewer, Diff/History drawer
│   │   └── lib/             # Typed API client & state
└── data/                    # Local SQLite DB + uploaded source files
```

---

## 4. Core Capabilities & Data Model

1. **Knowledge Ingestion:** Ingest MD, PDF, DOCX, TXT, images (OCR), source code, manual notes, meeting notes, and brainstorms. Normalize into `documents` + `chunks` with source metadata, timestamps, and embeddings.
2. **Knowledge Graph:** Typed `nodes` (`person`, `decision`, `idea`, `task`, `document`, `feature`, `problem`, `research`, `event`, `milestone`) and typed `edges` (`decided_by`, `depends_on`, `contradicts`, `supports`, `relates_to`, `derived_from`, `blocks`, `implements`) with evidence links to source chunks.
3. **Hybrid Retrieval:** Reciprocal Rank Fusion (RRF) combining SQLite FTS5, vector similarity, metadata filters (type, date, category, status), and 1-hop graph expansion.
4. **Structured Memory System:** 9 explicit categories (`core_context`, `decisions`, `ongoing_tasks`, `ideas`, `research`, `tech_specs`, `meetings`, `lessons_learned`, `unresolved_questions`). Every update appends to `memory_revisions`—never silently overwrites.
5. **Decision Tracking:** Structured ADR records (title, context, chosen solution, alternatives, reasoning, date, related docs, status: `active | revised | deprecated`) with automatic conflict detection that flags contradicting active decisions.
6. **Timeline & Project History:** Chronological event stream recording ingestions, decisions, revisions, milestones, task updates, and direction changes.
7. **Project Context Awareness:** Living, versioned `project_context` document summarizing what the project is, objectives, architecture, current state, major decisions, blockers, next priorities, and constraints.
8. **AI Project Assistant:** Grounded Q&A with inline source citations, fact-vs-assumption labeling, gap/conflict detection, project briefs, and next-step planning. Never mutates decisions or core memory without explicit user confirmation.
9. **Quick Capture:** Persistent keyboard-accessible (`Ctrl+K` / quick bar) capture for thoughts, ideas, links, text, screenshots, and files, with suggested categorization and graph links.
10. **Dashboard & UI/UX:** Minimal, high-signal, desktop-first (mobile-usable) interface. Retrieval-first navigation across Dashboard, Ask/Search, Knowledge, Decisions, Graph, Timeline, Tasks, and Project Context.

---

## 5. Build Stages & Verification

- **Stage 1 — Research & Stack Lock:** Run web research, verify local runtimes, finalize dependencies, and scaffold `second-brain/`.
- **Stage 2 — Storage, Ingestion & Hybrid Search:** Build SQLite schema (FTS5 + vectors + revisions + graph + timeline), file/OCR/code parsers, and RRF hybrid search.
- **Stage 3 — Memory, Decisions, Graph & Context Engine:** Implement categorized memory with revision history, decision conflict detection, entity/edge extraction, and living project context generation.
- **Stage 4 — Grounded AI Assistant:** Implement citation-backed Q&A, gap/conflict detection, brief generation, and confirmation-gated memory updates.
- **Stage 5 — Frontend UI:** Build the minimal React + TypeScript interface (Dashboard, Quick Capture, Hybrid Search & AI Assistant, Knowledge Browser, Decision Tracker, Interactive Graph, Timeline, Context View).
- **Stage 6 — End-to-End Verification:** Test real workflows against the running app—ingesting multiple file types, querying hybrid search, verifying graph edges, triggering decision conflict flags, checking revision history, and validating grounded AI citations. Fix all issues before completion.

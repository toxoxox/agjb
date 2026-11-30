// second-brain/backend/src/context/contextService.ts
import crypto from 'node:crypto';
import { db } from '../db/database.js';
import { listDecisions } from '../decisions/decisionService.js';
import { listMemories } from '../memory/memoryService.js';

export function buildProjectContextMarkdown(): string {
  const core = listMemories('core_context').slice(0, 5);
  const techSpecs = listMemories('tech_specs').slice(0, 5);
  const unresolved = listMemories('unresolved_questions').slice(0, 6);
  const lessons = listMemories('lessons_learned').slice(0, 5);
  const activeDecisions = listDecisions('active').slice(0, 8);
  const openTasks = db
    .prepare(`SELECT title, priority, status FROM tasks WHERE status != 'done' ORDER BY created_at DESC LIMIT 8`)
    .all() as { title: string; priority: string; status: string }[];
  const docCount = (db.prepare(`SELECT COUNT(*) AS c FROM documents`).get() as { c: number }).c;
  const nodeCount = (db.prepare(`SELECT COUNT(*) AS c FROM graph_nodes`).get() as { c: number }).c;

  const section = (heading: string, items: string[], fallback: string) =>
    `## ${heading}\n${items.length > 0 ? items.map((i) => `- ${i}`).join('\n') : `- ${fallback}`}\n`;

  return [
    `# Living Project Context`,
    `_Generated ${new Date().toISOString()} · ${docCount} documents · ${nodeCount} graph entities_\n`,
    section(
      'What the Project Is & Current Objectives',
      core.map((m) => `**${m.title}**: ${m.content}`),
      'No core context captured yet. Add a project overview via Quick Capture.'
    ),
    section(
      'Current Architecture & Technical Specs',
      techSpecs.map((m) => `**${m.title}**: ${m.content}`),
      'No technical specifications ingested yet.'
    ),
    section(
      'Major Active Decisions',
      activeDecisions.map(
        (d) =>
          `**${d.title}** — ${d.chosen_solution}${d.conflict_flag ? ` _(Conflict flagged)_` : ''}`
      ),
      'No active decisions recorded yet.'
    ),
    section(
      'Current Blockers & Unresolved Questions',
      unresolved.map((m) => `**${m.title}**: ${m.content}`),
      'No unresolved questions flagged.'
    ),
    section(
      'Next Priorities & Pending Tasks',
      openTasks.map((t) => `[${t.priority.toUpperCase()}] ${t.title} (${t.status})`),
      'No open tasks recorded yet.'
    ),
    section(
      'Important Constraints & Lessons Learned',
      lessons.map((m) => `**${m.title}**: ${m.content}`),
      'No lessons learned recorded yet.'
    ),
  ].join('\n');
}

export function refreshProjectContext(triggerReason = 'Manual refresh') {
  const latest = db
    .prepare(`SELECT version FROM project_context_versions ORDER BY version DESC LIMIT 1`)
    .get() as { version: number } | undefined;

  const nextVersion = (latest?.version ?? 0) + 1;
  const content = buildProjectContextMarkdown();
  const id = crypto.randomUUID();
  const now = new Date().toISOString();

  db.prepare(
    `INSERT INTO project_context_versions (id, version, content, trigger_reason, created_at)
     VALUES (?, ?, ?, ?, ?)`
  ).run(id, nextVersion, content, triggerReason, now);

  return { id, version: nextVersion, content, trigger_reason: triggerReason, created_at: now };
}

export function getLatestProjectContext() {
  const latest = db
    .prepare(`SELECT * FROM project_context_versions ORDER BY version DESC LIMIT 1`)
    .get();
  if (latest) return latest;
  return refreshProjectContext('Initial context generation');
}

export function listProjectContextVersions() {
  return db
    .prepare(`SELECT id, version, trigger_reason, created_at FROM project_context_versions ORDER BY version DESC LIMIT 20`)
    .all();
}

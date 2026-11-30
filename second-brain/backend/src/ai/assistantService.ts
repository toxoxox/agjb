// second-brain/backend/src/ai/assistantService.ts
import crypto from 'node:crypto';
import { db } from '../db/database.js';
import { hybridSearch } from '../retrieval/hybridSearch.js';
import { listDecisions } from '../decisions/decisionService.js';
import { listMemories } from '../memory/memoryService.js';
import type { SearchResult } from '../types.js';

export interface Citation {
  document_id: string;
  title: string;
  source_type: string;
  category: string;
  snippet: string;
  score: number;
}

export interface AssistantResponse {
  id: string;
  answer: string;
  citations: Citation[];
  evidence_status: 'grounded' | 'insufficient_evidence';
  mode: 'llm' | 'local_grounded';
  conflicts_detected: string[];
}

function buildLocalGroundedAnswer(
  question: string,
  hits: SearchResult[],
  decisions: ReturnType<typeof listDecisions>,
  unresolved: ReturnType<typeof listMemories>
): { answer: string; evidenceStatus: 'grounded' | 'insufficient_evidence'; conflicts: string[] } {
  const lower = question.toLowerCase();
  const conflicts = decisions
    .filter((d) => d.conflict_flag)
    .map((d) => `${d.title}: ${d.conflict_flag}`);

  if (hits.length === 0 && decisions.length === 0) {
    return {
      answer:
        `No stored project evidence matches "${question}".\n\n` +
        `**Confirmed facts:** None found in the current knowledge base.\n` +
        `**Knowledge gap:** Ingest relevant documents, notes, or decisions before relying on an answer for this topic.`,
      evidenceStatus: 'insufficient_evidence',
      conflicts,
    };
  }

  const lines: string[] = [];

  if (/\b(unresolved|issue|blocker|gap|missing)\b/.test(lower)) {
    lines.push('### Unresolved Issues & Knowledge Gaps (Grounded)');
    if (unresolved.length > 0) {
      for (const u of unresolved.slice(0, 6)) {
        lines.push(`- **[Confirmed]** ${u.title}: ${u.content}`);
      }
    } else {
      lines.push('- No explicit unresolved questions are currently logged in memory.');
    }
    if (conflicts.length > 0) {
      lines.push('\n### Flagged Decision Conflicts');
      for (const c of conflicts) lines.push(`- ${c}`);
    }
  } else if (/\b(decision|why did we|architecture|chose|chosen)\b/.test(lower)) {
    lines.push('### Relevant Project Decisions');
    if (decisions.length > 0) {
      for (const d of decisions.slice(0, 5)) {
        lines.push(
          `- **${d.title}** (${d.status}) — **Chosen:** ${d.chosen_solution}` +
            (d.reasoning ? ` · **Reasoning:** ${d.reasoning}` : '')
        );
      }
    } else {
      lines.push('- No formal decisions recorded yet for this topic.');
    }
  } else {
    lines.push(`### Grounded Retrieval for: "${question}"`);
  }

  if (hits.length > 0) {
    lines.push('\n### Supporting Evidence from Project Knowledge');
    hits.slice(0, 5).forEach((h, i) => {
      lines.push(
        `${i + 1}. **[${h.document_title}]** (${h.source_type}, matched via ${h.match_sources.join('+')})\n   > ${h.snippet.replace(/\n+/g, ' ').slice(0, 260)}`
      );
    });
  } else {
    lines.push('\n_No direct document chunks matched; only structured decision/memory records were found._');
  }

  if (conflicts.length > 0 && !/\b(unresolved|issue|blocker|gap|missing)\b/.test(lower)) {
    lines.push('\n### Active Conflicts to Review');
    conflicts.forEach((c) => lines.push(`- ${c}`));
  }

  lines.push(
    '\n_Distinction: Every item above is traced directly to stored records. No unverified history was fabricated._'
  );

  return {
    answer: lines.join('\n'),
    evidenceStatus: hits.length > 0 || decisions.length > 0 ? 'grounded' : 'insufficient_evidence',
    conflicts,
  };
}

export async function askAssistant(question: string): Promise<AssistantResponse> {
  const hits = await hybridSearch(question, { limit: 6 });
  const decisions = listDecisions();
  const unresolved = listMemories('unresolved_questions');

  const citations: Citation[] = hits.map((h) => ({
    document_id: h.document_id,
    title: h.document_title,
    source_type: h.source_type,
    category: h.category,
    snippet: h.snippet.slice(0, 220),
    score: h.score,
  }));

  const conflicts = decisions
    .filter((d) => d.conflict_flag)
    .map((d) => `${d.title}: ${d.conflict_flag}`);

  const apiKey = process.env.OPENAI_API_KEY;
  const baseUrl = (process.env.OPENAI_BASE_URL || 'https://api.openai.com/v1').replace(/\/$/, '');
  const model = process.env.CHAT_MODEL || 'gpt-4o-mini';

  let answer = '';
  let mode: 'llm' | 'local_grounded' = 'local_grounded';
  let evidenceStatus: 'grounded' | 'insufficient_evidence' =
    hits.length > 0 || decisions.length > 0 ? 'grounded' : 'insufficient_evidence';

  if (apiKey && (hits.length > 0 || decisions.length > 0)) {
    try {
      const contextBlock = [
        'DOCUMENTS:',
        ...hits.map((h, i) => `[${i + 1}] ${h.document_title} (${h.source_type}): ${h.snippet}`),
        '\nDECISIONS:',
        ...decisions
          .slice(0, 8)
          .map((d) => `- ${d.title} [${d.status}]: ${d.chosen_solution} (Reason: ${d.reasoning})`),
        '\nUNRESOLVED QUESTIONS:',
        ...unresolved.slice(0, 6).map((u) => `- ${u.title}: ${u.content}`),
      ].join('\n');

      const res = await fetch(`${baseUrl}/chat/completions`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${apiKey}`,
        },
        body: JSON.stringify({
          model,
          temperature: 0.2,
          messages: [
            {
              role: 'system',
              content:
                'You are a grounded Project Second Brain assistant. Answer ONLY using the provided project context. Cite sources by [number] or title. Clearly distinguish confirmed facts from assumptions. Never fabricate project history or decisions. If evidence is missing, state the gap explicitly.',
            },
            {
              role: 'user',
              content: `Question: ${question}\n\nProject Context:\n${contextBlock}`,
            },
          ],
        }),
      });

      if (res.ok) {
        const json = (await res.json()) as {
          choices?: { message?: { content?: string } }[];
        };
        const content = json.choices?.[0]?.message?.content?.trim();
        if (content) {
          answer = content;
          mode = 'llm';
        }
      }
    } catch {
      // Fallback to local grounded synthesis
    }
  }

  if (!answer) {
    const local = buildLocalGroundedAnswer(question, hits, decisions, unresolved);
    answer = local.answer;
    evidenceStatus = local.evidenceStatus;
  }

  // Persist conversation
  const now = new Date().toISOString();
  db.prepare(`INSERT INTO chat_messages (id, role, content, citations, created_at) VALUES (?, 'user', ?, '[]', ?)`).run(
    crypto.randomUUID(),
    question,
    now
  );
  const assistantId = crypto.randomUUID();
  db.prepare(`INSERT INTO chat_messages (id, role, content, citations, created_at) VALUES (?, 'assistant', ?, ?, ?)`).run(
    assistantId,
    answer,
    JSON.stringify(citations),
    now
  );

  return {
    id: assistantId,
    answer,
    citations,
    evidence_status: evidenceStatus,
    mode,
    conflicts_detected: conflicts,
  };
}

export function listChatHistory(limit = 30) {
  const rows = db
    .prepare(`SELECT * FROM chat_messages ORDER BY created_at DESC LIMIT ?`)
    .all(limit) as { id: string; role: string; content: string; citations: string; created_at: string }[];
  return rows.reverse().map((r) => ({ ...r, citations: JSON.parse(r.citations || '[]') }));
}

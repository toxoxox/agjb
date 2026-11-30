// second-brain/backend/src/retrieval/embeddings.ts
// Provider-agnostic embeddings: supports OpenAI-compatible API, Ollama, or deterministic local hashed-ngrams fallback.

const LOCAL_DIM = 256;

const STOPWORDS = new Set([
  'the', 'and', 'for', 'that', 'this', 'with', 'from', 'have', 'are', 'was',
  'were', 'been', 'will', 'would', 'could', 'should', 'into', 'about', 'there',
  'their', 'they', 'them', 'then', 'than', 'what', 'when', 'where', 'which',
  'while', 'your', 'just', 'like', 'also', 'more', 'some', 'such', 'only',
]);

function fnv1a(str: string): number {
  let hash = 2166136261;
  for (let i = 0; i < str.length; i++) {
    hash ^= str.charCodeAt(i);
    hash = Math.imul(hash, 16777619);
  }
  return hash >>> 0;
}

export function localEmbed(text: string): Float32Array {
  const vec = new Float32Array(LOCAL_DIM);
  const tokens = text
    .toLowerCase()
    .replace(/[^a-z0-9_\-\s]/g, ' ')
    .split(/\s+/)
    .filter((t) => t.length > 2 && !STOPWORDS.has(t));

  for (let i = 0; i < tokens.length; i++) {
    const tok = tokens[i];
    // Unigram hash
    const h1 = fnv1a(tok);
    const idx1 = h1 % LOCAL_DIM;
    const sign1 = (h1 & 1) === 0 ? 1 : -1;
    vec[idx1] += sign1 * 1.0;

    // Character 4-gram subwords for morphological similarity
    if (tok.length >= 4) {
      for (let j = 0; j <= tok.length - 4; j++) {
        const sub = tok.slice(j, j + 4);
        const hs = fnv1a('sub:' + sub);
        vec[hs % LOCAL_DIM] += ((hs & 1) === 0 ? 1 : -1) * 0.35;
      }
    }

    // Bigram hash
    if (i + 1 < tokens.length) {
      const bi = tok + '_' + tokens[i + 1];
      const h2 = fnv1a('bi:' + bi);
      vec[h2 % LOCAL_DIM] += ((h2 & 1) === 0 ? 1 : -1) * 0.6;
    }
  }

  // L2 normalize
  let norm = 0;
  for (let i = 0; i < LOCAL_DIM; i++) norm += vec[i] * vec[i];
  norm = Math.sqrt(norm);
  if (norm > 0) {
    for (let i = 0; i < LOCAL_DIM; i++) vec[i] /= norm;
  }
  return vec;
}

export async function generateEmbedding(text: string): Promise<Float32Array> {
  const apiKey = process.env.OPENAI_API_KEY;
  const baseUrl = (process.env.OPENAI_BASE_URL || 'https://api.openai.com/v1').replace(/\/$/, '');
  const model = process.env.EMBEDDING_MODEL || 'text-embedding-3-small';

  if (apiKey) {
    try {
      const res = await fetch(`${baseUrl}/embeddings`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${apiKey}`,
        },
        body: JSON.stringify({ model, input: text.slice(0, 8000) }),
      });
      if (res.ok) {
        const json = (await res.json()) as { data?: { embedding?: number[] }[] };
        const arr = json.data?.[0]?.embedding;
        if (Array.isArray(arr) && arr.length > 0) {
          return new Float32Array(arr);
        }
      }
    } catch {
      // Fall back to deterministic local embedding
    }
  }

  return localEmbed(text);
}

export function float32ToBuffer(vec: Float32Array): Uint8Array {
  return new Uint8Array(vec.buffer, vec.byteOffset, vec.byteLength);
}

export function bufferToFloat32(buf: Uint8Array | Buffer): Float32Array {
  const ab = buf.buffer.slice(buf.byteOffset, buf.byteOffset + buf.byteLength);
  return new Float32Array(ab);
}

export function cosineSimilarity(a: Float32Array, b: Float32Array): number {
  if (a.length !== b.length || a.length === 0) return 0;
  let dot = 0;
  let normA = 0;
  let normB = 0;
  for (let i = 0; i < a.length; i++) {
    dot += a[i] * b[i];
    normA += a[i] * a[i];
    normB += b[i] * b[i];
  }
  const denom = Math.sqrt(normA) * Math.sqrt(normB);
  return denom === 0 ? 0 : dot / denom;
}

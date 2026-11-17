// The import's [PlanReader] on Gemini, through its REST API with plain fetch
// (no SDK): the PDF goes inline as application/pdf (scanned and Arabic PDFs
// included), with the prompt, and the answer is asked for as JSON. Switching
// provider is one more class like this one (docs/plan/decisions.md).

import { type PlanReader, PlanReadError, modelDeadlineMs } from './import.ts';

export interface GeminiOptions {
  apiKey: string;
  /** The model id (IMPORT_MODEL), e.g. a Gemini Flash; a leading `models/` (as AI Studio lists it) is dropped. */
  model: string;
  prompt: string;
  fetch: typeof fetch;
  /** How long the model may take; [modelDeadlineMs] by default. */
  deadlineMs?: number;
}

/** Why a candidate holds no answer: the model declined to read the PDF. */
const refusals = ['SAFETY', 'RECITATION', 'PROHIBITED_CONTENT', 'BLOCKLIST', 'SPII'];

const aborted = (e: unknown) => e instanceof Error && (e.name === 'TimeoutError' || e.name === 'AbortError');

export class GeminiPlanReader implements PlanReader {
  private readonly o: GeminiOptions;

  constructor(o: GeminiOptions) {
    this.o = o;
  }

  async read(pdf: Buffer): Promise<unknown> {
    const { apiKey, prompt, fetch, deadlineMs = modelDeadlineMs } = this.o;
    const model = this.o.model.replace(/^models\//, '');
    let body: unknown;
    try {
      const res = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(model)}:generateContent`, {
        method: 'POST',
        headers: { 'content-type': 'application/json', 'x-goog-api-key': apiKey },
        body: JSON.stringify({
          contents: [{ parts: [{ inline_data: { mime_type: 'application/pdf', data: pdf.toString('base64') } }, { text: prompt }] }],
          generationConfig: { responseMimeType: 'application/json', temperature: 0 },
        }),
        signal: AbortSignal.timeout(deadlineMs),
      });
      if (!res.ok) {
        console.error(`gemini: HTTP ${res.status}`);
        throw new PlanReadError('failed');
      }
      body = await res.json();
    } catch (e) {
      if (e instanceof PlanReadError) throw e;
      if (aborted(e)) throw new PlanReadError('timeout');
      console.error('gemini: request failed', e);
      throw new PlanReadError('failed');
    }
    const b = body as {
      promptFeedback?: { blockReason?: string };
      candidates?: { finishReason?: string; content?: { parts?: { text?: unknown }[] } }[];
    } | null;
    const candidate = b?.candidates?.[0];
    if (b?.promptFeedback?.blockReason || refusals.includes(candidate?.finishReason ?? '')) {
      throw new PlanReadError('refused');
    }
    const text = (candidate?.content?.parts ?? []).map((p) => (typeof p.text === 'string' ? p.text : '')).join('');
    try {
      return JSON.parse(text);
    } catch {
      throw new PlanReadError('failed');
    }
  }
}

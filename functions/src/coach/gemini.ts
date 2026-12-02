// The import's [PlanReader] on Gemini, through its REST API with plain fetch
// (no SDK): the PDF goes inline as application/pdf (scanned and Arabic PDFs
// included), with the prompt, and the answer is asked for as JSON. Switching
// provider is one more class like this one (docs/plan/decisions.md).

import { type PlanReader, PlanReadError, modelDeadlineMs } from './import.ts';

export interface GeminiOptions {
  apiKey: string;
  /**
   * The model ids (IMPORT_MODEL), comma-separated, tried in turn: a busy or
   * slow one hands the next try to the next. A leading `models/` (as AI
   * Studio lists them) is dropped.
   */
  model: string;
  prompt: string;
  fetch: typeof fetch;
  /** How long the model may take, retries included; [modelDeadlineMs] by default. */
  deadlineMs?: number;
  /** How long one try may take before the next model is asked; [tryMs] by default. */
  tryMs?: number;
  /** Waits between tries; a real timer by default (tests pass a fake). */
  sleep?: (ms: number) => Promise<void>;
}

/** Gemini's "busy" answers (overloaded, rate-limited, a passing server error): they go away on a retry. */
const busy = new Set([429, 500, 502, 503, 504]);

/** The pause before each retry; 3 tries in all. */
const retryPausesMs = [1_000, 2_000];

/**
 * One try's limit. A lite model reads a 12-week plan in ~6 s; one still
 * thinking after this is as good as busy (1 Dec: 3.8 Flash answered 503 or
 * ran past Hosting's 60 s cut, "That PDF took too long").
 */
export const tryMs = 22_000;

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
    const models = this.o.model
      .split(',')
      .map((m) => m.trim().replace(/^models\//, ''))
      .filter((m) => m !== '');
    const deadline = AbortSignal.timeout(deadlineMs);
    const sleep = this.o.sleep ?? ((ms: number) => new Promise<void>((r) => setTimeout(r, ms)));
    let body: unknown;
    try {
      for (let attempt = 0; ; attempt++) {
        const model = models[attempt % models.length];
        const slow = AbortSignal.timeout(this.o.tryMs ?? tryMs);
        let status: number;
        try {
          const res = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(model)}:generateContent`, {
            method: 'POST',
            headers: { 'content-type': 'application/json', 'x-goog-api-key': apiKey },
            body: JSON.stringify({
              contents: [{ parts: [{ inline_data: { mime_type: 'application/pdf', data: pdf.toString('base64') } }, { text: prompt }] }],
              generationConfig: { responseMimeType: 'application/json', temperature: 0 },
            }),
            signal: AbortSignal.any([deadline, slow]),
          });
          if (res.ok) {
            body = await res.json();
            break;
          }
          status = res.status;
          const reason = await res.text().catch(() => '');
          console.error(`gemini: ${model} HTTP ${status} (try ${attempt + 1}) ${reason.slice(0, 300)}`);
        } catch (e) {
          // Past one try's limit but not the whole deadline: treated as busy.
          if (!aborted(e) || deadline.aborted || !slow.aborted) throw e;
          status = 504;
          console.error(`gemini: ${model} still reading after ${this.o.tryMs ?? tryMs} ms (try ${attempt + 1})`);
        }
        if (!busy.has(status) || attempt >= retryPausesMs.length) throw new PlanReadError('failed');
        await sleep(retryPausesMs[attempt]);
        deadline.throwIfAborted();
      }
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

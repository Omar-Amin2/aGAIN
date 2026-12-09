// Gemini REST client for exercise form video critique (plain fetch, no SDK).
// Sends the compressed MP4 inline with video_metadata { fps: 3 } and asks for JSON.

export const modelDeadlineMs = 50_000;
export const tryMs = 25_000;
export const defaultFps = 5;

export type FormReadErrorKind = 'timeout' | 'refused' | 'failed';

export class FormReadError extends Error {
  readonly kind: FormReadErrorKind;

  constructor(kind: FormReadErrorKind) {
    super(`form read ${kind}`);
    this.kind = kind;
  }
}

export interface FormReviewer {
  review(video: Buffer, prompt: string): Promise<unknown>;
}

export interface GeminiFormOptions {
  apiKey: string;
  /** Comma-separated Gemini model IDs tried in turn on busy/slow responses. */
  model: string;
  fetch: typeof fetch;
  fps?: number;
  deadlineMs?: number;
  tryMs?: number;
  sleep?: (ms: number) => Promise<void>;
}

const busy = new Set([429, 500, 502, 503, 504]);
const retryPausesMs = [1_000, 2_000];
const refusals = ['SAFETY', 'RECITATION', 'PROHIBITED_CONTENT', 'BLOCKLIST', 'SPII'];
const aborted = (e: unknown) => e instanceof Error && (e.name === 'TimeoutError' || e.name === 'AbortError');

export class GeminiFormReviewer implements FormReviewer {
  private readonly o: GeminiFormOptions;

  constructor(o: GeminiFormOptions) {
    this.o = o;
  }

  async review(video: Buffer, prompt: string): Promise<unknown> {
    const { apiKey, fetch, deadlineMs = modelDeadlineMs, fps = defaultFps } = this.o;
    const models = this.o.model
      .split(',')
      .map((m) => m.trim().replace(/^models\//, ''))
      .filter((m) => m !== '');
    if (models.length === 0) throw new FormReadError('failed');

    const deadline = AbortSignal.timeout(deadlineMs);
    const sleep = this.o.sleep ?? ((ms: number) => new Promise<void>((r) => setTimeout(r, ms)));
    const payload = JSON.stringify({
      contents: [
        {
          parts: [
            {
              inline_data: { mime_type: 'video/mp4', data: video.toString('base64') },
              video_metadata: { fps },
            },
            { text: prompt },
          ],
        },
      ],
      generationConfig: { responseMimeType: 'application/json', temperature: 0 },
    });

    let body: unknown;
    try {
      for (let attempt = 0; ; attempt++) {
        const model = models[attempt % models.length];
        const slow = AbortSignal.timeout(this.o.tryMs ?? tryMs);
        let status: number;
        try {
          const res = await fetch(
            `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(model)}:generateContent`,
            {
              method: 'POST',
              headers: { 'content-type': 'application/json', 'x-goog-api-key': apiKey },
              body: payload,
              signal: AbortSignal.any([deadline, slow]),
            },
          );
          if (res.ok) {
            body = await res.json();
            break;
          }
          status = res.status;
          const reason = await res.text().catch(() => '');
          console.error(`gemini-form: ${model} HTTP ${status} (try ${attempt + 1}) ${reason.slice(0, 300)}`);
        } catch (e) {
          if (!aborted(e) || deadline.aborted || !slow.aborted) throw e;
          status = 504;
          console.error(`gemini-form: ${model} timed out after ${this.o.tryMs ?? tryMs} ms (try ${attempt + 1})`);
        }
        if (!busy.has(status) || attempt >= retryPausesMs.length) throw new FormReadError('failed');
        await sleep(retryPausesMs[attempt]);
        deadline.throwIfAborted();
      }
    } catch (e) {
      if (e instanceof FormReadError) throw e;
      if (aborted(e)) throw new FormReadError('timeout');
      console.error('gemini-form: request failed', e);
      throw new FormReadError('failed');
    }

    const b = body as {
      promptFeedback?: { blockReason?: string };
      candidates?: { finishReason?: string; content?: { parts?: { text?: unknown }[] } }[];
    } | null;
    const candidate = b?.candidates?.[0];
    if (b?.promptFeedback?.blockReason || refusals.includes(candidate?.finishReason ?? '')) {
      throw new FormReadError('refused');
    }
    const text = (candidate?.content?.parts ?? []).map((p) => (typeof p.text === 'string' ? p.text : '')).join('');
    try {
      return JSON.parse(text);
    } catch {
      throw new FormReadError('failed');
    }
  }
}

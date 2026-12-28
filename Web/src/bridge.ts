// Связь с приложением. Вызов уходит в Swift и возвращается ответом сервера bb.
type Reply = { readonly postMessage: (message: unknown) => Promise<unknown> };

declare global {
  interface Window {
    webkit?: { messageHandlers?: { bb?: Reply } };
    /** Подставляет проверка в обычном браузере, без приложения. */
    bbTestBridge?: Reply;
  }
}

export function call<Result = unknown>(type: string, payload: Record<string, unknown> = {}): Promise<Result> {
  const handler = window.webkit?.messageHandlers?.bb ?? window.bbTestBridge;
  if (handler === undefined) return Promise.reject(new Error("Нет связи с приложением"));
  return handler.postMessage({ type, ...payload }) as Promise<Result>;
}

/** Вызов, ответ которого не важен. */
export function tell(type: string, payload: Record<string, unknown> = {}): void {
  void call(type, payload).catch(() => undefined);
}

/** Ответы сервера приложение отдаёт текстом как есть: картинки в них весят мегабайты, лишний разбор заметен. */
export async function read<Result = unknown>(type: string, payload: Record<string, unknown>): Promise<Result> {
  return JSON.parse(await call<string>(type, payload)) as Result;
}

type Envelope<Result> = { readonly ok: true; readonly result: Result } | { readonly ok: false; readonly error?: { readonly message?: string } };

export async function rpc<Result = unknown>(plugin: string, method: string, input: unknown): Promise<Result> {
  const reply = await read<Envelope<Result>>("rpc", { plugin, method, input: JSON.stringify(input ?? null) });
  if (!reply.ok) throw new Error(reply.error?.message ?? "bb не ответил");
  return reply.result;
}

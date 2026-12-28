// Поле ввода приложения глазами плагина: карточка дописывает в него выбранные ответы.
import { useSyncExternalStore } from "react";
import { tell } from "./bridge";

interface Draft {
  readonly text: string;
  readonly mentions: readonly unknown[];
  readonly attachments: readonly unknown[];
}

const listeners = new Set<() => void>();
const submissions = new Set<() => void>();
let threadId: string | null = null;
let draft: Draft = { text: "", mentions: [], attachments: [] };
let isSubmitting = false;

function change(text: string): void {
  if (text === draft.text) return;
  draft = { ...draft, text };
  refresh();
}

/** Плагин держит сам объект поля, поэтому он один на страницу, а перерисовку вызывает новый список. */
function refresh(): void {
  composers = threadId === null ? [] : [composer];
  for (const listener of [...listeners]) listener();
}

const composer = {
  key: "thread",
  layout: "expanded",
  selection: null,
  isRunning: false,
  isSubmittingBlocked: false,
  submittingBlockedReason: null,
  attachmentCount: 0,
  get scope() {
    return { kind: "thread", threadId };
  },
  get draft() {
    return draft;
  },
  get text() {
    return draft.text;
  },
  get isEmpty() {
    return draft.text.trim() === "";
  },
  get isSubmitting() {
    return isSubmitting;
  },
  replace(next: Draft | ((current: Draft) => Draft)) {
    const result = typeof next === "function" ? next(draft) : next;
    if (result === draft || result.text === draft.text) return;
    change(result.text);
    tell("draft", { text: result.text });
  },
  onSubmitted(listener: () => void) {
    submissions.add(listener);
    return () => submissions.delete(listener);
  },
  focus: () => tell("focus"),
};

let composers: readonly (typeof composer)[] = [];

export function openThread(id: string, text: string): void {
  threadId = id;
  composer.key = id;
  draft = { ...draft, text };
  refresh();
}

export function setDraft(text: string): void {
  change(text);
}

/** Сообщение ушло: ответы карточки, которые в нём были, становятся отправленными. */
export function submitted(): void {
  isSubmitting = true;
  for (const listener of [...submissions]) listener();
  change("");
  isSubmitting = false;
  refresh();
}

export function useComposers() {
  return useSyncExternalStore(
    (listener) => {
      listeners.add(listener);
      return () => listeners.delete(listener);
    },
    () => composers,
  );
}

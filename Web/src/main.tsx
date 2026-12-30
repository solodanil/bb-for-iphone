// Одна карточка из ответа агента. Рисует её сам плугин bb, а страница заменяет ему браузер:
// даёт React, иконки, тему и связь с сервером через приложение.
import * as react from "react";
import * as reactDom from "react-dom";
import { createRoot } from "react-dom/client";
import * as jsxRuntime from "react/jsx-runtime";
import * as radixDialog from "@radix-ui/react-dialog";
import * as radixTooltip from "@radix-ui/react-tooltip";
import * as classVarianceAuthority from "class-variance-authority";
import * as clsx from "clsx";
import * as sonner from "sonner";
import * as tailwindMerge from "tailwind-merge";
import { tell } from "./bridge";
import { Diagram } from "./diagram";
import { openThread, setDraft, submitted } from "./composer";
import { HtmlPage, PageFile } from "./page";
import { conversationChanged, pluginSdkApp } from "./sdk";
import { watchTables } from "./tables";

export interface Card {
  readonly key: string;
  readonly threadId: string;
  readonly messageId: string;
  readonly draft: string;
  /** Какой высоты карточка была в прошлый раз: пока она рисуется, лента не должна прыгать. */
  readonly height: number | null;
  readonly block:
    | { readonly kind: "fence"; readonly language: string; readonly code: string; readonly index: number; readonly status: "streaming" | "closed" | "unclosed" }
    | { readonly kind: "directive"; readonly name: string; readonly attributes: Readonly<Record<string, string>>; readonly source: string };
  /** Собранный плагин, который умеет рисовать этот блок; у страниц агента его нет. */
  readonly plugin: { readonly id: string; readonly js: string; readonly css: string | null } | null;
}

type Renderer = react.ComponentType<Record<string, unknown>>;
const fences = new Map<string, Renderer>();
const directives = new Map<string, Renderer>();

const { useState, useEffect, Component } = react;

Object.assign(globalThis, {
  __bbPluginRuntime: {
    react,
    reactDom,
    jsxRuntime,
    pluginSdkApp,
    radixDialog,
    radixTooltip,
    classVarianceAuthority,
    clsx,
    sonner,
    tailwindMerge,
  },
});

const slots = new Proxy(
  {
    experimental_codeFenceRenderer({ languages, component }: { languages: readonly string[]; component: Renderer }) {
      for (const language of languages) fences.set(language, component);
    },
    messageDirective({ id, component }: { id: string; component: Renderer }) {
      directives.set(id, component);
    },
  } as Record<string, unknown>,
  // Остальные места плагина (панели, кнопки) в ленте не нужны.
  { get: (known, name: string) => known[name] ?? (() => undefined) },
);

const loads = new Map<string, Promise<void>>();

function load(plugin: NonNullable<Card["plugin"]>): Promise<void> {
  let pending = loads.get(plugin.js);
  if (pending === undefined) {
    pending = (async () => {
      const css = plugin.css;
      const styles =
        css === null
          ? undefined
          : new Promise<void>((resolve, reject) => {
              const link = Object.assign(document.createElement("link"), { rel: "stylesheet", href: css, onload: () => resolve(), onerror: () => reject(new Error("Стили карточки не загрузились")) });
              // Раньше наших правил: их размеры и отступы важнее.
              document.querySelector('link[href="card.css"]')!.before(link);
            });
      const [module] = await Promise.all([import(plugin.js) as Promise<{ default: { setup: (app: unknown) => void } }>, styles]);
      module.default.setup({ slots });
    })();
    loads.set(plugin.js, pending);
    // Неудачу не запоминаем: приложение попробует ещё раз.
    pending.catch(() => loads.delete(plugin.js));
  }
  return pending;
}

class Boundary extends Component<{ children: react.ReactNode }, { error: string | null }> {
  override state = { error: null };
  static getDerivedStateFromError(error: unknown) {
    return { error: error instanceof Error ? error.message : String(error) };
  }
  override componentDidCatch(error: unknown) {
    tell("failed", { message: error instanceof Error ? error.message : String(error) });
  }
  override render() {
    return this.state.error === null ? this.props.children : null;
  }
}

let show: (card: Card) => void = () => undefined;

function Host() {
  const [card, setCard] = useState<Card | null>(null);
  useEffect(() => {
    show = setCard;
    tell("ready");
  }, []);
  if (card === null) return null;
  const { block, threadId, messageId, plugin } = card;
  const remembered = card.height ?? undefined;
  if ((block.kind === "fence" ? block.language : block.name) === "inline-vis") {
    return block.kind === "directive" ? (
      <PageFile threadId={threadId} attributes={block.attributes} remembered={remembered} />
    ) : block.status === "streaming" ? null : (
      <HtmlPage html={block.code} title="inline-vis" requested={null} remembered={remembered} />
    );
  }
  if (block.kind === "fence" && block.language === "mermaid") return <Diagram code={block.code} isStreaming={block.status === "streaming"} remembered={block.status === "streaming" ? undefined : remembered} />;
  const Renderer = block.kind === "fence" ? fences.get(block.language) : directives.get(block.name);
  if (Renderer === undefined || plugin === null) return null;
  const message = { id: messageId, threadId };
  const props = block.kind === "fence" ? { ...block, message, Original: () => <pre className="bb-code">{block.code}</pre> } : { ...block, message, openWorkspaceFile: null };
  return (
    <div data-bb-plugin={plugin.id} data-bb-plugin-root="">
      <Renderer {...props} />
    </div>
  );
}

// У каждой карточки своя страница, а хранилище у них общее. Лист ответов плагин читает один раз,
// поэтому две карточки одного треда затирали бы его друг другу: держим по листу на карточку.
let cardKey = "";
for (const name of ["getItem", "setItem", "removeItem"] as const) {
  const original = Storage.prototype[name] as (this: Storage, key: string, value?: string) => string | null;
  Object.assign(Storage.prototype, {
    [name](this: Storage, key: string, ...rest: string[]) {
      return original.call(this, key.startsWith("bb.genui.sheet:") ? `${key}#${cardKey}` : key, ...rest);
    },
  });
}

Object.defineProperty(navigator, "clipboard", {
  configurable: true,
  value: {
    writeText: async (text: string) => tell("copy", { text }),
    write: async (items: readonly ClipboardItem[]) => {
      const text = await items[0]?.getType("text/plain");
      if (text !== undefined) tell("copy", { text: await text.text() });
    },
  },
});

/** Что умеет делать приложение. */
Object.assign(globalThis, {
  bbCard: {
    async show(card: Card) {
      if (cardKey !== card.key) {
        cardKey = card.key;
        openThread(card.threadId, card.draft);
      }
      try {
        if (card.plugin !== null) await load(card.plugin);
        show(card);
      } catch (error) {
        tell("failed", { message: error instanceof Error ? error.message : String(error) });
      }
    },
    look({ dark, scale }: { dark: boolean; scale: number }) {
      document.documentElement.classList.toggle("dark", dark);
      document.documentElement.style.fontSize = `${16 * scale}px`;
    },
    draft: setDraft,
    submitted,
    conversationChanged,
  },
});

const root = document.getElementById("root")!;
watchTables(root);
createRoot(root).render(
  <Boundary>
    <Host />
    <sonner.Toaster position="top-center" />
  </Boundary>,
);

// Ползунок двигают без касания, которое увидело бы приложение.
document.addEventListener("input", () => tell("input"), { capture: true });

let height = 0;
new ResizeObserver(() => {
  const next = Math.ceil(root.getBoundingClientRect().height);
  if (next === height) return;
  height = next;
  tell("height", { height });
}).observe(root);

// Окно внутри карточки больше самой карточки: просим у приложения весь экран.
let isExpanded = false;
new MutationObserver(() => {
  const next = document.querySelector('[role="dialog"]:not([data-state="closed"]), [role="alertdialog"]:not([data-state="closed"])') !== null;
  if (next === isExpanded) return;
  isExpanded = next;
  tell("expand", { on: next });
}).observe(document.body, { childList: true, subtree: true, attributes: true, attributeFilter: ["data-state", "role"] });

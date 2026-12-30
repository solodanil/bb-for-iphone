// То, что bb даёт плагинам в браузере: ровно столько, сколько нужно карточкам в ответе.
import { isValidElement, useMemo, type AnchorHTMLAttributes, type ComponentProps, type ReactNode } from "react";
import { HugeiconsIcon } from "@hugeicons/react";
import { clsx } from "clsx";
import ReactMarkdown from "react-markdown";
import remarkGfm from "remark-gfm";
import { call, read, rpc, tell } from "./bridge";
import { useComposers } from "./composer";
import { Diagram } from "./diagram";
import { ICONS } from "./icons";
import { ink } from "./ink";

const PLUGIN = "genui";

type FileTarget =
  | { readonly kind: "thread-storage"; readonly threadId: string; readonly path: string }
  | { readonly kind: "workspace"; readonly environmentId: string; readonly path: string }
  | { readonly kind: "host"; readonly path: string };

const navigate = {
  openUrl(url: string) {
    tell("openUrl", { url });
    return true;
  },
  toThread(threadId: string) {
    tell("openThread", { threadId });
    return true;
  },
  experimental_openFilePreview({ target }: { target: FileTarget }) {
    tell("openFile", { target });
    return true;
  },
  experimental_openFileExternally({ target }: { target: FileTarget }) {
    tell("openFile", { target });
    return true;
  },
  toPluginPanel: () => false,
};

type Subscription = { readonly event: string; readonly callback: (change: unknown) => void };
const subscriptions = new Set<Subscription>();

/** В треде появилось новое сообщение человека: карточка перечитает, ответили ли на неё. */
export function conversationChanged(): void {
  for (const { event, callback } of [...subscriptions]) {
    if (event === "thread:changed") callback({ changes: ["events-appended"], metadata: { eventTypes: ["client/turn/requested"] } });
  }
}

const sdk = {
  subscribe(subscription: Subscription) {
    subscriptions.add(subscription);
    return () => subscriptions.delete(subscription);
  },
  threads: {
    get: ({ threadId }: { threadId: string }) => read("thread", { threadId }),
    storageLocation: ({ threadId }: { threadId: string }) => read("storage", { threadId }),
    conversationOutline: ({ threadId }: { threadId: string }) => read("outline", { threadId }),
    send: ({ input }: { input: readonly { text?: string }[] }) => call("send", { text: input.map((part) => part.text ?? "").join("\n") }),
  },
};

const pluginRpc = { call: (method: string, input: unknown) => rpc(PLUGIN, method, input) };
const settings = { values: undefined };

function Icon({ name, fallback = "Zap", className, style, ...rest }: { name: string; fallback?: string; className?: string } & ComponentProps<"svg">) {
  return (
    <HugeiconsIcon
      icon={ICONS[name] ?? ICONS[fallback] ?? []}
      className={className}
      style={style}
      aria-hidden={rest["aria-hidden"]}
      aria-label={rest["aria-label"]}
      data-icon={name}
      data-icon-root=""
    />
  );
}

/** Касание ссылки перехватывает приложение: оно знает, что открыть у себя, а что в браузере. */
function UrlLink({ href, children, ...rest }: AnchorHTMLAttributes<HTMLAnchorElement>) {
  return (
    <a {...rest} href={href}>
      {children}
    </a>
  );
}

const plugins = [remarkGfm];

function Inked({ code, language }: { code: string; language: string }) {
  return useMemo(() => ink(code, language), [code, language]).map(({ text, kind }, index) =>
    kind === null ? text : (
      <span key={index} data-ink={kind}>
        {text}
      </span>
    ),
  );
}

function Fence({ children }: { children?: ReactNode }) {
  const code = isValidElement<{ className?: string; children?: ReactNode }>(children) ? children.props : null;
  if (code?.className?.includes("language-mermaid")) return <Diagram code={String(code.children)} />;
  const language = /language-(\S+)/.exec(code?.className ?? "")?.[1];
  if (language === undefined) return <pre className="bb-code">{children}</pre>;
  return (
    <pre className="bb-code">
      <Inked code={String(code?.children)} language={language} />
    </pre>
  );
}

/** Прокрутку вбок держит обёртка: у самой таблицы ширина посчитана. */
function ProseTable({ children }: { children?: ReactNode }) {
  return (
    <div className="bb-table">
      <table>{children}</table>
    </div>
  );
}

export function Markdown({ content, className }: { content: string; className?: string }) {
  return (
    <div className={clsx("bb-prose", className)}>
      <ReactMarkdown remarkPlugins={plugins} components={{ pre: Fence, table: ProseTable }} urlTransform={(url) => url}>
        {content}
      </ReactMarkdown>
    </div>
  );
}

function SourceCode({ content, path }: { content: string; path?: string }) {
  return (
    <div className="bb-code">
      <div>
        <Inked code={content} language={path?.split(".").pop() ?? ""} />
      </div>
    </div>
  );
}

const SERVICE_LINE = /^(diff |index |--- |\+\+\+ |new file|deleted file|similarity|rename |old mode|new mode)/;

function Diff({ patch }: { patch: string }) {
  const lines = useMemo(() => patch.replace(/\n$/, "").split("\n").filter((line) => !SERVICE_LINE.test(line)), [patch]);
  return (
    <div className="bb-code">
      <div>
        {lines.map((line, index) => (
          <div key={index} data-line={line[0]}>
            {line === "" ? " " : line}
          </div>
        ))}
      </div>
    </div>
  );
}

async function saveFile({ fileName, blob }: { fileName: string; blob: Blob }) {
  const bytes = new Uint8Array(await blob.arrayBuffer());
  let binary = "";
  for (let at = 0; at < bytes.length; at += 0x8000) binary += String.fromCharCode(...bytes.subarray(at, at + 0x8000));
  await call("save", { name: fileName, data: btoa(binary) });
}

const PassThrough = ({ children }: { children?: ReactNode }) => <>{children}</>;

export const pluginSdkApp = {
  definePluginApp: (setup: (app: unknown) => void) => ({ setup }),
  Markdown,
  UrlLink,
  experimental_Icon: Icon,
  experimental_ProviderIcon: ({ className }: { className?: string }) => <Icon name="Bot" className={className} />,
  experimental_Diff: Diff,
  experimental_SourceCode: SourceCode,
  experimental_WideBlock: PassThrough,
  experimental_saveFile: saveFile,
  experimental_usePluginId: () => PLUGIN,
  useBbNavigate: () => navigate,
  useComposers,
  useRpc: () => pluginRpc,
  useSdk: () => sdk,
  useSettings: () => settings,
};

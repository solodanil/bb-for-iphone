// Страница, которую агент нарисовал сам: блок ```inline-vis или файл из директивы ::inline-vis.
import { useEffect, useLayoutEffect, useRef, useState } from "react";
import { rpc, tell } from "./bridge";
import { FRAME_HEIGHT_BEFORE_FIRST_REPORT, frameDocument, frameHeight, frameResult, frameTheme, frameThemeMessage, readFrameContentHeight, readFrameLinkRequest } from "./frame";
import { Markdown } from "./sdk";

type Preview =
  | { readonly kind: "not-found"; readonly file: string }
  | { readonly kind: "html" | "markdown"; readonly file: string; readonly content: string };

function currentTheme() {
  const style = getComputedStyle(document.documentElement);
  return frameTheme(document.documentElement.classList.contains("dark") ? "dark" : "light", (name) => style.getPropertyValue(name));
}

export function HtmlPage({ html, title, requested, remembered }: { html: string; title: string; requested: number | null; remembered: number | undefined }) {
  const frame = useRef<HTMLIFrameElement>(null);
  const [document_] = useState(() => frameDocument(html, { theme: currentTheme(), baseHref: "about:blank" }));
  const [contentHeight, setContentHeight] = useState<number>();
  useLayoutEffect(() => {
    const listen = (event: MessageEvent) => {
      if (event.source !== frame.current?.contentWindow) return;
      const height = readFrameContentHeight(event.data);
      if (height !== undefined) return setContentHeight(height);
      const link = readFrameLinkRequest(event.data);
      if (link === undefined) return;
      // Скрипт страницы может прислать это и без касания, поэтому приложение переспросит.
      tell("openUrl", { url: link.url, asks: true });
      frame.current?.contentWindow?.postMessage(frameResult(link.id), "*");
    };
    addEventListener("message", listen);
    return () => removeEventListener("message", listen);
  }, []);
  useEffect(() => {
    const send = () => frame.current?.contentWindow?.postMessage(frameThemeMessage(currentTheme()), "*");
    const observer = new MutationObserver(send);
    observer.observe(document.documentElement, { attributes: true, attributeFilter: ["class"] });
    return () => observer.disconnect();
  }, []);
  return (
    <iframe
      ref={frame}
      title={title}
      srcDoc={document_}
      sandbox="allow-scripts allow-forms"
      style={{ display: "block", width: "100%", border: 0, height: frameHeight({ requested, contentHeight, remembered }) }}
    />
  );
}

export function PageFile({ threadId, attributes, remembered }: { threadId: string; attributes: Readonly<Record<string, string>>; remembered: number | undefined }) {
  const file = attributes.file?.trim() ?? "";
  const [preview, setPreview] = useState<Preview | string | null>(null);
  useEffect(() => {
    const source = attributes.source === undefined ? {} : { source: attributes.source };
    rpc<Preview>("inline-vis", "preparePreview", { threadId, file, ...source, embedAssets: true }).then(setPreview, (error: unknown) =>
      setPreview(error instanceof Error ? error.message : String(error)),
    );
  }, [threadId, file, attributes.source]);
  if (preview === null) return <div style={{ height: remembered ?? FRAME_HEIGHT_BEFORE_FIRST_REPORT }} />;
  if (typeof preview === "string") return <p className="bb-note">Не открылось: {file}. {preview}</p>;
  if (preview.kind === "not-found") return <p className="bb-note">Файла больше нет: {preview.file}</p>;
  if (preview.kind === "markdown") return <Markdown content={preview.content} />;
  const height = Number(attributes.height);
  return <HtmlPage html={preview.content} title={preview.file} requested={height > 0 ? height : null} remembered={remembered} />;
}

// Схема Mermaid. Рендереры тяжёлые, поэтому лежат отдельными файлами и грузятся, только когда схема есть.
import { useEffect, useId, useRef, useState, type MouseEvent } from "react";
import type { renderMermaidSVGAsync } from "agentic-mermaid/browser/lazy";
import type { Mermaid } from "mermaid";
import { tell } from "./bridge";
import { dressed, kind, options, prepared } from "./schema";

type Main = { renderMermaidSVGAsync: typeof renderMermaidSVGAsync };
let main: Promise<Main> | undefined;
let spare: Promise<Mermaid> | undefined;

/** Обычный Mermaid: его настройки общие на все схемы, поэтому они рисуются по очереди. */
let queue: Promise<unknown> = Promise.resolve();
function drawSpare(id: string, code: string, isDark: boolean): Promise<string> {
  const drawing = queue.then(async () => {
    const mermaid = await (spare ??= (import("./mermaid.js" as string) as Promise<{ default: Mermaid }>).then((module) => module.default));
    mermaid.initialize({
      startOnLoad: false, securityLevel: "strict", suppressErrorRendering: true, darkMode: isDark,
      theme: isDark ? "dark" : "neutral", fontFamily: "-apple-system, system-ui, sans-serif",
    });
    return (await mermaid.render(id, code)).svg;
  });
  queue = drawing.catch(() => undefined);
  return drawing;
}

async function draw(id: string, source: string, isDark: boolean): Promise<string> {
  const code = prepared(source), type = kind(code);
  // Слияния веток в gitGraph основной рендерер ставит не туда.
  if (type !== "gitgraph") {
    try {
      const { renderMermaidSVGAsync } = await (main ??= import("./agentic.js" as string) as Promise<Main>);
      return dressed(await renderMermaidSVGAsync(code, { ...options, font: "-apple-system, system-ui, sans-serif", idPrefix: `${id}-` }), id, type);
    } catch {
      // Такой вид схемы не поддержан или в ней ошибка: пробуем обычный Mermaid.
    }
  }
  return drawSpare(id, code, isDark);
}

/** Просит приложение показать нарисованную схему на весь экран. */
function enlarge(svg: SVGSVGElement): void {
  const box = svg.viewBox.baseVal;
  const { width, height } = box !== null && box.width > 0 ? box : svg.getBoundingClientRect();
  tell("diagram", { svg: svg.outerHTML, width, height });
}

/** Пока ответ дописывается, схема перерисовывается не чаще: кусков приходит несколько в секунду, а рисунок тяжёлый. */
const PAUSE_WHILE_STREAMING = 500;

export function Diagram({ code, isStreaming = false, remembered }: { code: string; isStreaming?: boolean; remembered?: number | undefined }) {
  const id = "diagram-" + useId().replace(/\W/g, "");
  const frame = useRef<HTMLDivElement>(null), button = useRef<HTMLButtonElement>(null);
  const [svg, setSvg] = useState<string>();
  // Готовая схема уже была на экране: пока она рисуется снова, её текст занимает столько же места.
  const [held, setHeld] = useState(remembered);
  const [isDark, setDark] = useState(() => document.documentElement.classList.contains("dark"));
  useEffect(() => {
    const observer = new MutationObserver(() => setDark(document.documentElement.classList.contains("dark")));
    observer.observe(document.documentElement, { attributes: true, attributeFilter: ["class"] });
    return () => observer.disconnect();
  }, []);
  const last = useRef({ asked: "", at: -Infinity, number: 0, shown: 0 });
  useEffect(() => {
    const state = last.current, asked = `${isDark} ${code}`;
    // Ответ закончился, а его последний кусок уже нарисован или рисуется.
    if (state.asked === asked) return;
    const start = () => {
      const number = ++state.number;
      state.asked = asked;
      state.at = performance.now();
      // Пока схема недописана или в ней ошибка, остаётся то, что уже нарисовано, или сам текст.
      draw(id, code, isDark).then(
        (next) => {
          // Рисунок мог опоздать к более новому, но не к более новому куску текста.
          if (number < state.shown) return;
          state.shown = number;
          setSvg(next);
        },
        () => setHeld(undefined),
      );
    };
    const wait = isStreaming ? state.at + PAUSE_WHILE_STREAMING - performance.now() : 0;
    if (wait <= 0) return start();
    const timer = setTimeout(start, wait);
    return () => clearTimeout(timer);
  }, [id, code, isDark, isStreaming]);
  if (svg === undefined) return <pre className="bb-code" style={held === undefined ? undefined : { height: held, overflow: "hidden" }}>{code}</pre>;
  const press = ({ target }: MouseEvent) => {
    // У ссылок и у узлов с подробностями из genui касание своё.
    if (target instanceof Element && target.closest("a, [data-genui-node]") === null) button.current?.click();
  };
  return (
    <>
      <div ref={frame} className="bb-diagram" role="img" aria-label="Схема" onClick={press} dangerouslySetInnerHTML={{ __html: svg }} />
      {/* По этой подписи genui узнаёт кнопку и открывает свой просмотр, с подробностями узлов. Без него нажатие доходит сюда. */}
      <button ref={button} type="button" hidden aria-label="Open Mermaid diagram" onClick={() => {
        const drawn = frame.current?.querySelector("svg");
        if (drawn) enlarge(drawn);
      }} />
    </>
  );
}

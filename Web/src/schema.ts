// Схемы Mermaid рисует agentic-mermaid, продолжение beautiful-mermaid от Craft. Обычный Mermaid остаётся для того, что он не умеет.
// Тот же файл лежит в плагине bb-plugin-mermaid для веба: правки нужны в обоих местах.

const surface = "var(--diagram-surface, var(--background))";
const mix = (share: number) => `color-mix(in srgb, var(--foreground) ${share}%, ${surface})`;

/** Цвета берутся из темы, поэтому при её смене схему не надо рисовать заново. */
export const options = {
  bg: surface,
  fg: "var(--foreground)",
  accent: "var(--primary)",
  line: mix(45),
  muted: "var(--muted-foreground)",
  surface: mix(5),
  border: mix(20),
  transparent: true,
  security: "strict",
  // Поля вокруг схемы держит карточка, а не картинка: так текст крупнее.
  padding: 4,
  nodeSpacing: 20,
  layerSpacing: 34,
  style: {
    roles: {
      node: { cornerRadius: 10, lineWidth: 1, fontSize: 14, fontWeight: 500 },
      group: { cornerRadius: 12, lineWidth: 1, fontSize: 13, fontWeight: 500 },
      actor: { cornerRadius: 10, lineWidth: 1, fontSize: 14, fontWeight: 500 },
      edge: { bendRadius: 8, lineWidth: 1.25, fontSize: 13 },
    },
  },
  kanban: { maxWidth: 680 },
  mermaidConfig: { c4: { c4ShapeInRow: 2, c4BoundaryInRow: 1 } },
} as const;

const frontMatter = /^\s*---\r?\n[\s\S]*?\r?\n---[^\S\n]*(?:\r?\n|$)/;

/** genui раскрашивает схему под рукописную: снимаем именно его раскраску, а оформление автора не трогаем. */
function unsketched(source: string): string {
  const head = frontMatter.exec(source)?.[0];
  if (head === undefined || !head.includes("handDrawnSeed: 7")) return source;
  return source.slice(head.length).split("\n").filter((line) => !/^\s*(?:classDef sketch|class \S+ sketch)(?:Decision|Store|Terminal|Event)\b/.test(line)).join("\n");
}

/** Вид схемы: первое слово после шапки и комментариев. */
export function kind(source: string): string {
  const line = source.replace(frontMatter, "").split("\n").map((line) => line.trim()).find((line) => line !== "" && !line.startsWith("%%"));
  return /^[\w-]+/.exec(line ?? "")?.[0].toLowerCase() ?? "";
}

/** Колонка чата узкая и листается вниз, поэтому схемы слева направо кладём сверху вниз: иначе текст мельчает. */
function vertical(source: string): string {
  const turn = (_: string, head: string, side: string) => head + (side.toUpperCase() === "RL" ? "BT" : "TB");
  return source.replace(/^(\s*(?:flowchart(?:-elk)?|graph)[^\S\n]+)(LR|RL)\b/im, turn).replace(/^(\s*direction[^\S\n]+)(LR|RL)\b/gim, turn);
}

export const prepared = (source: string): string => vertical(unsketched(source));

function scope(rules: CSSRuleList, root: string): void {
  for (const rule of rules) {
    if (rule instanceof CSSStyleRule) {
      const selector = rule.selectorText;
      rule.selectorText = selector.includes("(")
        ? `${root} :is(${selector})`
        : selector.split(",").map((part) => part.trim()).map((part) => (/^svg\b/.test(part) ? root + part.slice(3) : `${root} ${part}`)).join(", ");
    }
    if (rule instanceof CSSGroupingRule) scope(rule.cssRules, root);
  }
}

/**
 * Стили схемы действуют только на неё, а узлы подписаны так же, как в Mermaid:
 * по этим id карточки genui находят узлы с подробностями и открывают схему на весь экран.
 */
export function dressed(svg: string, id: string, kind: string): string {
  return svg
    .replace(/^<svg\b/, `<svg id="${id}" aria-roledescription="${kind}" data-diagram=""`)
    .replaceAll("mix-blend-mode:multiply", "mix-blend-mode:normal")
    // Пробел нулевой ширины в рисунке: без него строки подписи слипаются, когда карточка читает её текстом.
    .replace(/<\/tspan>\s*(?=<tspan\b[^>]*\sx=)/g, '</tspan><tspan font-size="0"> </tspan>')
    .replace(/<g class="((?:node|actor|entity|[\w-]+-node)[^"]*)" data-id="([^"]*)"/g, `<g id="${id}-flowchart-$2-0" class="node $1" data-id="$2"`)
    .replace(/<g class="subgraph" data-id="([^"]*)"/g, `<g id="${id}-$1" class="subgraph cluster" data-id="$1"`)
    .replace(/<style>([\s\S]*?)<\/style>/g, (_, css: string) => {
      const sheet = new CSSStyleSheet();
      sheet.replaceSync(css);
      scope(sheet.cssRules, `#${id}`);
      return `<style>${Array.from(sheet.cssRules, (rule) => rule.cssText).join("\n")}\n#${id} .edge-label rect{stroke:none}</style>`;
    });
}

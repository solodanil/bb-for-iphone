// Ширины колонок. Браузер раздаёт их сам, но на телефоне сжимает длинный текст в столбик из пары букв.
// Те же правила в приложении: TableColumns в StreamingMarkdownText.swift, правки нужны в обоих местах.

export interface Column {
  /** Ширина, при которой ничего не переносится. */
  readonly natural: number;
  /** Ширина самого длинного слова. */
  readonly word: number;
}

const clamp = (value: number, low: number, high: number) => Math.min(Math.max(value, low), high);

/**
 * Сначала пробуем уместить таблицу без прокрутки, но чтобы слова не рвались, а текст не вытягивался в столбик.
 * Не вышло — даём колонкам удобную ширину, и таблица листается вбок. `unit` — во сколько раз крупнее обычного текст.
 */
export function columnWidths(columns: readonly Column[], available: number, unit = 1): number[] {
  const total = (widths: readonly number[]) => widths.reduce((sum, width) => sum + width, 0);
  const natural = columns.map((column) => column.natural);
  if (total(natural) <= available) return natural;
  const widths = (lines: number, low: number, high: number) =>
    columns.map(({ natural, word }) => Math.min(natural, Math.max(Math.min(word, 240 * unit), clamp(natural / lines, low * unit, high * unit))));
  // Короткую колонку переносим, только если без этого таблица не помещается.
  const base = [widths(5, 120, 200), widths(5, 88, 200)].find((tight) => total(tight) <= available) ?? widths(4, 120, 240);
  const spare = available - total(base);
  if (spare <= 0) return peeking(base, columns, available, unit);
  // Остаток получают те, кому не хватило, и тем больше, чем больше не хватило.
  const wanted = total(natural) - total(base);
  return base.map((width, index) => width + (spare * (natural[index]! - width)) / wanted);
}

/** Если край экрана совпал с границей колонок, не видно, что таблица листается: сужаем одну, чтобы выглянула следующая. */
function peeking(widths: number[], columns: readonly Column[], available: number, unit: number): number[] {
  const peek = 36 * unit;
  let edge = 0;
  for (let last = 0; last < widths.length - 1; last++) {
    edge += widths[last]!;
    const extra = edge - (available - peek);
    if (extra <= 0) continue;
    if (extra > peek * 2) break;
    const slack = widths.slice(0, last + 1).map((width, index) => width - Math.max(Math.min(columns[index]!.word, 240 * unit), 88 * unit));
    const roomy = slack.indexOf(Math.max(...slack));
    return slack[roomy]! < extra ? widths : widths.map((width, index) => (index === roomy ? width - extra : width));
  }
  return widths;
}

const TABLES = "#root .overflow-x-auto > table.text-left, #root .bb-table > table";
/** У полосы или графика своей ширины нет. */
const STRETCHY = '[role="progressbar"], [role="meter"], svg:not([data-icon]), canvas, input, img';
const laid = new WeakMap<HTMLTableElement, string>();

function layOut(table: HTMLTableElement, isChanged: boolean) {
  const scroller = table.parentElement!, first = table.rows[0];
  const style = getComputedStyle(scroller);
  const available = Math.floor(scroller.getBoundingClientRect().width - parseFloat(style.paddingLeft) - parseFloat(style.paddingRight));
  const unit = parseFloat(getComputedStyle(document.documentElement).fontSize) / 16;
  const key = `${available} ${unit}`;
  if (first === undefined || available <= 0 || (!isChanged && laid.get(table) === key)) return;
  laid.set(table, key);
  const cells = [...first.cells], scrolled = scroller.scrollLeft;
  const measure = (kind: "natural" | "word") => {
    table.dataset.measure = kind;
    return cells.map((cell) => cell.getBoundingClientRect().width);
  };
  table.style.width = "";
  for (const cell of cells) cell.style.width = "";
  const natural = measure("natural"), word = measure("word");
  delete table.dataset.measure;
  const columns = cells.map((_, index) => {
    const isStretchy = [...table.rows].some((row) => row.cells[index]?.querySelector(STRETCHY));
    const least = isStretchy ? 96 * unit : 0;
    // Запас в пиксель: из-за округления последнее слово иначе падает на новую строку.
    return { natural: Math.max(Math.ceil(natural[index]!) + 1, least), word: Math.max(Math.ceil(word[index]!) + 1, least) };
  });
  let widths = columnWidths(columns, available, unit);
  const sum = widths.reduce((total, width) => total + width, 0);
  // Узкая таблица растягивается: линии идут на всю карточку.
  if (sum < available) widths = widths.map((width) => (width * available) / sum);
  // Таблица во всю карточку листается до самой рамки, а не обрывается у полей.
  const card = scroller.closest<HTMLElement>("section.rounded-xl.border");
  scroller.classList.toggle("bb-bleed", sum > available && card !== null && Math.abs(card.clientWidth - 32 - available) <= 1);
  table.style.width = `${Math.max(sum, available)}px`;
  cells.forEach((cell, index) => (cell.style.width = `${widths[index]}px`));
  scroller.scrollLeft = scrolled;
}

/** Следит за таблицами на странице: они появляются по мере ответа, на вкладках и при повороте экрана. */
export function watchTables(root: HTMLElement) {
  const sizes = new ResizeObserver((entries) => {
    for (const { target } of entries) {
      const table = target.querySelector<HTMLTableElement>(":scope > table");
      if (table) layOut(table, false);
    }
  });
  const seen = new WeakSet<Element>();
  new MutationObserver((changes) => {
    for (const table of root.querySelectorAll<HTMLTableElement>(TABLES)) {
      const isNew = !seen.has(table);
      if (isNew) {
        seen.add(table);
        sizes.observe(table.parentElement!);
      }
      if (isNew || changes.some(({ target }) => table.contains(target))) layOut(table, true);
    }
  }).observe(root, { childList: true, characterData: true, subtree: true });
}

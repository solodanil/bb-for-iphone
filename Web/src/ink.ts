// Подсветка кода. Те же правила у обычного текста ответа, в BBApp/Core/Cards/CodeInk.swift.
const strings = /("(?:[^"\\\n]|\\.)*"|'(?:[^'\\\n]|\\.)*'|`(?:[^`\\]|\\.)*`)/.source;
const numbers = /(?<![\w$])(0x[\da-fA-F_]+|\d[\d_]*(?:\.\d+)?)(?![\w])/.source;
const words = (list: string) => list.trim().split(/\s+/).join("|");
const keywords = `(?<![\\w$.-])(${words(`
  abstract as async await break case catch class const continue def default defer del do elif else enum except export extends extension
  false False final finally fn for from func function guard if impl import in init interface is lambda let match mut new nil None not null
  or override package pass private protocol public raise return self static struct super switch this throw throws true True try type
  typeof undefined use var void where while with yield
  then fi done esac local`)})(?![\\w$-])`;
const sqlKeywords = `(?<![\\w$])(${words(`
  select from where join left right inner outer on group by order having limit insert into values update set delete create table
  alter drop index and or not null is in as distinct union with case when then else end asc desc`)})(?!\\w)`;

const rule = (comment: RegExp, list = keywords, flags = "g") => new RegExp([comment.source, strings, numbers, list].join("|"), flags);
const slashed = rule(/(\/\/[^\n]*|\/\*[\s\S]*?\*\/)/);
const hashed = rule(/((?<![^\s])#[^\n]*)/);
const dashed = rule(/(--[^\n]*|\/\*[\s\S]*?\*\/)/, sqlKeywords, "gi");

const rules = new Map<string, RegExp>([
  ..."js jsx ts tsx mjs cjs javascript typescript json json5 jsonc swift go rust rs java kotlin kt c h cpp c++ cs csharp php dart scala css scss"
    .split(" ")
    .map((name) => [name, slashed] as const),
  ..."py python sh bash zsh shell yaml yml toml ruby rb ini dockerfile makefile".split(" ").map((name) => [name, hashed] as const),
  ["sql", dashed],
]);
const kinds = ["comment", "string", "number", "keyword"] as const;

export type Ink = { readonly text: string; readonly kind: (typeof kinds)[number] | null };

/** Код кусками с видом каждого. Незнакомый язык и огромный файл остаются одним куском. */
export function ink(code: string, language: string): Ink[] {
  const found = code.length > 20_000 ? undefined : rules.get(language.toLowerCase());
  if (found === undefined) return [{ text: code, kind: null }];
  const pieces: Ink[] = [];
  let end = 0;
  for (const match of code.matchAll(found)) {
    const kind = kinds[match.slice(1).findIndex((group) => group !== undefined)] ?? null;
    if (match.index > end) pieces.push({ text: code.slice(end, match.index), kind: null });
    pieces.push({ text: match[0], kind });
    end = match.index + match[0].length;
  }
  if (end < code.length) pieces.push({ text: code.slice(end), kind: null });
  return pieces;
}

// node --test tables.test.mjs
import assert from "node:assert/strict";
import { test } from "node:test";
import { columnWidths } from "./src/tables.ts";

const sum = (widths) => widths.reduce((total, width) => total + width, 0);
const text = (natural, word = 90) => ({ natural, word });

test("таблица, которая помещается, не меняется", () => {
  assert.deepEqual(columnWidths([text(80), text(120)], 330), [80, 120]);
});

test("короткая колонка и описание помещаются без прокрутки", () => {
  const widths = columnWidths([text(110), text(3000)], 330);
  assert.ok(Math.abs(sum(widths) - 330) < 0.01);
  assert.equal(widths[0], 110);
});

test("много длинного текста листается вбок, а не сжимается в столбик", () => {
  assert.deepEqual(columnWidths([text(90), text(900), text(700), text(1200)], 330), [90, 204, 175, 240]);
});

test("на границе колонок выглядывает следующая", () => {
  assert.deepEqual(columnWidths([text(112), text(1200), text(900)], 328), [112, 180, 225]);
});

test("слово не рвётся, но адрес не растягивает колонку", () => {
  const widths = columnWidths([text(400, 170), text(2000, 2000), text(500)], 330);
  assert.equal(widths[0], 170);
  assert.equal(widths[1], 240);
});

test("с крупным шрифтом колонки шире", () => {
  assert.deepEqual(columnWidths([text(4000), text(4000)], 330, 1.5), [276, 360]);
});

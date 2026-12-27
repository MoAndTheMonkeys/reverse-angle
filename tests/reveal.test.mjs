import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const page = readFileSync(new URL('../native/reveal.html', import.meta.url), 'utf8');
const rules = page.match(/<script id="rules">([\s\S]*?)<\/script>/)[1];
const { judge, moments, toRows } = new Function(rules + ';return{judge,moments,toRows}')();

const ends = [[55, 56.7, .2, .2], [56.7, 58.4, .8, .2], [58.4, 60, .2, .8]];
const faces = [[20, 22.5, .2, .4], [22.5, 25, .8, .4]];
const data = (over = {}) => ({ duration: 60, setup: .06, end: .07, closed: true, cuts: [0], cards: [], marks: [...faces, ...ends], faces: [],
  checks: [{ name: 'Faces', from: 20, to: 25, points: faces }, { name: 'End check', from: 55, to: 60, points: ends }], ...over });
const at = (t, points) => points.find(p => t >= p[0] && t < p[1]);
const rows = (change = () => ({})) => toRows(Array.from({ length: 600 }, (_, i) => {
  const t = i / 10, mark = at(t, [...faces, ...ends]);
  const r = { x: mark ? mark[2] : .5, y: mark ? mark[3] : .5, turn: 0, nod: 0, distance: .55, mouth: 0, brow: 0, ...change(t) };
  return [t, r.x, r.y, r.turn, r.nod, r.distance, r.mouth, r.brow];
}));

test('eyes on the mark from start to end are usable', () => {
  const j = judge(rows(), data());
  assert.equal(j.level, 2);
  assert.ok(j.stretches.every(s => s.level === 2));
});
test('a missed setup or a missed end check is never usable', () => {
  assert.equal(judge(rows(), data({ setup: .13 })).level, 0);
  assert.equal(judge(rows(), data({ setup: null })).level, 0);
  const off = judge(rows(t => t >= 55 ? { x: .5 + (at(t, ends)[2] - .5) * .2 } : {}), data());
  assert.equal(off.level, 0);
  assert.equal(off.stretches.at(-1).level, 0);
});
test('no closing check leaves the run partly usable at best', () => {
  const j = judge(rows(), data({ end: null, closed: false, checks: [data().checks[0]] }));
  assert.equal(j.level, 1);
  assert.match(j.why, /No check at the end/);
});
test('lost eyes stay unknown and lower the verdict', () => {
  assert.equal(judge(rows(t => t > 10 && t < 50 && !at(t, faces) ? { x: null, y: null } : {}), data()).level, 0);
  assert.equal(judge(rows(t => t > 30 && t < 53 ? { x: null, y: null } : {}), data()).level, 1);
});
test('lights that aimed the eyes count as no proof', () => {
  const aim = [[1, 3, .2, .2], [3, 5, .8, .2], [5, 7, .2, .8]];
  const j = judge(rows(t => at(t, aim) ? { x: at(t, aim)[2], y: at(t, aim)[3] } : {}), data({ checks: [{ name: 'Lights', from: 1, to: 7, points: aim }, ...data().checks] }));
  const lights = j.checks.find(c => c.name === 'Lights');
  assert.equal(lights.pass, null);
  assert.ok(lights.error < .02);
});
test('a turned head lowers trust until a check passes in that position', () => {
  const j = judge(rows(t => t > 30 && t < 50 ? { turn: 9 } : {}), data());
  assert.equal(j.stretches.find(s => s.from === 35).level, 1);
  assert.equal(judge(rows(t => t > 30 && t < 50 ? { turn: 20 } : {}), data()).stretches.find(s => s.from === 35).level, 0);
  assert.equal(judge(rows(t => t > 15 ? { turn: 9 } : {}), data()).stretches.find(s => s.from === 35).level, 2);
});
test('moments report what happened and name no feeling', () => {
  const d = data(), r = rows(t => t > 30 && t < 34 ? { x: null, y: null } : t > 40 && t < 41 ? { mouth: .5 } : {});
  const found = moments(r, d, judge(r, d)).map(m => m.title);
  assert.ok(found.includes('Eyes lost, 4 s') && found.includes('Mouth moved'), found.join());
  assert.ok(!/smile|happy|bored|attention|emotion/i.test(rules));
});
test('the page keeps every number on this device', () => {
  assert.ok(!/https?:\/\/|fetch\(|XMLHttpRequest|WebSocket|sendBeacon/.test(page));
});
test('nothing darkens the film under the eyes', () => {
  assert.ok(!/destination-out|globalCompositeOperation|grayscale|brightness\(/.test(page));
});

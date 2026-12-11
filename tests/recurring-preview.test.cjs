const test = require('node:test');
const assert = require('node:assert/strict');
const ts = require('typescript'), fs = require('node:fs'), vm = require('node:vm');
const context = { exports: {}, Date };
vm.runInNewContext(ts.transpileModule(fs.readFileSync('lib/recurringPreview.ts','utf8'), { compilerOptions: { module: ts.ModuleKind.CommonJS } }).outputText, context);
const preview = (r,d) => JSON.parse(JSON.stringify(context.exports.recurringPreview(r,d)));
const rule = { cadence_unit:'week', interval_count:1, target_count:3, starts_on:'2026-12-03', ends_on:null };
test('selected day previews the anchored week, without changing the rule', () => {
 assert.deepEqual(preview(rule,'2026-12-10'),{start:'2026-12-10',end:'2026-12-16',target:3});
 assert.equal(rule.starts_on,'2026-12-03');
});
test('daily preview honors the recurrence end and does not invent earlier occurrences', () => {
 const r={...rule,cadence_unit:'day',ends_on:'2026-12-31'};
 assert.equal(preview(r,'2027-01-01'),null);
 assert.equal(preview(r,'2026-12-02'),null);
 assert.deepEqual(preview(r,'2026-12-31'),{start:'2026-12-31',end:'2026-12-31',target:3});
});
test('monthly preview clamps month-end anchors through leap years', () => {
 assert.deepEqual(preview({...rule,cadence_unit:'month',starts_on:'2028-01-31'},'2028-02-29'),{start:'2028-02-29',end:'2028-03-30',target:3});
});
test('pending rule affects previews only from its effective date', () => {
 const r={...rule,pending_rule:{effective_on:'2026-12-10',cadence_unit:'day',interval_count:1,target_count:1}};
 assert.equal(preview(r,'2026-12-09').target,3);
 assert.deepEqual(preview(r,'2026-12-10'),{start:'2026-12-10',end:'2026-12-10',target:1});
});
test('range preview lists seven daily periods but only one weekly period', () => {
 const range = context.exports.recurringRangePreview;
 assert.equal(range({...rule,cadence_unit:'day',starts_on:'2026-12-07'},'2026-12-07','2026-12-13').periods.length,7);
 assert.equal(range({...rule,starts_on:'2026-12-07'},'2026-12-07','2026-12-13').periods.length,1);
 assert.equal(range(rule,'2026-12-13','2026-12-07').periods.length,0);
 assert.equal(range({...rule,cadence_unit:'day'},'2026-12-07','2026-12-13',2).hasMore,true);
});

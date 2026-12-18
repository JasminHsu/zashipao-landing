const test = require('node:test'), assert = require('node:assert/strict');
const ts = require('typescript'), fs = require('node:fs'), vm = require('node:vm');
const context = { exports: {}, Date };
vm.runInNewContext(ts.transpileModule(fs.readFileSync('lib/taskViewRules.ts','utf8'), { compilerOptions: { module: ts.ModuleKind.CommonJS } }).outputText, context);
const { allowedTaskRange, calendarDays, taskGroupRank, occurrenceKey } = context.exports;
test('date limits include endpoints, reject excess and reversed ranges', () => {
 assert.equal(allowedTaskRange('2027-03-08','2027-03-08','2027-03-08',31),true);
 assert.equal(allowedTaskRange('2027-03-09','2027-03-09','2027-03-08',31),false);
 assert.equal(allowedTaskRange('2026-12-01','2026-12-31','2027-03-08',31),true);
 assert.equal(allowedTaskRange('2026-12-01','2027-01-01','2027-03-08',31),false);
 assert.equal(allowedTaskRange('2026-12-31','2026-12-01','2027-03-08',31),false);
 assert.equal(calendarDays('2027-03-01','2027-03-31'),31);
});
test('open precedes handled, handled precedes fully complete', () => {
 assert.equal(taskGroupRank([{}, {archived:true}]),0);
 assert.equal(taskGroupRank([{archived:true}]),1);
 assert.equal(taskGroupRank([{archived:true},{completed:true}]),1);
 assert.equal(taskGroupRank([{completed:true},{completed:true}]),2);
});
test('occurrence identities are distinct across goals and stable across materialization', () => {
 const a={id:-1,recurringGoalId:'a',periodStart:'2027-03-01',occurrenceNumber:1};
 assert.equal(occurrenceKey(a),occurrenceKey({...a,id:123}));
 assert.notEqual(occurrenceKey(a),occurrenceKey({...a,recurringGoalId:'b'}));
 assert.notEqual(occurrenceKey(a),occurrenceKey({...a,occurrenceNumber:2}));
});

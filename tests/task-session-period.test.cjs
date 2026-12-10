const test = require('node:test'), assert = require('node:assert/strict');
const ts = require('typescript'), fs = require('node:fs'), vm = require('node:vm');
const context = { exports: {}, Date, Intl, require: () => ({}) };
vm.runInNewContext(ts.transpileModule(fs.readFileSync('lib/taskSessionPeriod.ts','utf8'), { compilerOptions: { module: ts.ModuleKind.CommonJS } }).outputText, context);
const matches = context.exports.matchesTaskPeriods;
const period = {start:'2026-12-15',end:'2026-12-15',timeZone:'America/Los_Angeles'};
test('daily period uses task timezone and inclusive local dates',()=>{
 assert.equal(matches('2026-12-15T07:59:00Z',[period]),false);
 assert.equal(matches('2026-12-15T08:00:00Z',[period]),true);
 assert.equal(matches('2026-12-16T07:59:00Z',[period]),true);
 assert.equal(matches('2026-12-16T08:00:00Z',[period]),false);
});
test('weekly and monthly periods accept only dates inside both boundaries',()=>{
 for(const end of ['2026-12-21','2027-01-14']) {
 const p={...period,end};
 assert.equal(matches('2026-12-15T12:00:00Z',[p]),true);
 assert.equal(matches('2027-02-01T12:00:00Z',[p]),false);
 }
});
test('batch requires all periods while one-time tasks impose no date restriction',()=>{
 assert.equal(matches('2026-12-15T12:00:00Z',[]),true);
 assert.equal(matches('2026-12-15T12:00:00Z',[period,{...period,start:'2026-12-16',end:'2026-12-16'}]),false);
 assert.equal(matches('2026-12-15T12:00:00Z',[period,{...period,start:'2026-12-14',end:'2026-12-20'}]),true);
});
test('completion opens at local period start, independently of the scheduled session date', () => {
 const started = context.exports.hasPeriodStarted;
 assert.equal(started(period, new Date('2026-12-15T07:59:59Z')), false);
 assert.equal(started(period, new Date('2026-12-15T08:00:00Z')), true);
 assert.equal(started({...period, end:'2026-12-21'}, new Date('2026-12-16T08:00:00Z')), true);
 assert.equal(started({...period, start:'2026-12-22', end:'2026-12-28'}, new Date('2026-12-16T08:00:00Z')), false);
});

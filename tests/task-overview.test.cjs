const test = require('node:test'), assert = require('node:assert/strict');
const ts = require('typescript'), fs = require('node:fs'), vm = require('node:vm');
const context = { exports: {}, Date, Intl, Set, Map };
vm.runInNewContext(ts.transpileModule(fs.readFileSync('lib/taskOverview.ts','utf8'), { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 } }).outputText, context);
const { taskOverview } = context.exports;
const now = Date.parse('2026-12-08T20:00:00Z');
test('local Monday boundary, undone and missing timestamps, archived completions and active days', () => {
 const tasks = [
 {id:1,title:'a',completed:true,completedAt:'2026-12-07T07:59:00Z'},
 {id:2,title:'b',completed:true,archived:true,completedAt:'2026-12-07T08:00:00Z',recurringGoalId:'g'},
 {id:3,title:'b',completed:true,completedAt:'2026-12-07T12:00:00Z',recurringGoalId:'g'},
 {id:4,title:'c',completed:false,completedAt:'2026-12-08T12:00:00Z'},
 {id:5,title:'d',completed:true},
 ];
 const result=taskOverview(tasks,[],now,'America/Los_Angeles');
 assert.equal(result.days[0],'2026-12-07');
 assert.equal(result.completed.length,2);
 assert.equal(result.activeDays.size,1);
 assert.equal(result.groups[0].count,2);
});
test('today arrangements exclude ended, completed, skipped, other local dates and duplicate tasks', () => {
 const tasks=[{id:1,title:'a'},{id:2,title:'b',completed:true},{id:3,title:'c',skippedAt:'today'},{id:4,title:'d'}];
 const booking=(id,start,end,ids)=>({id,sessions:{starts_at:start,ends_at:end,title:'room'},booking_tasks:ids.map(task_id=>({task_id}))});
 const bookings=[booking('a','2026-12-08T21:00:00Z','2026-12-08T22:00:00Z',[1,2,3]),booking('b','2026-12-08T23:00:00Z','2026-12-09T00:00:00Z',[1]),booking('c','2026-12-08T19:00:00Z','2026-12-08T20:00:00Z',[4]),booking('d','2026-12-09T08:00:00Z','2026-12-09T09:00:00Z',[4])];
 const result=taskOverview(tasks,bookings,now,'America/Los_Angeles');
 assert.equal(result.scheduled.length,1);
 assert.equal(result.scheduled[0].booking.id,'a');
});

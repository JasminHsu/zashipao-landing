const { test } = require('node:test');
const assert = require('node:assert/strict');
const ts = require('typescript');
const fs = require('node:fs');
const vm = require('node:vm');

const exportsObject = {};
vm.runInNewContext(ts.transpileModule(fs.readFileSync('lib/attendanceStatus.ts', 'utf8'), {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText, { exports: exportsObject, Date });

const { ATTENDANCE_SYNC_GRACE_MS, shouldWarnAttendanceUnavailable } = exportsObject;

test('attendance delivery has a reconnect grace period', () => {
  assert.equal(shouldWarnAttendanceUnavailable('unavailable', 1000, 1000 + ATTENDANCE_SYNC_GRACE_MS - 1), false);
  assert.equal(shouldWarnAttendanceUnavailable('unavailable', 1000, 1000 + ATTENDANCE_SYNC_GRACE_MS), true);
});

test('waiting and recording states never show the unavailable warning', () => {
  assert.equal(shouldWarnAttendanceUnavailable('waiting', 1000, 100000), false);
  assert.equal(shouldWarnAttendanceUnavailable('recording', 1000, 100000), false);
});

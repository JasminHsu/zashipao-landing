const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs'), vm = require('node:vm'), ts = require('typescript');
function setup(batchError = false) {
  let authChange, validation = async () => ({ data: { user: { id: 'A' } }, error: null });
  const timers = [], writes = [], reads = [], rpcCalls = [], exports = {};
  const client = {
    auth: { onAuthStateChange: callback => { authChange = callback; }, getUser: () => validation() },
    rpc: async (name, params) => { rpcCalls.push([name, params]); return { error: null }; },
    from: () => ({
      select: () => ({ eq: (_, owner) => ({ order: async () => { reads.push(owner); return { data: [{ id: 1, title: owner + ' task', first_noticed: '2026-11-05' }], error: null }; } }) }),
      update: values => ({ eq: (column, owner) => ({ in: (_, ids) => ({ select: async () => {
        writes.push({ values, column, owner, ids });
        return { data: batchError ? null : ids.map(id => ({ id })), error: batchError ? new Error('offline') : null };
      } }) }) }),
      upsert: rows => { writes.push(rows); return { select: async () => ({ data: rows.map(({ id }) => ({ id })), error: null }) }; },
      delete: () => { writes.push('delete'); return { eq: () => ({ in: (_, ids) => ({ select: async () => ({ data: ids.map(id => ({ id })), error: null }) }) }) }; }
    })
  };
  const code = ts.transpileModule(fs.readFileSync('components/useSharedTasks.ts', 'utf8'), { compilerOptions: { module: ts.ModuleKind.CommonJS } }).outputText;
  vm.runInNewContext(code, { exports, Event, setTimeout: fn => timers.push(fn), window: { addEventListener() {}, dispatchEvent() {} }, require: name => name === 'react' ? { useEffect: fn => fn(), useSyncExternalStore: (_, snapshot) => snapshot() } : { browserAuth: () => client } });
  const snapshot = () => exports.useSharedTasks(); snapshot();
  return { snapshot, writes, reads, rpcCalls, validate: fn => { validation = fn; }, change: id => authChange('SIGNED_IN', { user: { id } }), async ready() { this.change('A'); timers.length = 0; await snapshot()[2].reload(); } };
}
test('deleted account clears cached tasks and blocks writes', async () => {
  for (const status of [401, 403]) {
    const f = setup(); await f.ready();
    f.validate(async () => ({ data: { user: null }, error: { status } }));
    assert.equal(await f.snapshot()[1](tasks => [...tasks, { id: 2, title: 'new', firstNoticed: '2026-11-05' }]), false);
    assert.equal(f.writes.length, 0); assert.equal(f.snapshot()[0].length, 0);
    assert.equal(f.snapshot()[2].userId, null); assert.equal(f.snapshot()[2].saving, false);
    assert.match(f.snapshot()[2].error, /重新登入/);
  }
});
test('network failure preserves identity and cached data for retry', async () => {
  const f = setup(); await f.ready();
  f.validate(async () => { throw Error('offline'); });
  await f.snapshot()[1]([]);
  assert.equal(f.writes.length, 0); assert.equal(f.snapshot()[2].userId, 'A');
  assert.equal(f.snapshot()[0].length, 1); assert.equal(f.snapshot()[2].saving, false);
  assert.doesNotMatch(f.snapshot()[2].error, /登入已失效/);
});
test('refresh clears deleted identity before requesting private data', async () => {
  const f = setup(); await f.ready(); const count = f.reads.length;
  f.validate(async () => ({ data: { user: null }, error: null }));
  await f.snapshot()[2].reload();
  assert.equal(f.reads.length, count); assert.equal(f.snapshot()[0].length, 0);
  assert.equal(f.snapshot()[2].loading, false);
});
test('account switch during verification cannot write or clear new account state', async () => {
  const f = setup(); await f.ready(); let resolve;
  f.validate(() => new Promise(r => { resolve = r; }));
  const pending = f.snapshot()[1]([]);
  f.change('B'); resolve({ data: { user: null }, error: { status: 403 } });
  assert.equal(await pending, false); assert.equal(f.writes.length, 0);
  assert.equal(f.snapshot()[2].userId, 'B'); assert.equal(f.snapshot()[2].error, '');
});
test('valid account can save and remove tasks', async () => {
  const f = setup(); await f.ready();
  assert.equal(await f.snapshot()[1](tasks => tasks.map(t => ({ ...t, title: 'edited' }))), true);
  assert.equal(f.snapshot()[0][0].title, 'edited');
  assert.equal(await f.snapshot()[1]([]), true); assert.equal(f.snapshot()[0].length, 0);
  assert.equal(f.writes.length, 2);
});
test('completion changes use the completion RPC instead of direct upsert', async () => {
  const f = setup(); await f.ready();
  assert.equal(await f.snapshot()[1](tasks => tasks.map(task => ({ ...task, completed: true }))), true);
  assert.equal(f.rpcCalls.length, 1);
  assert.equal(f.rpcCalls[0][0], 'set_task_completion');
  assert.equal(f.rpcCalls[0][1].p_task_id, 1);
  assert.equal(f.rpcCalls[0][1].p_completed, true);
  assert.equal(f.writes.length, 0);
});

test('batch completion and undo use one owner-scoped update without the new RPC', async () => {
  const f = setup(); await f.ready();
  await f.snapshot()[1](tasks => [...tasks, { ...tasks[0], id: 2 }]);
  f.writes.length = 0;
  for (const completed of [true, false]) {
    assert.equal(await f.snapshot()[1](tasks => tasks.map(task => ({ ...task, completed }))), true);
    const write = f.writes.at(-1);
    assert.equal(write.owner, 'A'); assert.equal(write.column, 'user_id');
    assert.equal(write.values.completed, completed);
    assert.deepEqual(Array.from(write.ids), [1, 2]);
    assert.ok(f.snapshot()[0].every(task => task.completed === completed));
  }
  assert.equal(f.writes.length, 2); assert.equal(f.rpcCalls.length, 0);
});
test('failed batch completion preserves the previous task states', async () => {
  const f = setup(true); await f.ready();
  await f.snapshot()[1](tasks => [...tasks, { ...tasks[0], id: 2 }]);
  assert.equal(await f.snapshot()[1](tasks => tasks.map(task => ({ ...task, completed: true }))), false);
  assert.ok(f.snapshot()[0].every(task => !task.completed));
  assert.equal(f.snapshot()[2].saving, false);
  assert.ok(f.snapshot()[2].error);
});

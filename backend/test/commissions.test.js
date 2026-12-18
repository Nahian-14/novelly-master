import assert from 'node:assert/strict';
import { once } from 'node:events';
import { test } from 'node:test';

import { createApp } from '../src/app.js';
import { commissionPrice } from '../src/commissions.js';

function matches(doc, filter) {
  return Object.entries(filter).every(([key, expected]) => {
    if (key === '$or') return expected.some((part) => matches(doc, part));
    const actual = doc[key];
    if (expected && typeof expected === 'object' && !(expected instanceof Date)) {
      if ('$in' in expected) return expected.$in.includes(actual);
      if ('$exists' in expected) return (actual !== undefined) === expected.$exists;
    }
    return actual === expected;
  });
}

class MemoryCollection {
  documents = new Map();

  async findOne(filter) {
    return [...this.documents.values()].find((doc) => matches(doc, filter)) ?? null;
  }

  find(filter = {}) {
    let rows = [...this.documents.values()].filter((doc) => matches(doc, filter));
    const cursor = {
      sort: (spec) => {
        const keys = Object.entries(spec);
        rows = [...rows].sort((a, b) => {
          for (const [key, dir] of keys) {
            const av = a[key] instanceof Date ? a[key].getTime() : a[key];
            const bv = b[key] instanceof Date ? b[key].getTime() : b[key];
            if (av === bv) continue;
            if (av === undefined) return 1;
            if (bv === undefined) return -1;
            return (av < bv ? -1 : 1) * dir;
          }
          return 0;
        });
        return cursor;
      },
      limit: (n) => {
        rows = rows.slice(0, n);
        return cursor;
      },
      toArray: async () => rows,
    };
    return cursor;
  }

  async countDocuments(filter = {}) {
    return [...this.documents.values()].filter((doc) => matches(doc, filter)).length;
  }

  async updateOne(filter, update, { upsert = false } = {}) {
    let doc = await this.findOne(filter);
    if (!doc) {
      if (!upsert) return { matchedCount: 0 };
      doc = { _id: filter._id, ...(update.$setOnInsert ?? {}) };
      this.documents.set(doc._id, doc);
    }
    Object.assign(doc, update.$set ?? {});
    return { matchedCount: 1 };
  }

  async deleteOne(filter) {
    const doc = await this.findOne(filter);
    if (doc) this.documents.delete(doc._id);
    return { deletedCount: doc ? 1 : 0 };
  }

  async deleteMany(filter) {
    const rows = [...this.documents.values()].filter((doc) => matches(doc, filter));
    rows.forEach((doc) => this.documents.delete(doc._id));
    return { deletedCount: rows.length };
  }
}

async function setup(t) {
  const c = {
    profiles: new MemoryCollection(),
    books: new MemoryCollection(),
    commissions: new MemoryCollection(),
  };
  const people = {
    artist: { uid: 'artist', name: 'Ada Artist', role: 'Cover Artist' },
    writer: { uid: 'writer', name: 'Wendy Writer', role: 'Writer' },
    pub: { uid: 'pub', name: 'Pat Press', role: 'Publisher' },
    other: { uid: 'other', name: 'Other Artist', role: 'Cover Artist' },
  };
  for (const p of Object.values(people)) {
    c.profiles.documents.set(p.uid, { _id: p.uid, ...p });
  }
  const app = createApp({
    ...c,
    verifyIdToken: async (token) => {
      if (!token.startsWith('t-')) throw new Error('bad');
      return { uid: token.slice(2) };
    },
  });
  const server = app.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(() => new Promise((resolve) => server.close(resolve)));
  const base = `http://127.0.0.1:${server.address().port}`;
  const call = async (as, method, path, body) => {
    const response = await fetch(`${base}${path}`, {
      method,
      headers: {
        ...(as ? { Authorization: `Bearer t-${as}` } : {}),
        'Content-Type': 'application/json',
      },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const text = await response.text();
    return { status: response.status, json: text ? JSON.parse(text) : null };
  };
  return { c, call };
}

const request = (extra = {}) => ({
  artistUid: 'artist',
  title: 'My Novel',
  concept: 'dark forest',
  isCustomArt: true,
  format: 'E-book & Print Jacket',
  deliverySpeed: 'Standard (5 Days)',
  ...extra,
});

test('price matches the form formula', () => {
  assert.equal(commissionPrice({ isCustomArt: true, format: 'E-book & Print Jacket', deliverySpeed: 'Standard (5 Days)' }), 6000);
  assert.equal(commissionPrice({ isCustomArt: false, format: 'Hardcover Collector Edition', deliverySpeed: 'Express Rush (48 Hours)' }), 4500);
  assert.equal(commissionPrice({ isCustomArt: true, format: 'x', deliverySpeed: 'Standard (5 Days)' }), null);
});

test('requests need auth and valid input', async (t) => {
  const { call } = await setup(t);
  assert.equal((await call(null, 'POST', '/api/commissions', request())).status, 401);
  assert.equal((await call('writer', 'POST', '/api/commissions', request({ title: '' }))).status, 400);
  assert.equal((await call('writer', 'POST', '/api/commissions', request({ format: 'free' }))).status, 400);
  assert.equal((await call('artist', 'POST', '/api/commissions', request())).status, 400);
  assert.equal((await call('writer', 'POST', '/api/commissions', request({ artistUid: 'pub' }))).status, 404);
  assert.equal((await call('writer', 'POST', '/api/commissions', request({ artistUid: 'ghost' }))).status, 404);
});

test('server sets the price, ignoring a client-sent one', async (t) => {
  const { call } = await setup(t);
  const r = await call('writer', 'POST', '/api/commissions', request({ price: 1 }));
  assert.equal(r.status, 201);
  assert.equal(r.json.price, 6000);
  assert.equal(r.json.status, 'requested');
  assert.equal(r.json.clientName, 'Wendy Writer');
});

test('artist sees received requests; client sees sent ones; others see nothing', async (t) => {
  const { call } = await setup(t);
  await call('writer', 'POST', '/api/commissions', request());
  await call('pub', 'POST', '/api/commissions', request({ title: 'Press book' }));
  const mine = await call('artist', 'GET', '/api/commissions/mine');
  assert.equal(mine.json.items.length, 2);
  assert.equal(mine.json.summary.requested, 2);
  assert.equal((await call('writer', 'GET', '/api/commissions/mine?as=client')).json.items.length, 1);
  assert.equal((await call('other', 'GET', '/api/commissions/mine')).json.items.length, 0);
});

test('status workflow and permissions', async (t) => {
  const { call } = await setup(t);
  const { json: item } = await call('writer', 'POST', '/api/commissions', request());
  const url = `/api/commissions/${item.id}/status`;
  assert.equal((await call('writer', 'PATCH', url, { status: 'accepted' })).status, 409);
  assert.equal((await call('other', 'PATCH', url, { status: 'accepted' })).status, 404);
  assert.equal((await call('artist', 'PATCH', url, { status: 'fulfilled' })).status, 409);
  assert.equal((await call('artist', 'PATCH', url, { status: 'bogus' })).status, 400);
  assert.equal((await call('artist', 'PATCH', url, { status: 'accepted' })).json.status, 'accepted');
  assert.equal((await call('writer', 'PATCH', url, { status: 'cancelled' })).status, 409);
  const done = await call('artist', 'PATCH', url, { status: 'fulfilled' });
  assert.equal(done.json.status, 'fulfilled');
  assert.ok(done.json.fulfilledAt);
  assert.equal((await call('artist', 'PATCH', url, { status: 'declined' })).status, 409);
});

test('client can cancel only while still requested', async (t) => {
  const { call } = await setup(t);
  const { json: item } = await call('writer', 'POST', '/api/commissions', request());
  const r = await call('writer', 'PATCH', `/api/commissions/${item.id}/status`, { status: 'cancelled' });
  assert.equal(r.json.status, 'cancelled');
});

test('payment tracking drives earned and unpaid totals', async (t) => {
  const { call } = await setup(t);
  const a = (await call('writer', 'POST', '/api/commissions', request())).json;
  const b = (await call('pub', 'POST', '/api/commissions', request({ isCustomArt: false }))).json;
  for (const item of [a, b]) {
    await call('artist', 'PATCH', `/api/commissions/${item.id}/status`, { status: 'accepted' });
  }
  assert.equal((await call('writer', 'PATCH', `/api/commissions/${a.id}/paid`, { paid: true })).status, 404);
  assert.equal((await call('artist', 'PATCH', `/api/commissions/${a.id}/paid`, { paid: 'yes' })).status, 400);
  await call('artist', 'PATCH', `/api/commissions/${a.id}/paid`, { paid: true });
  for (const item of [a, b]) {
    await call('artist', 'PATCH', `/api/commissions/${item.id}/status`, { status: 'fulfilled' });
  }
  const { summary } = (await call('artist', 'GET', '/api/commissions/mine')).json;
  assert.equal(summary.fulfilled, 2);
  assert.equal(summary.earned, 6000);
  assert.equal(summary.unpaid, 2500);
});

test('declined requests cannot be marked paid', async (t) => {
  const { call } = await setup(t);
  const a = (await call('writer', 'POST', '/api/commissions', request())).json;
  await call('artist', 'PATCH', `/api/commissions/${a.id}/status`, { status: 'declined' });
  assert.equal((await call('artist', 'PATCH', `/api/commissions/${a.id}/paid`, { paid: true })).status, 409);
});

test('fulfilled clients appear on the artist profile, others do not', async (t) => {
  const { call } = await setup(t);
  const a = (await call('writer', 'POST', '/api/commissions', request())).json;
  const b = (await call('pub', 'POST', '/api/commissions', request())).json;
  await call('artist', 'PATCH', `/api/commissions/${a.id}/status`, { status: 'accepted' });
  await call('artist', 'PATCH', `/api/commissions/${a.id}/status`, { status: 'fulfilled' });
  await call('artist', 'PATCH', `/api/commissions/${b.id}/status`, { status: 'accepted' });
  const profile = (await call('writer', 'GET', '/api/profiles/artist')).json;
  assert.equal(profile.completedCommissions, 1);
  assert.deepEqual(profile.workedWith.map((w) => [w.uid, w.role]), [['writer', 'Writer']]);
  const plain = (await call('writer', 'GET', '/api/profiles/writer')).json;
  assert.deepEqual(plain.workedWith.map((w) => w.uid), ['artist']);
});

test('profile search finds partial names, case-insensitively, by role', async (t) => {
  const { call } = await setup(t);
  const hit = await call('pub', 'GET', '/api/profiles?role=Writer&q=WEN');
  assert.deepEqual(hit.json.map((p) => p.uid), ['writer']);
  const miss = await call('pub', 'GET', '/api/profiles?role=Writer&q=zzz');
  assert.deepEqual(miss.json, []);
});

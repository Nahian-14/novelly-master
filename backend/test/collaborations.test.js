import assert from 'node:assert/strict';
import { once } from 'node:events';
import { test } from 'node:test';

import { createApp } from '../src/app.js';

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

  async insertOne(doc) {
    this.documents.set(doc._id, { ...doc });
    return { insertedId: doc._id };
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
    reader: { uid: 'reader', name: 'Rita Reader', role: 'Writer' },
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


const book = (extra = {}) => ({ title: 'Linked Book', ...extra });

async function publish(call, as, payload) {
  const created = await call(as, 'POST', '/api/books', payload);
  assert.equal(created.status, 201, JSON.stringify(created.json));
  await call(as, 'PATCH', `/api/books/${created.json.id}/publish`);
  return created.json;
}

test('book links are validated and set the publication name', async (t) => {
  const { call } = await setup(t);
  const ok = await call('writer', 'POST', '/api/books', book({ publisherUid: 'pub', coverArtistUid: 'artist' }));
  assert.equal(ok.status, 201);
  assert.equal(ok.json.publisherUid, 'pub');
  assert.equal(ok.json.publication, 'Pat Press');
  assert.equal(ok.json.coverArtistName, 'Ada Artist');
  for (const bad of [
    { publisherUid: 'artist' },
    { publisherUid: 'ghost' },
    { coverArtistUid: 'pub' },
    { coverArtistUid: 5 },
  ]) {
    assert.equal((await call('writer', 'POST', '/api/books', book(bad))).status, 400, JSON.stringify(bad));
  }
  const plain = await call('writer', 'POST', '/api/books', book({ publication: 'Unregistered House' }));
  assert.equal(plain.json.publication, 'Unregistered House');
  assert.equal(plain.json.publisherUid, undefined);
});

test('publishing a linked book fills in the publisher, writer and artist profiles', async (t) => {
  const { call } = await setup(t);
  const draft = await call('writer', 'POST', '/api/books', book({ publisherUid: 'pub', coverArtistUid: 'artist' }));
  // drafts are private: nothing appears yet
  let pubProfile = (await call('reader', 'GET', '/api/profiles/pub')).json;
  assert.deepEqual(pubProfile.linkedBooks, []);
  assert.deepEqual(pubProfile.workedWith, []);

  await call('writer', 'PATCH', `/api/books/${draft.json.id}/publish`);
  pubProfile = (await call('reader', 'GET', '/api/profiles/pub')).json;
  assert.deepEqual(pubProfile.linkedBooks.map((b) => [b.id, b.authorName, b.linkedAs]), [
    [draft.json.id, 'Wendy Writer', 'publisher'],
  ]);
  assert.deepEqual(pubProfile.workedWith.map((w) => [w.uid, w.role]), [['writer', 'Writer']]);

  const artist = (await call('reader', 'GET', '/api/profiles/artist')).json;
  assert.deepEqual(artist.linkedBooks.map((b) => b.linkedAs), ['cover-artist']);
  assert.deepEqual(artist.workedWith.map((w) => w.uid), ['writer']);

  const writer = (await call('reader', 'GET', '/api/profiles/writer')).json;
  assert.deepEqual(writer.workedWith.map((w) => w.uid).sort(), ['artist', 'pub']);
});

test('several books count as several projects', async (t) => {
  const { call } = await setup(t);
  await publish(call, 'writer', book({ publisherUid: 'pub' }));
  await publish(call, 'writer', book({ title: 'Second', publisherUid: 'pub' }));
  const writer = (await call('reader', 'GET', '/api/profiles/writer')).json;
  assert.equal(writer.workedWith[0].projects, 2);
  assert.equal((await call('reader', 'GET', '/api/profiles/pub')).json.linkedBooks.length, 2);
});

test('links can be changed or removed later, by the author only', async (t) => {
  const { call } = await setup(t);
  const created = await publish(call, 'writer', book());
  const url = `/api/books/${created.id}/links`;
  assert.equal((await call('reader', 'PATCH', url, { publisherUid: 'pub' })).status, 404);
  assert.equal((await call('writer', 'PATCH', url, {})).status, 400);
  assert.equal((await call('writer', 'PATCH', url, { publisherUid: 'artist' })).status, 400);
  const linked = await call('writer', 'PATCH', url, { publisherUid: 'pub', coverArtistUid: 'artist' });
  assert.equal(linked.json.publisherUid, 'pub');
  assert.equal((await call('reader', 'GET', '/api/profiles/pub')).json.linkedBooks.length, 1);
  await call('writer', 'PATCH', url, { publisherUid: null });
  assert.equal((await call('reader', 'GET', '/api/profiles/pub')).json.linkedBooks.length, 0);
  assert.equal((await call('reader', 'GET', '/api/profiles/artist')).json.linkedBooks.length, 1);
});

test('deleting a linked book removes it from the publisher profile', async (t) => {
  const { call } = await setup(t);
  const created = await publish(call, 'writer', book({ publisherUid: 'pub' }));
  await call('writer', 'DELETE', `/api/books/${created.id}`);
  const pub = (await call('reader', 'GET', '/api/profiles/pub')).json;
  assert.deepEqual([pub.linkedBooks, pub.workedWith], [[], []]);
});

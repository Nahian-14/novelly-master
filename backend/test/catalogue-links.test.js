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
    publisherBooks: new MemoryCollection(),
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


async function publishBook(call, as, payload) {
  const created = await call(as, 'POST', '/api/books', { title: 'Writer Book', ...payload });
  assert.equal(created.status, 201, JSON.stringify(created.json));
  await call(as, 'PATCH', `/api/books/${created.json.id}/publish`);
  return created.json;
}

async function publishCatalogue(call, as, payload) {
  const created = await call(as, 'POST', '/api/publisher-books', { title: 'Press Book', ...payload });
  assert.equal(created.status, 201, JSON.stringify(created.json));
  await call(as, 'PATCH', `/api/publisher-books/${created.json.id}/publish`);
  return created.json;
}

test('a publisher book naming a registered writer shows on that writer, with details', async (t) => {
  const { call } = await setup(t);
  const made = await call('pub', 'POST', '/api/publisher-books', {
    title: 'Press Book',
    author: 'whatever',
    authorUid: 'writer',
    description: 'A tale.',
    genre: 'Fantasy',
    pageCount: '320',
  });
  assert.equal(made.json.authorUid, 'writer');
  assert.equal(made.json.author, 'Wendy Writer');

  // still a draft: nothing public yet
  let writer = (await call('reader', 'GET', '/api/profiles/writer')).json;
  assert.deepEqual(writer.books, []);
  assert.deepEqual(writer.workedWith, []);

  await call('pub', 'PATCH', `/api/publisher-books/${made.json.id}/publish`);
  writer = (await call('reader', 'GET', '/api/profiles/writer')).json;
  assert.equal(writer.books.length, 1);
  const entry = writer.books[0];
  assert.equal(entry.source, 'publisher');
  assert.equal(entry.title, 'Press Book');
  assert.equal(entry.pageCount, 320);
  assert.equal(entry.genre, 'Fantasy');
  assert.equal(entry.publication, 'Pat Press');
  assert.equal(entry.creatorUid, 'writer');
  assert.equal(writer.publishedBookCount, 1);
  assert.deepEqual(writer.workedWith.map((w) => w.uid), ['pub']);

  const publisher = (await call('reader', 'GET', '/api/profiles/pub')).json;
  assert.deepEqual(publisher.workedWith.map((w) => w.uid), ['writer']);
});

test('an exact author name that matches one registered writer links automatically', async (t) => {
  const { call } = await setup(t);
  const made = await publishCatalogue(call, 'pub', { author: 'wendy writer' });
  assert.equal(made.authorUid, 'writer');
  const typed = await publishCatalogue(call, 'pub', { author: 'Someone Unregistered' });
  assert.equal(typed.authorUid, null);
  const writer = (await call('reader', 'GET', '/api/profiles/writer')).json;
  assert.deepEqual(writer.books.map((b) => b.id), [made.id]);
});

test('an author link must be a registered writer', async (t) => {
  const { call } = await setup(t);
  for (const authorUid of ['artist', 'pub', 'ghost', 7]) {
    const result = await call('pub', 'POST', '/api/publisher-books', { title: 'X', authorUid });
    assert.equal(result.status, 400, String(authorUid));
  }
});

test('editing a publisher book can change or clear the author link', async (t) => {
  const { call } = await setup(t);
  const made = await publishCatalogue(call, 'pub', { authorUid: 'writer' });
  const edited = await call('pub', 'PUT', `/api/publisher-books/${made.id}`, {
    title: 'Press Book',
    author: 'Free text author',
    authorUid: '',
  });
  assert.equal(edited.json.authorUid, null);
  assert.deepEqual((await call('reader', 'GET', '/api/profiles/writer')).json.books, []);
});

test('a writer book naming a registered publisher appears in that publisher account', async (t) => {
  const { call } = await setup(t);
  const typed = await publishBook(call, 'writer', { publication: 'pat press' });
  assert.equal(typed.publisherUid, 'pub');
  assert.equal(typed.publication, 'Pat Press');

  const picked = await publishBook(call, 'writer', { title: 'Picked', publisherUid: 'pub' });
  const mine = (await call('pub', 'GET', '/api/publisher-books/mine')).json;
  assert.deepEqual(
    mine.map((b) => [b.id, b.source, b.author, b.status]).sort(),
    [
      [picked.id, 'writer', 'Wendy Writer', 'published'],
      [typed.id, 'writer', 'Wendy Writer', 'published'],
    ].sort(),
  );
  const writer = (await call('reader', 'GET', '/api/profiles/writer')).json;
  assert.deepEqual(writer.workedWith.map((w) => w.uid), ['pub']);
});

test('old books that only typed a registered publisher name still link when viewed', async (t) => {
  const { c, call } = await setup(t);
  c.books.documents.set('old', {
    _id: 'old',
    authorUid: 'writer',
    authorName: 'Wendy Writer',
    title: 'Old',
    publication: 'Pat Press',
    status: 'published',
    createdAt: new Date(),
  });
  const writer = (await call('reader', 'GET', '/api/profiles/writer')).json;
  assert.deepEqual(writer.workedWith.map((w) => w.uid), ['pub']);
  const publisher = (await call('reader', 'GET', '/api/profiles/pub')).json;
  assert.deepEqual(publisher.linkedBooks.map((b) => [b.id, b.linkedAs]), [['old', 'publisher']]);
  assert.deepEqual(
    (await call('pub', 'GET', '/api/publisher-books/mine')).json.map((b) => b.id),
    ['old'],
  );
});

test('an ambiguous name is never linked automatically', async (t) => {
  const { c, call } = await setup(t);
  c.profiles.documents.set('pub2', { _id: 'pub2', uid: 'pub2', name: 'PAT PRESS', role: 'Publisher' });
  const made = await publishBook(call, 'writer', { publication: 'Pat Press' });
  assert.equal(made.publisherUid, undefined);
});

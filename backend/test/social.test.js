import assert from 'node:assert/strict';
import { once } from 'node:events';
import { test } from 'node:test';

import { createApp } from '../src/app.js';
import { averageRating } from '../src/social.js';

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
    reviews: new MemoryCollection(),
    follows: new MemoryCollection(),
  };
  const people = {
    writer: { uid: 'writer', name: 'Wendy Writer', role: 'Writer' },
    reader: { uid: 'reader', name: 'Rita Reader', role: 'Writer' },
    reader2: { uid: 'reader2', name: 'Ravi Reader', role: 'Writer' },
    pub: { uid: 'pub', name: 'Pat Publisher', role: 'Publisher' },
    artist: { uid: 'artist', name: 'Ada Artist', role: 'Cover Artist' },
  };
  for (const p of Object.values(people)) {
    c.profiles.documents.set(p.uid, { _id: p.uid, email: `${p.uid}@x.com`, ...p });
  }
  c.books.documents.set('b1', {
    _id: 'b1', authorUid: 'writer', title: 'Live', status: 'published',
    createdAt: new Date('2026-01-02'), publishedAt: new Date('2026-01-03'),
  });
  c.books.documents.set('b2', {
    _id: 'b2', authorUid: 'writer', title: 'Older', status: 'published',
    createdAt: new Date('2026-01-01'), publishedAt: new Date('2026-01-01'),
  });
  c.books.documents.set('draft', {
    _id: 'draft', authorUid: 'writer', title: 'Secret', status: 'draft',
    createdAt: new Date('2026-01-04'),
  });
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

test('averageRating rounds to one decimal', () => {
  assert.equal(averageRating(0, 0), 0);
  assert.equal(averageRating(14, 3), 4.7);
  assert.equal(averageRating(5, 1), 5);
});

test('review and follow routes need authentication', async (t) => {
  const { call } = await setup(t);
  assert.equal((await call(null, 'GET', '/api/reviews/book/b1')).status, 401);
  assert.equal((await call(null, 'PUT', '/api/follows/writer')).status, 401);
  assert.equal((await call(null, 'GET', '/api/feed')).status, 401);
});

test('reviewing a book updates its average and the author profile list', async (t) => {
  const { call } = await setup(t);
  const put = await call('reader', 'PUT', '/api/reviews/book/b1', { rating: 4, body: '  Great  ' });
  assert.equal(put.status, 200);
  assert.deepEqual([put.json.average, put.json.count], [4, 1]);
  assert.equal(put.json.review.body, 'Great');
  await call('reader2', 'PUT', '/api/reviews/book/b1', { rating: 5 });
  const list = await call('reader', 'GET', '/api/reviews/book/b1');
  assert.equal(list.json.average, 4.5);
  assert.equal(list.json.count, 2);
  assert.equal(list.json.canReview, true);
  assert.equal(list.json.mine.rating, 4);
  assert.equal(list.json.items[0].reviewerName.startsWith('R'), true);
  const profile = await call('reader', 'GET', '/api/profiles/writer');
  const book = profile.json.books.find((b) => b.id === 'b1');
  assert.deepEqual([book.rating, book.reviewCount], [4.5, 2]);
});

test('editing a review does not create a duplicate', async (t) => {
  const { call, c } = await setup(t);
  await call('reader', 'PUT', '/api/reviews/book/b1', { rating: 2 });
  const edit = await call('reader', 'PUT', '/api/reviews/book/b1', { rating: 5, body: 'Better' });
  assert.deepEqual([edit.json.average, edit.json.count], [5, 1]);
  assert.equal(c.reviews.documents.size, 1);
});

test('you cannot review your own work', async (t) => {
  const { call } = await setup(t);
  assert.equal((await call('writer', 'PUT', '/api/reviews/book/b1', { rating: 5 })).status, 403);
  assert.equal((await call('pub', 'PUT', '/api/reviews/publisher/pub', { rating: 5 })).status, 403);
  const own = await call('writer', 'GET', '/api/reviews/book/b1');
  assert.equal(own.json.canReview, false);
});

test('ratings must be whole numbers from 1 to 5 and text must be a string', async (t) => {
  const { call } = await setup(t);
  for (const rating of [0, 6, 4.5, '5', null, undefined, -1]) {
    const r = await call('reader', 'PUT', '/api/reviews/book/b1', { rating });
    assert.equal(r.status, 400, `rating ${String(rating)}`);
  }
  assert.equal((await call('reader', 'PUT', '/api/reviews/book/b1', { rating: 3, body: 5 })).status, 400);
});

test('review text is trimmed and capped', async (t) => {
  const { call } = await setup(t);
  const r = await call('reader', 'PUT', '/api/reviews/book/b1', { rating: 3, body: 'x'.repeat(3000) });
  assert.equal(r.json.review.body.length, 2000);
});

test('drafts, unknown targets and bad target types are not reviewable', async (t) => {
  const { call } = await setup(t);
  assert.equal((await call('reader', 'PUT', '/api/reviews/book/draft', { rating: 3 })).status, 404);
  assert.equal((await call('reader', 'PUT', '/api/reviews/book/nope', { rating: 3 })).status, 404);
  assert.equal((await call('reader', 'PUT', '/api/reviews/movie/b1', { rating: 3 })).status, 404);
  assert.equal((await call('reader', 'GET', '/api/reviews/book/draft')).status, 404);
});

test('publishers and cover artists can be reviewed, with role checks', async (t) => {
  const { call } = await setup(t);
  assert.equal((await call('reader', 'PUT', '/api/reviews/publisher/pub', { rating: 4 })).status, 200);
  assert.equal((await call('reader', 'PUT', '/api/reviews/cover-artist/artist', { rating: 5 })).status, 200);
  assert.equal((await call('reader', 'PUT', '/api/reviews/publisher/artist', { rating: 4 })).status, 404);
  assert.equal((await call('reader', 'PUT', '/api/reviews/cover-artist/pub', { rating: 4 })).status, 404);
  const dir = await call('reader', 'GET', '/api/profiles?role=Publisher');
  const pub = dir.json.find((p) => p.uid === 'pub');
  assert.deepEqual([pub.ratingAverage, pub.ratingCount], [4, 1]);
});

test('reviews sort by recent or top', async (t) => {
  const { call, c } = await setup(t);
  await call('reader', 'PUT', '/api/reviews/book/b1', { rating: 2 });
  await call('reader2', 'PUT', '/api/reviews/book/b1', { rating: 5 });
  c.reviews.documents.get('book:b1:reader').createdAt = '2026-01-01T00:00:00.000Z';
  c.reviews.documents.get('book:b1:reader2').createdAt = '2026-02-01T00:00:00.000Z';
  const recent = await call('writer', 'GET', '/api/reviews/book/b1?sort=recent');
  assert.deepEqual(recent.json.items.map((i) => i.reviewerUid), ['reader2', 'reader']);
  const top = await call('writer', 'GET', '/api/reviews/book/b1?sort=top');
  assert.deepEqual(top.json.items.map((i) => i.rating), [5, 2]);
});

test('deleting your review updates stats; only your own can be deleted', async (t) => {
  const { call } = await setup(t);
  await call('reader', 'PUT', '/api/reviews/book/b1', { rating: 2 });
  await call('reader2', 'PUT', '/api/reviews/book/b1', { rating: 4 });
  assert.equal((await call('writer', 'DELETE', '/api/reviews/book/b1')).status, 404);
  const del = await call('reader', 'DELETE', '/api/reviews/book/b1');
  assert.deepEqual([del.json.average, del.json.count], [4, 1]);
});

test('deleting a book removes its reviews', async (t) => {
  const { call, c } = await setup(t);
  await call('reader', 'PUT', '/api/reviews/book/b1', { rating: 3 });
  assert.equal((await call('writer', 'DELETE', '/api/books/b1')).status, 204);
  assert.equal(c.reviews.documents.size, 0);
});

test('following is idempotent and keeps counts right', async (t) => {
  const { call } = await setup(t);
  await call('reader', 'PUT', '/api/follows/writer');
  const again = await call('reader', 'PUT', '/api/follows/writer');
  assert.deepEqual(again.json, { following: true, followerCount: 1 });
  await call('reader2', 'PUT', '/api/follows/writer');
  const profile = await call('reader', 'GET', '/api/profiles/writer');
  assert.equal(profile.json.followerCount, 2);
  assert.equal(profile.json.isFollowing, true);
  const me = await call('reader', 'GET', '/api/profiles/reader');
  assert.equal(me.json.followingCount, 1);
  assert.equal((await call('writer', 'GET', '/api/profiles/writer')).json.isFollowing, false);
});

test('no self-follow, unknown profile 404, and all profile types are followable', async (t) => {
  const { call } = await setup(t);
  assert.equal((await call('reader', 'PUT', '/api/follows/reader')).status, 400);
  assert.equal((await call('reader', 'PUT', '/api/follows/ghost')).status, 404);
  for (const uid of ['writer', 'pub', 'artist']) {
    assert.equal((await call('reader', 'PUT', `/api/follows/${uid}`)).status, 200);
  }
});

test('unfollow removes the follow and updates counts', async (t) => {
  const { call } = await setup(t);
  await call('reader', 'PUT', '/api/follows/writer');
  const r = await call('reader', 'DELETE', '/api/follows/writer');
  assert.deepEqual(r.json, { following: false, followerCount: 0 });
  assert.equal((await call('reader', 'GET', '/api/profiles/writer')).json.isFollowing, false);
});

test('follower and following lists expose no private data', async (t) => {
  const { call } = await setup(t);
  await call('reader', 'PUT', '/api/follows/writer');
  await call('reader2', 'PUT', '/api/follows/writer');
  await call('reader2', 'PUT', '/api/follows/reader');
  const followers = await call('reader2', 'GET', '/api/profiles/writer/followers');
  assert.equal(followers.json.length, 2);
  assert.equal(followers.json.find((f) => f.uid === 'reader').isFollowing, true);
  assert.equal(JSON.stringify(followers.json).includes('@x.com'), false);
  const following = await call('reader', 'GET', '/api/profiles/reader2/following');
  assert.deepEqual(following.json.map((f) => f.uid).sort(), ['reader', 'writer']);
});

test('the following feed shows only published books from followed authors, newest first', async (t) => {
  const { call, c } = await setup(t);
  assert.deepEqual((await call('reader', 'GET', '/api/feed')).json, []);
  c.books.documents.set('other', {
    _id: 'other', authorUid: 'reader2', title: 'Not followed', status: 'published',
    createdAt: new Date('2026-01-05'), publishedAt: new Date('2026-01-05'),
  });
  await call('reader', 'PUT', '/api/follows/writer');
  const feed = await call('reader', 'GET', '/api/feed');
  assert.deepEqual(feed.json.map((b) => b.id), ['b1', 'b2']);
  await call('reader', 'DELETE', '/api/follows/writer');
  assert.deepEqual((await call('reader', 'GET', '/api/feed')).json, []);
});

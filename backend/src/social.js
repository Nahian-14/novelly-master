export const MAX_REVIEW_LENGTH = 2000;

const PUBLISHER_ROLES = ['Publisher', 'Writer and Publisher'];

export function averageRating(sum, count) {
  return count > 0 ? Math.round((sum / count) * 10) / 10 : 0;
}

function profileImageUrl(profile) {
  return profile.profileImageData ? `/public/media/profiles/${profile._id}` : null;
}

function listLimit(value, fallback = 50, max = 100) {
  const number = Number.parseInt(value, 10);
  return Number.isInteger(number) && number > 0 ? Math.min(number, max) : fallback;
}

/**
 * Reviews, follows and the following feed. Counters stored on profiles/books
 * are always recomputed from the source collections, so they self-heal.
 */
export function registerSocialRoutes(app, { profiles, books, reviews, follows, serializeBook }) {
  const targetTypes = new Set(['book', 'publisher', 'cover-artist']);

  // Resolves a review target to { collection, document } or an error response.
  async function resolveTarget(targetType, targetId) {
    if (!targetTypes.has(targetType) || typeof targetId !== 'string' || !targetId) {
      return { status: 404, error: 'Review target not found.' };
    }
    if (targetType === 'book') {
      const book = await books.findOne({ _id: targetId });
      if (!book || (book.status !== undefined && book.status !== 'published')) {
        return { status: 404, error: 'Book not found.' };
      }
      return {
        collection: books,
        document: book,
        ownerUid: book.authorUid ?? book.ownerUid ?? null,
      };
    }
    const profile = await profiles.findOne({ _id: targetId });
    const roles = targetType === 'publisher' ? PUBLISHER_ROLES : ['Cover Artist'];
    if (!profile || !roles.includes(profile.role)) {
      return { status: 404, error: 'Profile not found.' };
    }
    return { collection: profiles, document: profile, ownerUid: profile._id };
  }

  async function recomputeRating(targetType, targetId, collection) {
    const all = await reviews.find({ targetType, targetId }).toArray();
    const sum = all.reduce((total, review) => total + review.rating, 0);
    const average = averageRating(sum, all.length);
    await collection.updateOne(
      { _id: targetId },
      { $set: { ratingAverage: average, ratingCount: all.length } },
    );
    return { average, count: all.length };
  }

  async function recomputeFollows(uid) {
    const followerCount = await follows.countDocuments({ followeeUid: uid });
    const followingCount = await follows.countDocuments({ followerUid: uid });
    await profiles.updateOne({ _id: uid }, { $set: { followerCount, followingCount } });
    return { followerCount, followingCount };
  }

  function reviewJson(review, reviewer) {
    return {
      id: review._id,
      reviewerUid: review.reviewerUid,
      reviewerName: reviewer?.name ?? review.reviewerName ?? 'Reader',
      reviewerImageUrl: reviewer ? profileImageUrl(reviewer) : null,
      rating: review.rating,
      body: review.body ?? '',
      createdAt: review.createdAt,
      updatedAt: review.updatedAt,
    };
  }

  app.get('/api/reviews/:targetType/:targetId', async (request, response) => {
    const { targetType, targetId } = request.params;
    const target = await resolveTarget(targetType, targetId);
    if (target.error) return response.status(target.status).json({ error: target.error });

    const sort = request.query.sort === 'top'
      ? { rating: -1, createdAt: -1 }
      : { createdAt: -1 };
    const found = await reviews
      .find({ targetType, targetId })
      .sort(sort)
      .limit(listLimit(request.query.limit))
      .toArray();
    const reviewerIds = [...new Set(found.map((review) => review.reviewerUid))];
    const reviewers = reviewerIds.length
      ? await profiles.find({ _id: { $in: reviewerIds } }).toArray()
      : [];
    const byId = new Map(reviewers.map((profile) => [profile._id, profile]));
    const items = found.map((review) => reviewJson(review, byId.get(review.reviewerUid)));
    const mineDoc = await reviews.findOne({
      _id: `${targetType}:${targetId}:${request.auth.uid}`,
    });
    const viewer = await profiles.findOne({ _id: request.auth.uid });
    return response.json({
      targetType,
      targetId,
      average: target.document.ratingAverage ?? 0,
      count: target.document.ratingCount ?? 0,
      canReview: Boolean(viewer) && target.ownerUid !== request.auth.uid,
      items,
      mine: mineDoc ? reviewJson(mineDoc, viewer) : null,
    });
  });

  app.put('/api/reviews/:targetType/:targetId', async (request, response) => {
    const { targetType, targetId } = request.params;
    const rating = request.body?.rating;
    const rawBody = request.body?.body;
    if (!Number.isInteger(rating) || rating < 1 || rating > 5) {
      return response.status(400).json({ error: 'Rating must be a whole number from 1 to 5.' });
    }
    if (rawBody !== undefined && rawBody !== null && typeof rawBody !== 'string') {
      return response.status(400).json({ error: 'Review text must be a string.' });
    }
    const body = (rawBody ?? '').trim().slice(0, MAX_REVIEW_LENGTH);

    const target = await resolveTarget(targetType, targetId);
    if (target.error) return response.status(target.status).json({ error: target.error });
    const reviewer = await profiles.findOne({ _id: request.auth.uid });
    if (!reviewer) {
      return response.status(403).json({ error: 'Create your profile before writing reviews.' });
    }
    if (target.ownerUid === request.auth.uid) {
      return response.status(403).json({ error: 'You cannot review your own work.' });
    }

    const id = `${targetType}:${targetId}:${request.auth.uid}`;
    const now = new Date().toISOString();
    await reviews.updateOne(
      { _id: id },
      {
        $set: { rating, body, updatedAt: now },
        $setOnInsert: {
          targetType,
          targetId,
          reviewerUid: request.auth.uid,
          createdAt: now,
        },
      },
      { upsert: true },
    );
    const { average, count } = await recomputeRating(targetType, targetId, target.collection);
    const saved = await reviews.findOne({ _id: id });
    return response.json({ review: reviewJson(saved, reviewer), average, count });
  });

  app.delete('/api/reviews/:targetType/:targetId', async (request, response) => {
    const { targetType, targetId } = request.params;
    const target = await resolveTarget(targetType, targetId);
    if (target.error) return response.status(target.status).json({ error: target.error });
    const result = await reviews.deleteOne({
      _id: `${targetType}:${targetId}:${request.auth.uid}`,
    });
    if (result.deletedCount !== 1) {
      return response.status(404).json({ error: 'You have not reviewed this yet.' });
    }
    const { average, count } = await recomputeRating(targetType, targetId, target.collection);
    return response.json({ average, count });
  });

  app.put('/api/follows/:uid', async (request, response) => {
    const uid = request.params.uid;
    if (uid === request.auth.uid) {
      return response.status(400).json({ error: 'You cannot follow yourself.' });
    }
    const follower = await profiles.findOne({ _id: request.auth.uid });
    if (!follower) {
      return response.status(403).json({ error: 'Create your profile before following people.' });
    }
    const followee = await profiles.findOne({ _id: uid });
    if (!followee) return response.status(404).json({ error: 'Profile not found.' });

    await follows.updateOne(
      { _id: `${request.auth.uid}:${uid}` },
      {
        $setOnInsert: {
          followerUid: request.auth.uid,
          followeeUid: uid,
          createdAt: new Date().toISOString(),
        },
      },
      { upsert: true },
    );
    const { followerCount } = await recomputeFollows(uid);
    await recomputeFollows(request.auth.uid);
    return response.json({ following: true, followerCount });
  });

  app.delete('/api/follows/:uid', async (request, response) => {
    const uid = request.params.uid;
    await follows.deleteOne({ _id: `${request.auth.uid}:${uid}` });
    const target = await profiles.findOne({ _id: uid });
    const followerCount = target
      ? (await recomputeFollows(uid)).followerCount
      : await follows.countDocuments({ followeeUid: uid });
    await recomputeFollows(request.auth.uid);
    return response.json({ following: false, followerCount });
  });

  // Which of `uids` does the signed-in user follow?
  async function followedAmong(viewerUid, uids) {
    if (!uids.length) return new Set();
    const rows = await follows
      .find({ followerUid: viewerUid, followeeUid: { $in: uids } })
      .toArray();
    return new Set(rows.map((row) => row.followeeUid));
  }

  async function personList(request, response, side) {
    const uid = request.params.uid;
    const other = side === 'followers' ? 'followerUid' : 'followeeUid';
    const own = side === 'followers' ? 'followeeUid' : 'followerUid';
    const rows = await follows
      .find({ [own]: uid })
      .sort({ createdAt: -1 })
      .limit(listLimit(request.query.limit))
      .toArray();
    const ids = rows.map((row) => row[other]);
    const people = ids.length ? await profiles.find({ _id: { $in: ids } }).toArray() : [];
    const byId = new Map(people.map((profile) => [profile._id, profile]));
    const mine = await followedAmong(request.auth.uid, ids);
    return response.json(
      rows
        .filter((row) => byId.has(row[other]))
        .map((row) => {
          const profile = byId.get(row[other]);
          return {
            uid: profile._id,
            name: profile.name,
            role: profile.role,
            profileImageUrl: profileImageUrl(profile),
            followedAt: row.createdAt,
            isFollowing: mine.has(profile._id),
          };
        }),
    );
  }

  app.get('/api/profiles/:uid/followers', (request, response) =>
    personList(request, response, 'followers'));
  app.get('/api/profiles/:uid/following', (request, response) =>
    personList(request, response, 'following'));

  app.get('/api/feed', async (request, response) => {
    const rows = await follows.find({ followerUid: request.auth.uid }).toArray();
    const authors = rows.map((row) => row.followeeUid);
    if (!authors.length) return response.json([]);
    const found = await books
      .find({
        $or: [
          { authorUid: { $in: authors }, status: 'published' },
          { authorUid: { $in: authors }, status: { $exists: false } },
        ],
      })
      .sort({ publishedAt: -1, createdAt: -1 })
      .limit(50)
      .toArray();
    return response.json(found.map(serializeBook));
  });

  return { followedAmong };
}

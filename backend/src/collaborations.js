const PUBLISHER_ROLES = ['Publisher', 'Writer and Publisher'];

const PUBLISHED = { $or: [{ status: 'published' }, { status: { $exists: false } }] };

function imageUrl(profile) {
  return profile?.profileImageData ? `/public/media/profiles/${profile._id}` : null;
}

/**
 * Derives who a profile has worked with, and which books are linked to it,
 * from data that already exists, so nothing has to be entered twice:
 *  - published books name a publisher (publisherUid) and cover artist (coverArtistUid)
 *  - completed commissions connect an artist and a client
 */
export function createCollaborations({ profiles, books, commissions, serializeBook }) {
  async function validateLinks({ publisherUid, coverArtistUid }) {
    const result = {};
    if (publisherUid !== undefined && publisherUid !== null && publisherUid !== '') {
      if (typeof publisherUid !== 'string') return { error: 'Invalid publisher.' };
      const publisher = await profiles.findOne({ _id: publisherUid });
      if (!publisher || !PUBLISHER_ROLES.includes(publisher.role)) {
        return { error: 'That publisher is not registered.' };
      }
      result.publisherUid = publisher._id;
      result.publication = publisher.name;
    } else if (publisherUid !== undefined) {
      result.publisherUid = null;
    }
    if (coverArtistUid !== undefined && coverArtistUid !== null && coverArtistUid !== '') {
      if (typeof coverArtistUid !== 'string') return { error: 'Invalid cover artist.' };
      const artist = await profiles.findOne({ _id: coverArtistUid });
      if (!artist || artist.role !== 'Cover Artist') {
        return { error: 'That cover artist is not registered.' };
      }
      result.coverArtistUid = artist._id;
      result.coverArtistName = artist.name;
    } else if (coverArtistUid !== undefined) {
      result.coverArtistUid = null;
      result.coverArtistName = '';
    }
    return { fields: result };
  }

  async function linksFor(uid) {
    const counts = new Map();
    const add = (other, amount = 1) => {
      if (other && other !== uid) counts.set(other, (counts.get(other) ?? 0) + amount);
    };

    const own = await books.find({ authorUid: uid, ...PUBLISHED }).limit(500).toArray();
    for (const book of own) {
      add(book.publisherUid);
      add(book.coverArtistUid);
    }
    const asPublisher = await books
      .find({ publisherUid: uid, ...PUBLISHED })
      .sort({ publishedAt: -1, createdAt: -1 })
      .limit(100)
      .toArray();
    for (const book of asPublisher) add(book.authorUid);
    const asArtist = await books
      .find({ coverArtistUid: uid, ...PUBLISHED })
      .sort({ publishedAt: -1, createdAt: -1 })
      .limit(100)
      .toArray();
    for (const book of asArtist) add(book.authorUid);

    if (commissions) {
      const received = await commissions
        .find({ artistUid: uid, status: 'fulfilled' })
        .limit(500)
        .toArray();
      for (const item of received) add(item.clientUid);
      const sent = await commissions
        .find({ clientUid: uid, status: 'fulfilled' })
        .limit(500)
        .toArray();
      for (const item of sent) add(item.artistUid);
    }

    const ids = [...counts.keys()];
    const people = ids.length ? await profiles.find({ _id: { $in: ids } }).toArray() : [];
    const workedWith = people
      .map((person) => ({
        uid: person._id,
        name: person.name,
        role: person.role,
        profileImageUrl: imageUrl(person),
        projects: counts.get(person._id),
      }))
      .sort((a, b) => b.projects - a.projects || String(a.name).localeCompare(String(b.name)));

    const seen = new Set();
    const linkedBooks = [...asPublisher, ...asArtist]
      .filter((book) => !seen.has(book._id) && seen.add(book._id))
      .map((book) => ({
        ...serializeBook(book),
        linkedAs: book.publisherUid === uid ? 'publisher' : 'cover-artist',
      }));
    return { workedWith, linkedBooks };
  }

  return { validateLinks, linksFor };
}

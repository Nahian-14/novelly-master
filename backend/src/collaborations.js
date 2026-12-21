const PUBLISHER_ROLES = ['Publisher', 'Writer and Publisher'];
const WRITER_ROLES = ['Writer', 'Writer and Publisher'];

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
export function createCollaborations({
  profiles,
  books,
  commissions,
  publisherBooks,
  serializeBook,
}) {
  const lower = (value) => String(value ?? '').trim().toLowerCase();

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


  /** Registered profiles of the given roles whose name is exactly `name` (any case). */
  async function profilesNamed(name, roles) {
    const wanted = lower(name);
    if (!wanted) return [];
    const found = await profiles.find({ role: { $in: roles } }).limit(1000).toArray();
    return found.filter((person) => lower(person.name) === wanted);
  }

  /** The one registered publisher called `name`, or null when none/ambiguous. */
  async function publisherNamed(name) {
    const matches = await profilesNamed(name, PUBLISHER_ROLES);
    return matches.length === 1 ? matches[0] : null;
  }

  /**
   * Fields linking a publisher-owned book to its author. A picked registered
   * writer wins; otherwise a name that matches exactly one registered writer
   * is linked automatically. `authorUid: ''` unlinks.
   */
  async function resolveAuthor({ authorUid, author }) {
    if (typeof authorUid === 'string' && authorUid) {
      const writer = await profiles.findOne({ _id: authorUid });
      if (!writer || !WRITER_ROLES.includes(writer.role)) {
        return { error: 'That author is not a registered writer.' };
      }
      return { fields: { authorUid: writer._id, author: writer.name } };
    }
    if (authorUid !== undefined && authorUid !== null && typeof authorUid !== 'string') {
      return { error: 'Invalid author.' };
    }
    const matches = await profilesNamed(author, WRITER_ROLES);
    return { fields: { authorUid: matches.length === 1 ? matches[0]._id : null } };
  }

  /** Same idea for a writer's book that only names its publication as text. */
  async function resolvePublisherFromName(publication) {
    const publisher = await publisherNamed(publication);
    return publisher
      ? { publisherUid: publisher._id, publication: publisher.name }
      : {};
  }

  /** Published writer books that name this publisher, by link or by exact name. */
  async function writerBooksForPublisher(uid, name) {
    const linked = await books
      .find({ publisherUid: uid, ...PUBLISHED })
      .sort({ publishedAt: -1, createdAt: -1 })
      .limit(100)
      .toArray();
    const named = name
      ? (await books.find({ publication: name, ...PUBLISHED }).limit(100).toArray()).filter(
          (book) => !book.publisherUid && book.authorUid !== uid,
        )
      : [];
    const seen = new Set();
    return [...linked, ...named].filter((book) => !seen.has(book._id) && seen.add(book._id));
  }

  /** Published publisher-catalogue books that credit this writer as author. */
  async function publisherBooksByAuthor(uid) {
    if (!publisherBooks) return [];
    return publisherBooks
      .find({ authorUid: uid, status: 'published' })
      .sort({ publishedAt: -1, createdAt: -1 })
      .limit(100)
      .toArray();
  }

  async function linksFor(uid) {
    const counts = new Map();
    const add = (other, amount = 1) => {
      if (other && other !== uid) counts.set(other, (counts.get(other) ?? 0) + amount);
    };

    const profile = await profiles.findOne({ _id: uid });
    const own = await books.find({ authorUid: uid, ...PUBLISHED }).limit(500).toArray();
    const nameCache = new Map();
    for (const book of own) {
      let publisherUid = book.publisherUid;
      if (!publisherUid && book.publication) {
        const key = lower(book.publication);
        if (!nameCache.has(key)) nameCache.set(key, await publisherNamed(book.publication));
        publisherUid = nameCache.get(key)?._id;
      }
      add(publisherUid);
      add(book.coverArtistUid);
    }
    const asPublisher = await writerBooksForPublisher(uid, profile?.name);
    for (const book of asPublisher) add(book.authorUid);
    const asArtist = await books
      .find({ coverArtistUid: uid, ...PUBLISHED })
      .sort({ publishedAt: -1, createdAt: -1 })
      .limit(100)
      .toArray();
    for (const book of asArtist) add(book.authorUid);

    if (publisherBooks) {
      for (const book of await publisherBooksByAuthor(uid)) add(book.ownerUid);
      const catalogue = await publisherBooks
        .find({ ownerUid: uid, status: 'published' })
        .limit(200)
        .toArray();
      for (const book of catalogue) add(book.authorUid);
    }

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
        linkedAs: asPublisher.includes(book) ? 'publisher' : 'cover-artist',
      }));
    return { workedWith, linkedBooks };
  }

  return {
    validateLinks,
    linksFor,
    resolveAuthor,
    resolvePublisherFromName,
    writerBooksForPublisher,
    publisherBooksByAuthor,
  };
}

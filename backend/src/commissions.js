import { randomUUID } from 'node:crypto';

const FORMAT_EXTRA = {
  'E-book Standard (Digital Only)': 0,
  'E-book & Print Jacket': 1000,
  'Hardcover Collector Edition': 1800,
};
const SPEED_EXTRA = { 'Standard (5 Days)': 0, 'Express Rush (48 Hours)': 1200 };

export const COMMISSION_STATUSES = ['requested', 'accepted', 'declined', 'fulfilled', 'cancelled'];

/** Same formula the app shows in the request form; the server is the authority. */
export function commissionPrice({ isCustomArt, format, deliverySpeed }) {
  if (!(format in FORMAT_EXTRA) || !(deliverySpeed in SPEED_EXTRA)) return null;
  return (isCustomArt ? 5000 : 1500) + FORMAT_EXTRA[format] + SPEED_EXTRA[deliverySpeed];
}

function text(value, max) {
  return typeof value === 'string' ? value.trim().slice(0, max) : '';
}

function imageUrl(profile) {
  return profile?.profileImageData ? `/public/media/profiles/${profile._id}` : null;
}

export function summarize(items) {
  const summary = {
    requested: 0, accepted: 0, declined: 0, fulfilled: 0, cancelled: 0,
    earned: 0, unpaid: 0,
  };
  for (const item of items) {
    summary[item.status] += 1;
    if (item.status === 'fulfilled') {
      if (item.paid) summary.earned += item.price;
      else summary.unpaid += item.price;
    }
  }
  return summary;
}

export function registerCommissionRoutes(app, { profiles, commissions }) {
  async function view(items) {
    const ids = [...new Set(items.flatMap((item) => [item.artistUid, item.clientUid]))];
    const people = ids.length ? await profiles.find({ _id: { $in: ids } }).toArray() : [];
    const byId = new Map(people.map((profile) => [profile._id, profile]));
    return items.map((item) => ({
      id: item._id,
      artistUid: item.artistUid,
      artistName: byId.get(item.artistUid)?.name ?? item.artistName ?? 'Cover artist',
      clientUid: item.clientUid,
      clientName: byId.get(item.clientUid)?.name ?? item.clientName ?? 'Client',
      clientRole: byId.get(item.clientUid)?.role ?? item.clientRole ?? '',
      clientImageUrl: imageUrl(byId.get(item.clientUid)),
      title: item.title,
      concept: item.concept,
      format: item.format,
      deliverySpeed: item.deliverySpeed,
      isCustomArt: item.isCustomArt,
      price: item.price,
      status: item.status,
      paid: item.paid,
      createdAt: item.createdAt,
      updatedAt: item.updatedAt,
      fulfilledAt: item.fulfilledAt ?? null,
    }));
  }

  app.post('/api/commissions', async (request, response) => {
    const body = request.body ?? {};
    const artistUid = text(body.artistUid, 128);
    const title = text(body.title, 120);
    if (!artistUid || !title) {
      return response.status(400).json({ error: 'Artist and book title are required.' });
    }
    if (artistUid === request.auth.uid) {
      return response.status(400).json({ error: 'You cannot commission yourself.' });
    }
    const price = commissionPrice({
      isCustomArt: body.isCustomArt !== false,
      format: body.format,
      deliverySpeed: body.deliverySpeed,
    });
    if (price === null) {
      return response.status(400).json({ error: 'Unknown format or delivery option.' });
    }
    const client = await profiles.findOne({ _id: request.auth.uid });
    if (!client) {
      return response.status(403).json({ error: 'Create your profile before commissioning art.' });
    }
    const artist = await profiles.findOne({ _id: artistUid });
    if (!artist || artist.role !== 'Cover Artist') {
      return response.status(404).json({ error: 'Cover artist not found.' });
    }
    const now = new Date().toISOString();
    const doc = {
      _id: randomUUID(),
      artistUid,
      artistName: artist.name,
      clientUid: request.auth.uid,
      clientName: client.name,
      clientRole: client.role,
      title,
      concept: text(body.concept, 2000),
      format: body.format,
      deliverySpeed: body.deliverySpeed,
      isCustomArt: body.isCustomArt !== false,
      price,
      status: 'requested',
      paid: false,
      createdAt: now,
      updatedAt: now,
    };
    await commissions.updateOne({ _id: doc._id }, { $set: doc }, { upsert: true });
    const [created] = await view([doc]);
    return response.status(201).json(created);
  });

  // ?as=artist (requests I received, default) or ?as=client (requests I sent)
  app.get('/api/commissions/mine', async (request, response) => {
    const asClient = request.query.as === 'client';
    const items = await commissions
      .find(asClient ? { clientUid: request.auth.uid } : { artistUid: request.auth.uid })
      .sort({ createdAt: -1 })
      .limit(200)
      .toArray();
    return response.json({ items: await view(items), summary: summarize(items) });
  });

  const artistTransitions = {
    requested: ['accepted', 'declined'],
    accepted: ['fulfilled', 'declined'],
  };

  app.patch('/api/commissions/:id/status', async (request, response) => {
    const next = request.body?.status;
    if (!COMMISSION_STATUSES.includes(next)) {
      return response.status(400).json({ error: 'Unknown status.' });
    }
    const item = await commissions.findOne({ _id: request.params.id });
    if (!item || ![item.artistUid, item.clientUid].includes(request.auth.uid)) {
      return response.status(404).json({ error: 'Commission not found.' });
    }
    const isArtist = item.artistUid === request.auth.uid;
    const allowed = isArtist
      ? (artistTransitions[item.status] ?? []).includes(next)
      : item.status === 'requested' && next === 'cancelled';
    if (!allowed) {
      return response.status(409).json({
        error: `This request is ${item.status}; it cannot become ${next}.`,
      });
    }
    const now = new Date().toISOString();
    const set = { status: next, updatedAt: now };
    if (next === 'fulfilled') set.fulfilledAt = now;
    await commissions.updateOne({ _id: item._id }, { $set: set });
    const [updated] = await view([{ ...item, ...set }]);
    return response.json(updated);
  });

  app.patch('/api/commissions/:id/paid', async (request, response) => {
    if (typeof request.body?.paid !== 'boolean') {
      return response.status(400).json({ error: 'paid must be true or false.' });
    }
    const item = await commissions.findOne({ _id: request.params.id, artistUid: request.auth.uid });
    if (!item) return response.status(404).json({ error: 'Commission not found.' });
    if (!['accepted', 'fulfilled'].includes(item.status)) {
      return response.status(409).json({ error: 'Only accepted or fulfilled work can be marked paid.' });
    }
    const set = { paid: request.body.paid, updatedAt: new Date().toISOString() };
    await commissions.updateOne({ _id: item._id }, { $set: set });
    const [updated] = await view([{ ...item, ...set }]);
    return response.json(updated);
  });

  /** People and publishers an artist has completed work for, newest first. */
  async function workedWith(artistUid) {
    const done = await commissions
      .find({ artistUid, status: 'fulfilled' })
      .sort({ fulfilledAt: -1 })
      .limit(200)
      .toArray();
    const ids = [...new Set(done.map((item) => item.clientUid))];
    const people = ids.length ? await profiles.find({ _id: { $in: ids } }).toArray() : [];
    const byId = new Map(people.map((profile) => [profile._id, profile]));
    return {
      completedCount: done.length,
      clients: ids
        .filter((id) => byId.has(id))
        .map((id) => ({
          uid: id,
          name: byId.get(id).name,
          role: byId.get(id).role,
          profileImageUrl: imageUrl(byId.get(id)),
          projects: done.filter((item) => item.clientUid === id).length,
        })),
    };
  }

  return { workedWith };
}

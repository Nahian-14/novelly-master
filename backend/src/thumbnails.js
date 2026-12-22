/**
 * Smaller copies of stored images for lists and grids (`?w=600`). A phone
 * showing a 150px cover should not download a 4MB photo. Uses `sharp` when it
 * is installed and quietly serves the original otherwise.
 */
let sharpLoader;
function loadSharp() {
  sharpLoader ??= import('sharp').then((module) => module.default).catch(() => null);
  return sharpLoader;
}

const MAX_CACHED = 300;
const cache = new Map();

export function requestedWidth(value) {
  const width = Number.parseInt(value, 10);
  return Number.isInteger(width) && width >= 64 && width <= 1600 ? width : null;
}

/** @returns {Promise<{buffer: Buffer, contentType: string}|null>} null = use original */
export async function thumbnailOf(buffer, width, cacheKey) {
  const key = `${cacheKey}@${width}`;
  const hit = cache.get(key);
  if (hit) return hit;
  const sharp = await loadSharp();
  if (!sharp) return null;
  try {
    const resized = await sharp(buffer)
      .rotate()
      .resize({ width, withoutEnlargement: true })
      .webp({ quality: 80 })
      .toBuffer();
    // Never serve a "thumbnail" that is bigger than the original.
    if (resized.length >= buffer.length) return null;
    const result = { buffer: resized, contentType: 'image/webp' };
    cache.set(key, result);
    if (cache.size > MAX_CACHED) cache.delete(cache.keys().next().value);
    return result;
  } catch {
    return null;
  }
}

// Training library and usage view helpers.
import { AREAS } from '@/lib/menu';

/** A YouTube or Google Drive link as a player that can sit inside the page; null when the site does not allow it. */
export function embedUrl(url: string | null | undefined): string | null {
  if (!url) return null;
  let m = url.match(/(?:youtube\.com\/(?:watch\?(?:.*&)?v=|shorts\/|embed\/)|youtu\.be\/)([\w-]{6,})/);
  if (m) return `https://www.youtube.com/embed/${m[1]}`;
  m = url.match(/drive\.google\.com\/(?:file\/d\/|open\?id=)([\w-]+)/);
  if (m) return `https://drive.google.com/file/d/${m[1]}/preview`;
  m = url.match(/loom\.com\/share\/([\w-]+)/);
  if (m) return `https://www.loom.com/embed/${m[1]}`;
  return null;
}

const EXTRA: Record<string, string> = { home: 'My day', me: 'My page', team: 'My team', approvals: 'Approvals', search: 'Search', noticed: 'Things noticed', ideas: 'Ideas', studio: 'Admin Studio', show: 'Showroom mode', offline: 'Offline' };
/** First part of a screen path ("sales") in words. */
export function areaLabel(area: string | null | undefined): string {
  if (!area) return 'General';
  const key = area.replace(/^\//, '').split('/')[0];
  return AREAS.find((a) => a.home === '/' + key || a.key === key)?.label || EXTRA[key] || key.charAt(0).toUpperCase() + key.slice(1);
}
export const KIND: Record<string, string> = { video: 'Video', guide: 'How-to', link: 'Link' };

// The document head is available before slow images and subframes finish.
if (document.readyState === 'loading') {
  await new Promise(resolve => document.addEventListener('readystatechange', resolve, { once: true }));
}

// A 16pt tab uses at most 32 pixels. Prefer an exact match or an icon for
// any size to large touch icons, regardless of the order in the document.
function priority(link) {
  if (/apple-touch-icon/i.test(link.rel)) return 4;
  const sizes = link.sizes;
  if (sizes.contains('32x32')) return 0;
  if (sizes.contains('any')) return 1;
  if (sizes.contains('16x16')) return 2;
  return 3;
}

// Origami decodes PNG, ICO, JPEG, GIF and WebP icons, so an SVG is not worth a fetch.
const vector = link => link.type === 'image/svg+xml' || /\.svg($|[?#])/i.test(link.href);

const links = document.querySelectorAll('link[rel~="icon" i][href],link[rel~="apple-touch-icon" i][href]');
const candidates = Array.from(links).slice(0, 32)
  .filter(link => /^https?:\/\//i.test(link.href) && !vector(link) && (!link.media || matchMedia(link.media).matches))
  .sort((a, b) => priority(a) - priority(b));
return [...new Set(candidates.map(link => link.href))].slice(0, 4);

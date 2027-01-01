// From this machine: do the photos of the public shop answer? Prints status codes and hosts only (public data).
// A TV that shows the placeholder instead of a photo is either the app or the network; this tells which.
const api = 'https://crossly.net/api';
const home = await (await fetch(api + '/public/shop/home', { headers: { accept: 'application/json' } })).json();
const items = (home.rails ?? []).flatMap((r) => r.items ?? []).slice(0, 6);
for (const ua of ['okhttp/4.12.0', 'Dalvik/2.1.0 (Linux; U; Android 14; sdk_google_atv_x86 Build/UTT1.240131.001)']) {
  const codes = [];
  for (const item of items) {
    const detail = await (await fetch(`${api}/public/shop/listings/${item.slug}`, { headers: { accept: 'application/json' } })).json();
    const d = detail.listing ?? detail.data ?? detail;
    const first = (d.images ?? [])[0];
    const thumb = item.thumbnail ? (await fetch(item.thumbnail, { headers: { 'user-agent': ua } })).status : 'none';
    const photo = first ? (await fetch(first, { headers: { 'user-agent': ua } })).status : 'none';
    codes.push(`${new URL(first ?? 'https://none').host}:thumb=${thumb},photo=${photo},same=${first === item.thumbnail}`);
  }
  console.log(`photo probe [${ua.split('/')[0]}] ${codes.join(' ')}`);
}

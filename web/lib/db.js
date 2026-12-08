async function db(method, query, body, table = 'licenses') {
  const { SUPABASE_URL: url, SUPABASE_KEY: key, APP_SECRET: secret } = process.env;
  if (!url || !key || !secret) throw new Error('SUPABASE_URL / SUPABASE_KEY / APP_SECRET belum diisi');
  // key publik saja tidak cukup: RLS cuma meloloskan request yang membawa APP_SECRET
  const headers = { apikey: key, 'x-app-secret': secret, 'Content-Type': 'application/json', Prefer: 'return=representation' };
  if (key.startsWith('eyJ')) headers.Authorization = 'Bearer ' + key;
  const r = await fetch(url.replace(/\/$/, '') + '/rest/v1/' + table + query, {
    method, headers, body: body ? JSON.stringify(body) : undefined,
  });
  if (!r.ok) throw new Error('Database error ' + r.status + ': ' + (await r.text()));
  return r.json();
}
const byKey = (k) => '?key=eq.' + encodeURIComponent(k);
module.exports = { db, byKey };

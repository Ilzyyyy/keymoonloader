const { db, byKey } = require('../lib/db');

module.exports = async (req, res) => {
  const fail = (message) => res.status(200).json({ ok: false, message });
  if (req.method !== 'POST') return res.status(405).json({ ok: false, message: 'POST saja' });
  try {
    const b = req.body || {};
    const key = String(b.key || '').trim().toUpperCase();
    const deviceId = String(b.device_id || '').slice(0, 100);
    const deviceName = String(b.device_name || '').slice(0, 60);
    if (!key || !deviceId) return fail('Key atau device kosong');

    let [lic] = await db('GET', byKey(key));
    if (!lic) return fail('Key tidak ditemukan');
    if (lic.banned) return fail('Key diblokir');

    const now = Date.now();
    // masa aktif mulai dihitung saat pertama kali dipakai
    if (!lic.activated_at) {
      await db('PATCH', byKey(key) + '&activated_at=is.null', {
        activated_at: new Date(now).toISOString(),
        expires_at: new Date(now + lic.days * 86400000).toISOString(),
      });
    }
    // kunci ke device pertama; filter is.null mencegah dua device mengambil bersamaan
    if (!lic.device_id) {
      await db('PATCH', byKey(key) + '&device_id=is.null', { device_id: deviceId, device_name: deviceName });
    }
    [lic] = await db('GET', byKey(key));
    if (!lic) return fail('Key tidak ditemukan');
    if (lic.device_id !== deviceId) return fail('Key sudah dipakai di device lain');

    const remaining = Math.floor((Date.parse(lic.expires_at) - now) / 1000);
    if (remaining <= 0) return fail('Key sudah expired');

    await db('PATCH', byKey(key), { last_seen: new Date(now).toISOString() });
    return res.status(200).json({ ok: true, role: lic.role, remaining, expires_at: lic.expires_at });
  } catch (e) {
    console.error(e);
    return res.status(500).json({ message: 'Server error' });
  }
};

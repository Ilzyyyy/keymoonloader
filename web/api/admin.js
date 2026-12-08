const crypto = require('crypto');
const { db, byKey } = require('../lib/db');

const hash = (s) => crypto.createHash('sha256').update(String(s)).digest();
const newKey = () =>
  'AF-' + crypto.randomBytes(8).toString('hex').toUpperCase().match(/.{4}/g).join('-');

module.exports = async (req, res) => {
  const pass = process.env.ADMIN_PASSWORD;
  if (!pass || !crypto.timingSafeEqual(hash(req.headers['x-admin-password'] || ''), hash(pass))) {
    return res.status(401).json({ message: 'Password salah' });
  }
  try {
    if (req.method === 'GET') {
      return res.status(200).json({ keys: await db('GET', '?order=created_at.desc&limit=500') });
    }
    if (req.method !== 'POST') return res.status(405).json({ message: 'Method tidak didukung' });
    const b = req.body || {};
    if (b.action === 'create') {
      const days = Number(b.days);
      const qty = Number(b.qty || 1);
      if (!Number.isInteger(days) || days < 1 || days > 30) return res.status(400).json({ message: 'Durasi harus 1-30 hari' });
      if (!Number.isInteger(qty) || qty < 1 || qty > 50) return res.status(400).json({ message: 'Jumlah harus 1-50' });
      const role = String(b.role || 'User').trim().slice(0, 30) || 'User';
      const rows = Array.from({ length: qty }, () => ({ key: newKey(), role, days }));
      return res.status(200).json({ created: await db('POST', '', rows) });
    }
    const key = String(b.key || '');
    if (!key) return res.status(400).json({ message: 'Key kosong' });
    if (b.action === 'delete') await db('DELETE', byKey(key));
    else if (b.action === 'reset') await db('PATCH', byKey(key), { device_id: null, device_name: null });
    else if (b.action === 'ban') await db('PATCH', byKey(key), { banned: true });
    else if (b.action === 'unban') await db('PATCH', byKey(key), { banned: false });
    else return res.status(400).json({ message: 'Aksi tidak dikenal' });
    return res.status(200).json({ done: true });
  } catch (e) {
    console.error(e);
    return res.status(500).json({ message: e.message });
  }
};

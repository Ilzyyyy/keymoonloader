const crypto = require('crypto');
const { db, byKey } = require('../lib/db');
const auth = require('../lib/auth');

const newKey = () =>
  'AF-' + crypto.randomBytes(8).toString('hex').toUpperCase().match(/.{4}/g).join('-');

// owner lihat semua, seller hanya buatannya, vip hanya miliknya
const scope = (me) =>
  me.role === 'owner' ? '' : (me.role === 'seller' ? '&created_by=eq.' : '&holder=eq.') + me.username;

module.exports = async (req, res) => {
  const send = (code, message) => res.status(code).json({ message });
  try {
    const me = await auth.currentUser(req);
    if (!me) return send(401, 'Sesi habis, login lagi');

    if (req.method === 'GET') {
      const out = {
        me: { username: me.username, role: me.role },
        keys: await db('GET', '?order=created_at.desc&limit=500' + scope(me)),
      };
      if (me.role === 'owner') {
        out.accounts = await db('GET', '?select=username,role,created_at&order=created_at.desc', undefined, 'accounts');
      }
      return res.status(200).json(out);
    }
    if (req.method !== 'POST') return send(405, 'Method tidak didukung');
    if (me.role === 'vip') return send(403, 'VIP hanya bisa melihat');
    const b = req.body || {};

    if (String(b.action).startsWith('account_')) {
      if (me.role !== 'owner') return send(403, 'Khusus owner');
      const username = String(b.username || '').trim().toLowerCase();
      if (!auth.USERNAME.test(username)) return send(400, 'Username 3-20 karakter: huruf kecil, angka, _');
      if (username === auth.ROOT) return send(400, 'Akun owner utama diatur lewat env ADMIN_PASSWORD');
      const q = '?username=eq.' + username;

      if (b.action === 'account_delete') {
        if (username === me.username) return send(400, 'Tidak bisa hapus akun sendiri');
        await db('DELETE', q, undefined, 'accounts');
        await db('PATCH', '?created_by=eq.' + username, { created_by: null });
        await db('PATCH', '?holder=eq.' + username, { holder: null });
        return res.status(200).json({ done: true });
      }
      const password = String(b.password || '');
      if (password.length < 8 || password.length > 100) return send(400, 'Password minimal 8 karakter');
      const pass_hash = auth.hashPassword(password);
      if (b.action === 'account_password') {
        const rows = await db('PATCH', q, { pass_hash, failed: 0, locked_until: null }, 'accounts');
        return rows.length ? res.status(200).json({ done: true }) : send(404, 'Akun tidak ada');
      }
      if (b.action === 'account_create') {
        if (!auth.ROLES.includes(b.role)) return send(400, 'Role tidak dikenal');
        if (await auth.findAccount(username)) return send(400, 'Username sudah dipakai');
        await db('POST', '', [{ username, pass_hash, role: b.role }], 'accounts');
        return res.status(200).json({ done: true });
      }
      return send(400, 'Aksi tidak dikenal');
    }

    if (b.action === 'create') {
      const days = Number(b.days);
      const qty = Number(b.qty || 1);
      if (!Number.isInteger(days) || days < 1 || days > 30) return send(400, 'Durasi harus 1-30 hari');
      if (!Number.isInteger(qty) || qty < 1 || qty > 50) return send(400, 'Jumlah harus 1-50');
      // seller cuma boleh membuat key vip
      const role = me.role === 'owner' ? String(b.role || 'vip') : 'vip';
      if (!auth.ROLES.includes(role)) return send(400, 'Role tidak dikenal');
      const holder = String(b.holder || '').trim().toLowerCase() || null;
      if (holder) {
        const acc = await auth.findAccount(holder);
        if (!acc || acc.role !== 'vip') return send(400, 'Akun VIP "' + holder.slice(0, 20) + '" tidak ada');
      }
      const rows = Array.from({ length: qty }, () => ({ key: newKey(), role, days, holder, created_by: me.username }));
      return res.status(200).json({ created: await db('POST', '', rows) });
    }

    const key = String(b.key || '');
    if (!key) return send(400, 'Key kosong');
    const target = byKey(key) + scope(me);
    let rows;
    if (b.action === 'delete') rows = await db('DELETE', target);
    else if (b.action === 'reset') rows = await db('PATCH', target, { device_id: null, device_name: null });
    else if (b.action === 'ban') rows = await db('PATCH', target, { banned: true });
    else if (b.action === 'unban') rows = await db('PATCH', target, { banned: false });
    else return send(400, 'Aksi tidak dikenal');
    return rows.length ? res.status(200).json({ done: true }) : send(404, 'Key tidak ditemukan');
  } catch (e) {
    console.error(e);
    return send(500, 'Server error');
  }
};

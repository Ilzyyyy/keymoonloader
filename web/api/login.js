const { db } = require('../lib/db');
const auth = require('../lib/auth');

const MAX_FAIL = 5;
const LOCK_MS = 15 * 60 * 1000;

module.exports = async (req, res) => {
  if (req.method !== 'POST') return res.status(405).json({ message: 'POST saja' });
  const fail = () => res.status(401).json({ message: 'Username atau password salah' });
  try {
    const username = String((req.body || {}).username || '').trim().toLowerCase();
    const password = String((req.body || {}).password || '');
    const acc = await auth.findAccount(username);
    if (!acc) return fail();

    if (acc.root) {
      if (!auth.same(password, acc.stamp)) return fail();
    } else {
      const q = '?username=eq.' + acc.username;
      if (Date.parse(acc.locked_until) > Date.now()) {
        return res.status(429).json({ message: 'Terlalu banyak percobaan. Coba lagi 15 menit.' });
      }
      if (!auth.checkPassword(password, acc.pass_hash)) {
        const failed = acc.failed + 1;
        await db('PATCH', q, failed >= MAX_FAIL
          ? { failed: 0, locked_until: new Date(Date.now() + LOCK_MS).toISOString() }
          : { failed }, 'accounts');
        return fail();
      }
      await db('PATCH', q, { failed: 0, locked_until: null }, 'accounts');
    }
    return res.status(200).json({ token: auth.makeToken(acc), username: acc.username, role: acc.role });
  } catch (e) {
    console.error(e);
    return res.status(500).json({ message: 'Server error' });
  }
};

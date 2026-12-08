const crypto = require('crypto');
const { db } = require('./db');

const ROLES = ['owner', 'seller', 'vip'];
const ROOT = 'owner'; // akun utama, password-nya dari env ADMIN_PASSWORD
const USERNAME = /^[a-z0-9_]{3,20}$/;
const SESSION_MS = 30 * 24 * 3600 * 1000; // login tersimpan 30 hari

const sha = (s) => crypto.createHash('sha256').update(String(s)).digest();
const same = (a, b) => crypto.timingSafeEqual(sha(a), sha(b));

function hashPassword(password, salt = crypto.randomBytes(16).toString('hex')) {
  return salt + ':' + crypto.scryptSync(String(password), salt, 32).toString('hex');
}
const checkPassword = (password, stored) => same(hashPassword(password, stored.split(':')[0]), stored);

async function findAccount(username) {
  if (username === ROOT) {
    const pass = process.env.ADMIN_PASSWORD;
    return pass ? { username: ROOT, role: 'owner', root: true, stamp: pass } : null;
  }
  if (!USERNAME.test(username)) return null;
  const [a] = await db('GET', '?username=eq.' + username, undefined, 'accounts');
  return a ? { ...a, stamp: a.pass_hash } : null;
}

// token = username.kedaluwarsa.tanda-tangan; ganti password otomatis membatalkan token lama
const sign = (acc, exp) =>
  crypto.createHmac('sha256', process.env.APP_SECRET || '')
    .update(acc.username + '.' + exp + '.' + acc.stamp).digest('hex');

const makeToken = (acc) => {
  const exp = Date.now() + SESSION_MS;
  return acc.username + '.' + exp + '.' + sign(acc, exp);
};

async function currentUser(req) {
  const token = String(req.headers.authorization || '').replace(/^Bearer /, '');
  const [username, exp, mac] = token.split('.');
  if (!mac || !(Number(exp) > Date.now())) return null;
  const acc = await findAccount(username);
  return acc && same(mac, sign(acc, Number(exp))) ? acc : null;
}

module.exports = { ROLES, ROOT, USERNAME, same, hashPassword, checkPassword, findAccount, makeToken, currentUser };

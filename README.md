# keymoonloader

Panel lisensi untuk script MoonLoader.

- `web/` panel admin + API (Vercel, root directory `web`)
- `supabase.sql` skema database
- `lua/fauto_ai.lua` script (API key AI sengaja dikosongkan)

Environment variable di Vercel: `SUPABASE_URL`, `SUPABASE_KEY`, `APP_SECRET`, `ADMIN_PASSWORD`.

Role panel: `owner` (semua akses + akun), `seller` (key buatannya sendiri), `vip` (lihat key miliknya).
Login pertama: username `owner`, password = `ADMIN_PASSWORD`.

Di game: `/fkey KEY` lalu `/fauto`.

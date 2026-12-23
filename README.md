# Cây thông gửi thư

A pixel-art Christmas tree anyone with the link can decorate: https://tangkhatnk.github.io/christmas-tree/

- Hang ornaments, emoji, words or photos, and hide a letter inside any of them.
- Each visitor can hang one item, counted per browser. The owner has no limit.
- Letters stay sealed on the server until 00:00 on 25 December 2026 (Vietnam time). After that only the tree's owner can read them, using a private link.
- Ornaments and the "to" and "from" names are visible to everyone.

## How it works

- `index.html` is the whole page: plain WebGL2, no build step, no libraries.
- `db/setup.sql` creates the storage on Supabase (Postgres). Tables sit in a private schema, and the page can only call five functions. Run it with `psql -v owner_hash=<sha256 of the owner key, hex> -1 -f db/setup.sql`.
- `db/teardown.sql` removes all of it. Export the letters first.

The key in `index.html` is Supabase's publishable key, which is meant to be public. The owner's key is not in this repository; the database stores only its hash.

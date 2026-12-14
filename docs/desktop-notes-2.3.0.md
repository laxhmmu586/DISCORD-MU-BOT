# MUFC 2.3.0: online Notes

2.3.0 is MUFC 2.2.8 with **only the Notes page changed**. Flight dashboard, live refresh and every other file are byte-identical to 2.2.8 (`scripts/prepare-desktop-notes.cjs` asserts this).

## Behaviour

- Notes are stored on the API server in `data/notes-book.json` (previous copy kept as `notes-book.json.bak`).
- Every employee signed in on an approved desktop reads the shared notebook.
- Only server owners (`has/server/serverOwners.js`, LAKE's accounts) can add, delete and edit sections/pages and save. Identity comes from the verified sign-in token (`req.desktopUser`), not from any client header.
- A save based on an older revision returns 409, so two open editors never overwrite each other.
- Until the first online save the server has no notebook; the client shows its bundled copy, and the owner's first save puts it on the server.
- Offline, not signed in, or a server without the route: the bundled copy is shown read-only, as in 2.2.8.

## Server

`notesBook.js` mounts `GET/POST /notes-book` after the desktop API guard (`/notes…` is already a protected desktop path). Body limit 500 MB for pasted screenshots (LAKE, 2026-12-13). nginx needs `client_max_body_size 500m` on `location = /notes-book`; its 1 MB default returns 413.

## Building

```
node scripts/prepare-desktop-notes.cjs <MUFC 2.2.8 install dir> <new output dir> 2.3.0 <path to @electron/asar>
```

Then sign and package `release-app` with the existing release steps. The script also points the client at its own update feed, `/desktop-updates/stable/<version>/`, so 2.2.8 clients keep reading theirs; publish a signed manifest there with `scripts/desktop-updates/publish.cjs`.

# Room protocol v1

All endpoints use the same origin. Flowcy OIDC authorizes an account, and device approval is separate. A device is scoped to an account. A room invitation is a random single-device identifier with a one-hour lifetime. Check public keys out of band before approving another device.

The web client stores its non-exportable X25519 key in IndexedDB. Native clients store Curve25519 private material and the session in a device-only Keychain item. Each key envelope contains the owner public key and a wrapped, base64-encoded 32-byte AES key. Both arrays and strings use JSON. Binary encodings are standard padded base64. The wrapping key is HKDF-SHA256 on the X25519 shared secret, using salt `FlowcyDraw v1` and the key scope as the info field. All encrypted values use AES-256-GCM with a random 12-byte IV, ciphertext and 16-byte tag. The UTF-8 scope string is authenticated.

| Value | Scope suffix after room/epoch/ |
| --- | --- |
| Key | key/device |
| Title | title |
| State | snapshot/confirmedSequence |
| Change | op/device/client/clientSequence |
| Cursor | presence |

POST JSON to /api/register, create, rooms, state, invite, join, approve, revoke, history, append, snapshot, remove and rotate. History from -1 returns the snapshot and up to 100 subsequent operations. Clients fetch again when behind. `GET /api/events?room=...&device=...` streams server-sent events. Each data field contains a decimal sequence hint or `p:` followed by encrypted presence. Send cursor updates with `POST /api/presence` as JSON containing `room`, `device` and the base64 ciphertext in `body` (up to 4096 characters). Redis distributes hints. Each connection also checks authorization and sequence once per second. Removed users can retain prior data. Rotation pauses new edits and needs a fresh snapshot and one new envelope for each remaining authorized device.

The fixture in fixtures/browser-to-swift.json is public test material. Regenerate from web with `node --import tsx scripts/interop.mjs`. Apple tests decrypt the envelope and title. Production deployment needs independently reviewed key verification, recovery and replay protection. The service can observe account relationships, public keys, timing, roles, operation sizes and routing identifiers. Current clients transmit entire encrypted scenes for changes. There is no automatic history pruning.

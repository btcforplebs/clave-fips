# Locked signing: the park wire

Meshign speaks it (`Clave/Fips/LockedSign/ParkWire.swift`); FIPS Node serves
it since F1, and since F2 it is the only way to mesh :4846 (the node runs no
signer). Meshign registers each time it comes to the foreground, whatever
the "Sign while locked" setting; the setting adds the parked waits. An older
node answers `unknown_op` and Meshign shows "not supported".

The node routes bytes only. It never holds a key: frames carry a client's
NIP-01 text, whose NIP-46 requests are NIP-44 ciphertext.

## Register (bridge, UDP 127.0.0.1:4240, v2 JSON)

    -> {"v":2,"op":"park.register","api":1,"app":"meshign","port":4846[,"token":"<secret>"]}
    <- {"op":"park.register","port":<tcp>,"token":"<secret>"}
    <- {"error":"unknown_op"} | {"error":"api_level"}   (older node: unsupported)
    <- {"op":"park.register","error":"<why>"}            (refused)

The node gives the token only to the first register of its run; a later
register must carry it (a renew, same port and token) or is refused with
`permission_denied`, so another local app can't ask for it. Meshign sends the
token it saved; after a node restart the node ignores it and starts afresh.
The full node contract is fips-apple `docs/BRIDGE_CONTRACT.md` § `park.*`.

From then on the node holds mesh streams to port 4846 for Meshign instead of
connecting them to a socket.

## Parked waits (HTTP on 127.0.0.1:<tcp>)

    GET /park/wait?slot=<0..19>&token=<secret>

Meshign keeps up to 20, one per background URLSession. The node holds each
open (it may send spaces as trickle) and answers ONE wait with its whole
queue as JSON lines when it has something and no live line is up.

## Live line (TCP 127.0.0.1:<tcp>, JSON lines both ways)

    -> {"op":"live","token":"<secret>"}   first line
    -> {"op":"hb"}                        every 2 s; silent > 5 s = stale
    <- {"op":"in","id":"<frame>","conn":"<stream>","peer":"<npub>","msg":"<NIP-01 text>"}
    <- {"op":"closed","conn":"<stream>"}
    -> {"op":"done","id":"<frame>"}       frame handled
    -> {"op":"out","conn":"<stream>","msg":"<NIP-01 text>"}
    -> {"op":"close","conn":"<stream>"}

The node re-sends a frame with no `done` after 5 s (on the live line, or in a
wait answer); Meshign hands each frame id to the door once. Node-side alerts
(one rate-limited "open Meshign" when nothing answers) are the node's, not part
of this wire.

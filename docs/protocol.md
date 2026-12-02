# HordeOS protocol v1

Source of truth for the wire format. Every runtime (Dart, Python, C++) must pass
`tests/protocol_vectors.json`.

## Envelope

```json
{"body":{},"from":"<uuid>","mesh":"<8 hex>","seq":1,"term":0,"type":"beacon","v":1}
```

| field | meaning |
|---|---|
| `v` | protocol version, `1` |
| `mesh` | first 8 hex chars of SHA-256(mesh key) |
| `from` | sender drone UUID (persisted) |
| `seq` | `boot_count * 2^32 + n`, strictly increasing per process |
| `type` | message type (see below) |
| `term` | sender's current election term |
| `body` | type-specific object |

## Canonical JSON (what gets signed)

Equivalent to Python `json.dumps(obj, sort_keys=True, separators=(',',':'), ensure_ascii=True)`:

- Object keys sorted, ASCII only. No whitespace.
- **Integers only.** Floats/NaN are rejected by every encoder. |n| ≤ 2^53−1.
- Strings: `\"` `\\` `\b` `\f` `\n` `\r` `\t`; other chars < 0x20 and every char > 0x7e as `\uXXXX`
  (lowercase hex, UTF-16 code units, so emoji become surrogate pairs).
- `true`, `false`, `null` as usual.

## Signature and wire form

```
canon = canonical(envelope without "sig")
sig   = hex(HMAC-SHA256(mesh_key, canon))          # 64 lowercase hex chars
wire  = canon[:-1] + ',"sig":"' + sig + '"}'
```

Receiver, in this order (first failure = drop + security event with that reason):

1. `size` — wire ≤ 65 536 bytes
2. `format` — ends with `,"sig":"<64 hex>"}`
3. `sig` — HMAC over `wire[:-77] + "}"` matches (constant-time compare)
4. `json` — parses to an object with the 7 envelope fields of the right types
5. `version` — `v == 1`
6. `mesh` — matches our mesh id
7. `replay` — `seq` inside the sender's 64-wide window and not seen before
8. `term` — `term >= our term` (skipped for `beacon` and `hello`)

Messages from our own UUID are ignored silently (we hear our own broadcasts).

## Message types (M1)

| type | channel | body |
|---|---|---|
| `beacon` | UDP 7701 broadcast, 1 Hz | `{"manifest":{...},"port":7700,"leader":"<uuid or empty>","uptime_s":N}` |
| `election` | UDP + WS | `{"candidate":"<uuid>","score":N}` (term in envelope = claimed term) |
| `hello` | WS drone→leader | `{"manifest":{...}}` |
| `welcome` | WS leader→drone | `{"leader":"<uuid>","ok":true}` or `{"leader":"<uuid>","ok":false,"redirect":"ip:port"}` |
| `heartbeat` | WS drone→leader, 1 Hz | `{"live":{...}}` |
| `state` | WS leader→all, 1 Hz | `{"version":N,"leader":"<uuid>","drones":[...]}` |
| `leave` | UDP + WS | `{"reason":"..."}` |

Later milestones add `task.*`, `frame`, `alert`, `consent`, `revoke`.

## Manifest

```json
{"id":"...","name":"Galaxy A73","platform":"android","tools":[],
 "hw":{"ram_gb":8,"cores":8,"camera":true,"mic":true,"gps":true},
 "live":{"battery":82,"charging":true,"thermal":"none","load_pct":20,"infer_ms":180,"link":80,"bench":"synthetic"},
 "consent":{"camera":false,"mic":false,"location":false,"compute":false,"internet":false,"share_frames":false},
 "leader_eligible":true}
```

`platform` ∈ `android`, `linux`, `web`, `python`, `esp32`. `thermal` ∈ `none`, `light`, `moderate`,
`severe`, `critical`, `emergency`, `shutdown`. `link` is a self-reported 0–100 link quality.
`bench` says how `infer_ms` was measured (`synthetic` until a real model runs).

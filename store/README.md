# Play Store kit

Everything needed to publish HordeOS on Google Play (the `store` build flavor).

| File | What |
|---|---|
| `build/hordeos-<version>-store.aab` | signed Android App Bundle for the Play upload (built by `make store`, not in git) |
| `build/hordeos-<version>-store-<abi>.apk` | the same build as per-phone APKs (arm64-v8a, armeabi-v7a, x86_64) |
| `build/SHA256SUMS`, `build/SIZES.md` | checksums and sizes of the files above |
| `icon-512.png` | Play hi-res icon, 512 × 512, full square (Play rounds the corners). Source: `docs/assets/logo.svg` |
| `feature-graphic-1024x500.png` | Play feature graphic |
| `screenshots/` | 5 phone screenshots from a real Oppo A11k running the app (5 Dec 2026) |
| `listing.md` | app name, short description (77/80 characters), full description |
| `permissions.md` | every permission and why it is needed |
| `../docs/privacy-policy.md` | privacy policy. Also shown in the app (Consent sheet, "Privacy policy") and served by every phone at `http://<phone>:7700/privacy` |

The app's adaptive launcher icon lives in
`drone_app/android/app/src/main/res/mipmap-anydpi-v26/ic_launcher.xml`, with a
foreground, a background colour and a monochrome layer for Android 13 themed icons.

## Build

```sh
make keystore   # once: release key outside the repo (~/.config/hordeos/release/), back it up
make store      # store-flavor AAB + split APKs, signature checked, -> store/build/
```

`make store` refuses to pack anything signed with the debug key.

## Store build compared with the demo build

The store flavor has no `SEND_SMS`, because Play policy restricts it. The Gateway phone opens
the SMS app with the SOS filled in, and the owner presses send. The demo flavor
(`make release`, sideloaded for the hackathon) sends the SMS directly. The store build also
has none of the demo build's localhost-only test hooks (`/api/dev/`, D17).

## Data safety form (answers)

- Data collected by the developer: **none** (no servers, no analytics, no accounts).
- Data shared with third parties: **none**.
- Data processed on the device and shared only with phones in the owner's own horde over
  the local network: location (approximate and precise, when lent), photos (camera frames
  and Finding snapshots, in memory only), app info (battery, device name).
- Encryption in transit: messages are signed (HMAC-SHA256). The local link is not
  encrypted: stated in the README limits.
- Data deletion: everything is in memory or app storage. Leaving the horde or uninstalling
  removes it.

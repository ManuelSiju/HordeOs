# HordeOS — final build progress

This is the resume point for a new session. Read this file first. docs/DEVELOPMENT_NOTES.md is the brief (was CLAUDE.md; a local untracked CLAUDE.md imports it).

Legend:
- **done**: built and committed.
- **verified**: tested, on phones where noted.
- **hw**: needs the owner's hands; see docs/OWNER_GUIDE.md → "Hardware checks for Manuel".

| # | Item | Status | Evidence / remaining |
|---|------|--------|----------------------|
| 1 | Confirm sheets: Leave / End Mission / Stop SOS | done | confirm_sheet.dart used by all three (Stop SOS moved off the old alert) |
| 2 | Join screen | done | join_screen.dart |
| 3 | Plain Events page | done | plain_event.dart, event_row.dart; plain_event_test |
| 4 | Wording | done | app + dashboard; re-audit in item 19 |
| 5 | scoring.yaml | done (D22) | Brain: speed .40 energy .20 thermal .15 link .10 load .05 stable .10; Dart+Python+60 vectors agree; pytest 56/56 |
| 6 | DEMO profile | done (D20) | `make demo-reset` |
| 7 | Oppo Wi-Fi recover, hot cameras, web build | done (D21) | iPhone Acknowledge: hw (web_check needs a Finding) |
| 8 | Horde radar | done (D23) | Reworked after owner feedback: outdoors = GPS radar with metre rings + "You"; indoors = plain "Nearby phones" list with Bluetooth bar (very close / nearby / farther away; -71..-75 dBm measured at ~1 m), never a dot at a made-up angle |
| 9 | Goal chat | done | planner + chat + 20 goal tests + 5 model-parser tests; on Oppo: chat verified on screen, model loads on CPU but >3 s → rules fallback verified. A73 model timing: hw |
| 10 | Self-hosted network | done (host verified) | Hotspot.kt + join string w/wp + Join switch + host banner + Wi-Fi QR; Oppo hosted AndroidShare_8312 @192.168.43.1; joiners: hw |
| 11 | Ears | done | EarsChannel.kt DSP (whistle, knock) + offline SpeechRecognizer "help"; Oppo: whistle 96-99 %, knock 85 %, TTS no longer false whistle; "help" needs offline pack (Oppo has none): hw on A73/J7 |
| 12 | Sighting location | done (math verified; field test hw) | camera azimuth from compass (upright), place label (Consent sheet), cameraBearing + crossBearings (geo_test 9), Finding "Where" text, dashboard circle/wedge |
| 13 | Barometer floor | done (logic verified; hw: needs 2 barometer phones) | Baro.kt; SOS record `pa` + rescuer `by_pa` read at contact; sos.dart floorText (12 Pa/m, 3 m floor, hidden unless both); Finding 'Floor' row + SMS line; sos_test. None of the demo phones has a barometer (Oppo checked) so it stays hidden in the demo. Also fixed CompassChannel.kt `lastCam!` → `!!` (item 12 broke the Android build) |
| 14 | Sensors / stability / fall / compass verify | done (Oppo verified; walk tests hw) | Oppo: hw.sensors list in manifest (now also in /api/state), still=true after 60 s, screen_off=true, hdg live; stability = scoring_test + vectors; fall rule moved to core/fall_rule.dart: charging suppresses falls too (drop onto charger looked like a fall), fall_rule_test |
| 15 | Mission report + Preflight | done (Oppo verified) | core/report.dart (every drone records its own: survives failover; +mm:ss monotonic times) → Console panel (Copy / Save / links), GET /report.txt + /report.csv, dashboard links; core/preflight.dart (phones, leader, links, batteries, heat, each mission via goal planner, browser Console) → Console panel; report_test. Oppo: Sweep run → report with devices/roles + timeline; preflight 7/9 with exact fixes |
| 16 | Calibration → thresholds | done (tools verified on sample data; real data: hw) | tools/calibrate.py: histograms, threshold rule, in-place yaml edit of one rule line; `make sweep-calibrate` / `seek-calibrate` record or FROM=json, APPLY=1 writes missions/*.yaml; test_calibrate.py 5 passed. Thresholds stay 60 until the owner records data |
| 17 | Devices / ESP32 / Pi | done (laptop-verified; ESP32/Pi hardware: hw) | tools/devices.py: `make devices` / `deploy` / `esp32-config` / `esp32-test`; Python drone runs tasks (tasks.py) + camera.stream (camera.py: picamera2 / OpenCV) + water.level stand-in (water.py, --water sim); laptop → A73 Brain verified (75 frames, 0 dropped); drone_esp32/hordeos_lite (own SHA-256/HMAC/JSON, host test 28/28; compile not done: arduino-cli install was refused here); Watch restructured, leader logic unit-tested, stays hidden = experimental |
| 18 | Full test re-run | todo | |
| 19 | Docs-vs-code audit | done | make targets + paths in docs checked by script; D23 rewritten for the head-up radar; D24 added (ble.reading/sos/consent travel as task.result / manifest); Seek K-6 live numbers; `make apk` → `make build` |
| 20 | Store kit | done (built + signed) | `make store` → store/build/ (gitignored): AAB 185.6 MB + split APKs (arm64 111.8 MB) + SHA256SUMS, release-key checked (AAB via keytool); icon-512, feature graphic, 5 real Oppo screenshots (no faces), listing (short 77/80), permissions.md, docs/privacy-policy.md also in-app (Consent sheet) + GET /privacy; privacy_test |
| 21 | Attribution off | done | ~/.claude/settings.json: includeCoAuthoredBy false, attribution empty |
| 22 | History rewrite (no force push) | done (not pushed) | branch `backup-before-rewrite` keeps the old history; git filter-repo --refs main --message-callback dropped the 4 attribution patterns: 61 hits → 0, 81 commits, trees identical to the backup. No remote configured in this clone: owner adds origin and force-pushes (command in the final report) |
| 23 | Repo clean, CLAUDE.md → docs/DEVELOPMENT_NOTES.md | done | brief moved, refs updated; no logs/scratch/local paths tracked; LAN IPs only in tests/docs examples; keystore, key.properties, mesh keys, config.h never in history (checked against real keys) |
| 24 | LICENSE + THIRD_PARTY_NOTICES | done | MIT 2026 Manuel Siju; licences read from pub cache; MobileFaceNet Apache-2.0 (AI Hub page), EfficientDet Apache-2.0; models fetched at build time (never in git); Gemma/Qwen not bundled |
| 25 | README for judges | done | logo docs/assets/logo.svg; all requested sections; numbers only from measured runs with device + date; screenshots from store/screenshots |
| 26 | OWNER_GUIDE.md | done | how it works, subsystems + files, commands, run sheet summary, troubleshooting (13 rows), decisions, judge Q&A, hardware checks incl. final-run A73 list |

## How to resume

- Phones: A73 `RZCW11V6TLT` and Oppo `SSE6HQ5SWCAAGIAU` over USB. Do not use the Galaxy M52.
- Build: `cd drone_app && flutter build apk --release --split-per-abi --flavor demo`
- Tests: `cd drone_app && flutter test`, and `cd drone_py && .venv/bin/pytest`
- Commits have no attribution lines.

## Owner feedback round (5 Dec evening)
- Radar: one head-up disc = compass + radar; GPS members outdoors, indoor members placed by one slow turn (Bluetooth + compass); sightings drawn for every phone. Commit 921536c.
- UX pass for non-technical users (Findings first, End button, plain Finding text, flag icon for Commander).
- Seek face false positive (keyboard 73 %) fixed: two plausible eyes required.
- Scale: 12 virtual drones agree on one leader; leader killed -> 11 agree on a new one (term 2), no errors.
- A73 still on the old build: needs USB to update (blocks SOS / Seek-location phone tests).

## Troubleshooting notes collected (for OWNER_GUIDE, item 26)
- Oppo (ColorOS) dialog "GoogleRecording, therefore HordeOS temporarily unable to record": the Google app holds the mic. Tap OK; turn off "Hey Google"/Voice Match on the Oppo, or don't lend its mic.


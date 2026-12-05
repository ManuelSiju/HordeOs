# HordeOS — demo video script and shot list

Target: about 4 minutes, 1920×1080, 30 fps.
Voiceover is recorded by Manuel; do not change any VO text. Claude Code drives the phones over USB, records and edits everything.

## Rules for this video

- Every app shot is real phone footage, at real speed. If a walk is sped up, the caption says "2× speed". Never speed up or cut inside a timed moment (leader change, Finder).
- No generated footage: the opening uses the deck's slide images. No news footage, no app behaviour that didn't happen.
- The person the cameras see is a photo of Manuel on the laptop screen; captions say so on B09 and B20.
- Blur the join QR and join code, IP addresses, and any phone number in the SMS.
- Music: royalty-free only (YouTube Audio Library or Pixabay Music), low under the voice.

## Screen layout

- Phone beats: 1920×1080 dark background (#09090B). Oppo A11k on the left half, Galaxy A73 on the right half, each phone scaled to about 1000 px tall and centred in its half. A small label above each: "Oppo A11k" / "Galaxy A73".
- Beat title top-left (for example "Leader recovery"), caption bar bottom-centre with the voiceover line.
- Laptop terminal inset only for the rogue-message beat.
- Title cards: the deck's slide images (HordeOS_slide_cards_1080p.zip), 3–5 s each, 0.3 s crossfades.

## Before recording

- Manuel: phones on USB with "Always allow" debugging; mobile data off on both; router internet unplugged; wave each phone in a figure 8 (compass); "Hey Google" off on the Oppo.
- Manuel: prop the Oppo upright, back camera facing the laptop screen at 40–60 cm, room lit.
- Claude Code: install scrcpy if missing, make build && make demo-reset, then record each beat as a short take (B05_oppo.mp4, B05_a73.mp4, …).
- Sync both phone recordings on an event both screens show at the same moment (a pop-up or toast).

## Voiceover

Recorded by Manuel as VO-01 … VO-23, plus VO-08B (used only if remote AI shipped) and VO-18A or VO-18B. Claude Code cleans each clip (noise, level) and places it at its beat.

## Beats

| Beat | Time | Screen | What you do | Voiceover |
|---|---|---|---|---|
| B01 Hook | 0:00 | Slide 2 | — | VO-01 |
| B02 Question | 0:12 | Slide 2 → slide 4 | — | VO-02 |
| B03 Title | 0:22 | Slide 1 | — | VO-03 |
| B04 Setup | 0:35 | Slide 5 card, then both phones on the Console with no internet | — | VO-04 |
| B05 Join | 0:48 | Oppo + A73 | A73: "Start a new horde" → invite. The A73's QR is shown on the laptop screen; the Oppo (facing the laptop) taps "Scan QR to join" and scans it. QR blurred in the edit | VO-05 |
| B06 Consent | 1:00 | Oppo + A73 | Oppo: open consent, all OFF, turn on Camera | VO-06 |
| B07 Roles | 1:10 | Oppo + A73 | Show both role cards; crown on the A73 | VO-07 |
| B08 Goal → Sweep | 1:22 | Oppo + A73 | Type "search this area for people" → Plan → Start. If remote AI shipped: type it on the Oppo, show "Understanding your goal on Galaxy A73…", caption "Goal understood by the AI model running on the A73" | VO-08, then VO-08B if remote AI shipped |
| B09 Person found | 1:32 | Oppo + A73 | The laptop shows a photo of Manuel full screen; the Oppo's back camera faces it. Both phones: "PERSON FOUND" → Acknowledge. Caption: "Person shown on a laptop screen for this demo" | VO-09 |
| B10 Leader recovery | 1:50 | Oppo + A73 | Force-stop the A73 app (adb). Oppo: "You are now Leader". Show Events "Leader changed… Recovery time". Reopen the A73 | VO-10 |
| B11 Predictive handoff (optional) | 2:08 | Oppo + A73 | Long-press the battery on the A73 → handoff toast | VO-11 |
| B12 Rejected message | 2:15 | Oppo + A73 + laptop inset | Run rogue_sender.py. "BLOCKED MESSAGES" rises; Events "Rejected a message" | VO-12 |
| B13 Horde message | 2:25 | Oppo + A73 | A73: message icon → "Team 2, check the north gate" → Oppo pop-up | VO-13 |
| B14 Radar | 2:33 | Oppo + A73 | HORDE tab on both, radar disc showing the other phone | VO-14 |
| B15 Goal → Beacon | 2:43 | Oppo + A73 | A73: type "someone is trapped after the landslide, tell the control room" → "Can do · Beacon" → Start Beacon | VO-15 |
| B16 SOS | 2:53 | Oppo + A73 | Oppo: Leave → SOS → "Start SOS". Manuel then places the Oppo across the room | VO-16 |
| B17 Finder | 3:03 | Oppo + A73 | Manuel carries the A73 from across the room toward the Oppo when Claude Code says go; "STRONGEST" dBm rises; SOS card → Mark found | VO-17 |
| B18 SOS out | 3:20 | A73 SOS card | If the J7 Prime SMS works tonight: show the SMS arriving (number blurred) and use VO-18A. Otherwise VO-18B over the card | VO-18A or 18B |
| B19 Ears | 3:28 | Oppo + A73 | Laptop speaker plays a whistle, then knocking, near the Oppo → "Whistle heard" / "Knocking heard" full screen. If not detected after 3 tries, Manuel whistles/knocks | VO-19 |
| B20 Seek | 3:40 | Oppo + A73 | A73: Mission → Seek → the photo in its gallery + name → Start. The laptop shows a photo of Manuel (a different one if available) to the Oppo → "POSSIBLE MATCH" → Confirm. Caption: "Person shown on a laptop screen for this demo" | VO-20 |
| B21 Results | 3:58 | Slide 13 | — | VO-21 |
| B22 Impact | 4:10 | Slide 8 | — | VO-22 |
| B23 Close | 4:20 | Slide 18 | — | VO-23 |

Optional beats if time is short: B11, B14, B20. The video still makes sense without them.

Manuel's physical steps (only these): prop the Oppo facing the laptop screen at the start; place the Oppo across the room after B16; carry the A73 toward it in B17 when told; whistle/knock in B19 only if the laptop sounds aren't detected.

## Voiceover clips (read word for word)

VO-01 When a flood or a landslide hits, the first thing to go is the network. Towers fall, the power fails, and every phone in the area becomes an island.

VO-02 But those phones still have cameras, microphones, sensors and processors. What if they could work together, with no internet at all?

VO-03 This is HordeOS. Nearby phones join into one horde, lend what they have, and work as a single offline computer.

VO-04 Everything you'll see runs on real phones, on local Wi-Fi, with the internet unplugged. On the right, a Galaxy A73. On the left, a two-gigabyte Oppo A11k.

VO-05 The A73 starts a horde. The Oppo scans the code and joins in seconds. From now on, every message is signed with the horde's own key.

VO-06 Nothing is shared by default. The owner decides what their phone lends. Here, just the camera.

VO-07 The horde elects the most reliable phone as its leader, and gives every phone a role. The A73 is charging and has the most memory, so it leads and becomes the Brain. The Oppo becomes the Eyes.

VO-08 I just type a goal in plain words. The planner checks what this horde can actually do, and builds the plan.

VO-08B (only if remote AI shipped) The Oppo is too small to run the AI model, so it asks the A73. The A73 understands the goal and sends the plan back.

VO-09 The Oppo's camera streams to the A73, which runs the detection. A person is found, and the alert opens on every phone, with where they were seen.

VO-10 Now I kill the leader. In about two seconds, the Oppo takes over. Across twenty tests, the median was one point seven seconds. When the A73 comes back, it rejoins the horde.

VO-11 Better still, a phone that is about to run out hands its work over before it dies.

VO-12 Someone outside tries to inject a fake alert. It isn't signed by this horde, so it is rejected, and counted.

VO-13 The coordinator can message every phone at once. No network, no SIM.

VO-14 Every phone sees the others on the horde radar. Indoors it follows the Bluetooth signal. Outdoors, it uses GPS.

VO-15 Now the hardest case. Someone is trapped. The planner picks Beacon and assigns the finders.

VO-16 The trapped person's phone sends a low-power Bluetooth SOS. It doesn't need the horde, or any network.

VO-17 My phone becomes a Finder. The signal gets stronger as I walk closer. And the SOS card shows who it is, their battery, and how old their last location is.

VO-18A (only if the real SMS worked) And as soon as one phone with a SIM joins, it sends the SOS out as a text message.

VO-18B (otherwise) If no phone has signal, the horde holds the SOS, and the first phone that joins with signal carries it out.

VO-19 When cameras can't see, the horde listens. A whistle, or knocking from under rubble, is recognised on the phone itself. Only the alert leaves the phone, never the audio.

VO-20 Seek finds one missing person across every camera. The photo becomes a face code and is deleted. Each phone matches on its own, and a person always confirms. A match is a lead, not an identification.

VO-21 All of this was measured on these phones. A new leader in one point seven seconds, twenty out of twenty. Zero crashes in a twenty-minute run. Two hundred and ninety-four automated tests.

VO-22 Floods, landslides, collapsed buildings, crowded festivals. Each one needs different tools, and in HordeOS, every mission is just a data file.

VO-23 HordeOS. Many devices. One mind. Thank you.

## Rehearsal checks before filming

- B05: confirm the Oppo scans the QR from the laptop screen.
- B08: confirm "search this area for people" is planned as Sweep. If not, use the exact phrase that is, and change VO-08 nothing else.
- B10: keep the Events row with "Recovery time" on screen for 2 seconds.
- B17: confirm "STRONGEST" changes visibly over a short walk; hide the Oppo far enough away.
- B09/B20: set laptop brightness and angle so the Oppo sees the photo clearly (owner's face scored 79–80% live).

# HordeOS — Owner guide

(The full guide is written in item 26. This file collects the hardware checks as items are built.)

## Hardware checks for Manuel

### Goal chat on-device model (item 9) — A73
1. Copy the model to the A73 once. Qwen2.5-0.5B is Apache-2.0 and already downloaded to `~/hordeos-models/`:
   `adb -s RZCW11V6TLT shell mkdir -p /sdcard/Android/data/dev.hordeos.hordeos/files/models`
   `adb -s RZCW11V6TLT push ~/hordeos-models/qwen25-05b-q8.task /sdcard/Android/data/dev.hordeos.hordeos/files/models/`
   - Optional: Gemma 3 1B instead. Accept the licence at huggingface.co/litert-community/Gemma3-1B-IT and download `Gemma3-1B-IT_multi-prefill-seq_q4_ekv1280.task`.
2. Console → type any goal → turn on the switch "Read goals with on-device AI" under the chat. The status should read `ready: … (gpu)`.
3. Type "find the SOS phone and text the police". The plan card shows "AI read" when the model answered within 3 s.
4. Measure from the laptop:
   `adb -s RZCW11V6TLT forward tcp:27800 tcp:7700 && curl -X POST "http://127.0.0.1:27800/api/dev/goal?text=find%20my%20lost%20son"`
   Record `ms` and `source` (llm or rules).
   - Measured on the Oppo A11k (CPU, the GPU is rejected): over 3 s, so the rules were used. That is the expected fallback.

### Self-hosted horde Wi-Fi (item 10)
Verified on the Oppo A11k (Android 9) as the host: the LocalOnlyHotspot opened (`AndroidShare_8312`, 192.168.43.1), and the invite sheet showed the Wi-Fi QR, the password and the horde QR. Joiners have not been tested yet, because the laptop's Wi-Fi is its internet link.
1. On the A73 (charging): Leave → Join screen → keep "Host the Wi-Fi on this phone" on → Start a new horde. A green banner should show "Hosting horde Wi-Fi …".
2. J7 Max (Android ≤ 9 path): Join → Scan QR → scan the horde QR. It should switch Wi-Fi by itself and join within about 20 s.
3. A phone on Android 10+, if one is available: same as step 2. Android asks once to connect to the network, and the phone then joins.
4. iPhone: in the Camera app, scan the Wi-Fi QR and tap Join. Then scan the horde QR, which opens the Console in Safari.
5. If any step fails, use the documented fallback: the laptop hotspot (`make demo-reset`, unchanged). Write down which phone failed and the message it showed.
- Known limit: when the host app restarts, it opens a new hotspot with a new name and password, so members need the new invite.

### Ears (item 11)
Measured on the Oppo A11k, with the laptop speaker about 50 cm away:
- Whistle (2.2 kHz tone): detected at 96–99 %, 35–50 dB above the background.
- Knocks (5 taps, 400 ms apart): detected at 85 % ("3 knocks in 800 ms").
- Spoken "help" (laptop text-to-speech) no longer counts as a whistle (fixed: a whistle must hold half of all energy in one tone).
- "help": the Oppo's recogniser has no offline language pack (error 13), so Ears says "whistle and knock only".

Check on the A73 and J7 Prime:
1. Sweep with the phone lending Mic. On its Drone screen the Ears view should say "Listening…".
2. Say "help, help me" loudly from 1–2 m. Expected: a "Call for help heard" Finding. If the status says "needs an offline language pack", install the offline English pack under Settings → Google → Voice → Offline speech recognition, then try again.
3. Knock 4 times on a table or door, and whistle once. Expected: "Knocking heard" and "Whistle heard" Findings, each naming the phone as the source.
4. Keep the room quiet for 2 minutes. Expected: no Findings. If one appears, write down which kind it was.

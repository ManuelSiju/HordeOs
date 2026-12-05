# HordeOS privacy policy

Effective 5 December 2026. Applies to the HordeOS Android app (store and demo builds) and
to the web Console that a HordeOS phone serves on the local network.

## Short version

- HordeOS has no servers and no accounts. The developer receives nothing from your phone.
- Phones in a horde talk to each other over local Wi-Fi or Bluetooth only.
- Your phone lends nothing until you switch it on. Every lending switch starts OFF.
- Camera frames and audio are never stored. Audio never leaves your phone.

## Who is responsible

HordeOS is an open-source project by Manuel Siju, published under the MIT licence. For
questions, open an issue in the project's GitHub repository.

## What stays on your phone

Saved in the app's private storage until you uninstall the app or leave the horde:

| Item | Why |
|---|---|
| A random device id and a start counter | lets other phones tell your phone apart and reject replayed messages |
| The device name you chose | shown to the other phones in your horde |
| The horde key | proves that messages come from horde members |
| Your lending switches | remembers what you agreed to lend |
| Optional: a place label, an SMS number (Gateway only), Wi-Fi hotspot details if this phone hosts the network | used only for the feature you set them up for |

The SMS number never leaves the Gateway phone. Other phones see only its last 3 digits.

## What your phone shares with the horde (only what you lend)

| You lend | What is shared, and with whom |
|---|---|
| Nothing | name, battery level, charging state, temperature level, how busy the phone is, and which tools it has. Horde members need this to share out work |
| Camera | camera frames go straight to the phone running detection. They are held in memory only, newest frame only, and never written to storage. A still image goes to the horde only with a Finding (a detected person, a possible face match) |
| Microphone | listening runs on the phone itself. Only an event leaves it: a call for help, a whistle or knocking, with its confidence. Audio is never recorded or sent |
| Location | your phone's position, its accuracy and its compass heading, so horde members appear on each other's radar |
| Compute | your phone runs detection or face matching for other phones' cameras |
| Bluetooth | your phone scans for SOS phones and reports their signal strength |
| SMS / Internet (Gateway) | your phone delivers SOS messages by SMS (the demo build sends it; the store build opens your SMS app so you can press send) |

You can turn off any lending switch at any time. Work that needs it stops at once and
moves to another phone.

## Missions

- **Sweep:** person detection runs on a horde phone. Snapshots are kept in memory only
  while the mission runs.
- **Seek (find a face):** the photo you enrol is turned into a face code on one horde phone
  and then deleted. Only the face code is sent, and only to the phones that search. Each
  phone compares the faces in its own camera view on the phone itself. Faces of other
  people are never stored, sent or logged. Only a possible match (a small crop, the score,
  the place and the time) leaves the phone, for a person to check. The mission ends by
  itself after 2 hours and every face code is wiped.
- **Beacon (SOS):** the SOS phone sends a short Bluetooth signal that anyone nearby can
  read: a random SOS id, battery level and a counter. Your name, message and last
  location are given only to a rescuer phone that comes close enough to connect. They are
  passed on to the horde's Gateway phone, which can send them by SMS. Anyone in trouble
  must be able to call for help, so this Bluetooth signal is not encrypted.

## What the web Console and dashboard show

Any browser on the same local network can open a horde phone's dashboard at port 7700.
It shows the horde's state: phone names, roles, battery and events. It never shows the
horde key, the join code or snapshots. Pressing buttons on a Finding needs the web Console,
which a member opens from the invite link.

## Mission reports

When a mission ends, each phone keeps a text summary of it in memory: times, roles,
counts and findings without images. You can save it as a file. It is gone when the app
closes.

## Permissions

Each permission is asked for only when you turn on the feature that needs it. The table
in the Play Store kit (`store/permissions.md`) explains each one.

## Children

HordeOS is not directed at children and collects no personal data from anyone.

## Changes

Changes to this policy are published in the project repository with a new effective date.

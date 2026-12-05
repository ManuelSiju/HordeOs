# Permissions: what each one is for

HordeOS asks for each runtime permission only when the owner turns on the feature that
needs it (Consent sheet, SOS button, or hosting a network). Lending switches start OFF.

| Permission | Asked when | Why HordeOS needs it |
|---|---|---|
| INTERNET | install (normal) | local network sockets: phones talk over Wi-Fi on ports 7700/7701. No internet servers are used |
| ACCESS_NETWORK_STATE, ACCESS_WIFI_STATE | install (normal) | find this phone's Wi-Fi address and notice when Wi-Fi drops |
| CHANGE_WIFI_MULTICAST_STATE | install (normal) | receive the other phones' discovery broadcasts (Android drops them otherwise) |
| CHANGE_WIFI_STATE | install (normal) | host a local hotspot for the horde; on Android 9 and older, restart Wi-Fi when the link to the leader is stuck |
| NEARBY_WIFI_DEVICES (neverForLocation) | hosting a network, Android 13+ | open the local-only hotspot that other phones join |
| WAKE_LOCK | install (normal) | keep the phone awake while a mission runs |
| VIBRATE | install (normal) | buzz on a role change or a high-priority Finding |
| CAMERA | owner lends Camera, or scans a join QR | Eyes role: frames go only to the horde's detection phone, in memory |
| RECORD_AUDIO | owner lends Microphone | Ears role: listens on the phone for a call for help, a whistle or knocking. Audio never leaves the phone |
| ACCESS_FINE_LOCATION, ACCESS_COARSE_LOCATION | owner lends Location or Bluetooth | position on the horde radar and in SOS records; Android 11 and older also need it for Bluetooth scanning |
| BLUETOOTH, BLUETOOTH_ADMIN (Android 11 and older) | owner lends Bluetooth, or presses SOS | old-Android names for the Bluetooth permissions below |
| BLUETOOTH_SCAN | owner lends Bluetooth (rescuer) | find SOS phones nearby and measure their signal |
| BLUETOOTH_ADVERTISE | owner presses SOS | the SOS phone sends its short Bluetooth call for help |
| BLUETOOTH_CONNECT | owner lends Bluetooth, or presses SOS | a rescuer reads the SOS message from the SOS phone up close |
| FOREGROUND_SERVICE, FOREGROUND_SERVICE_CONNECTED_DEVICE | owner presses SOS | the SOS keeps calling even if the app is swiped away; a notification shows it is on |
| POST_NOTIFICATIONS (Android 13+) | owner presses SOS | show that ongoing SOS notification |
| SEND_SMS | **demo build only** (sideloaded) | the Gateway phone sends SOS messages by SMS. The Play (store) build does not have this permission: it opens the SMS app with the message filled in, and the owner presses send |

Not requested: contacts, call log, storage, background location, accounts, advertising id.

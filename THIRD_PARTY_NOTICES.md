# Third-party notices

HordeOS itself is MIT-licensed (see `LICENSE`). It uses the components below, each
under its own licence. Licences were read from each package's own LICENSE file
(pub cache, 5 Dec 2026) or the model's publisher page.

## AI models (not stored in this repository)

The models are downloaded at build time by `make models` and bundled into the APK.
They are not committed to git.

| Model | Used for | Source | Licence |
|---|---|---|---|
| EfficientDet-Lite0 (TFLite, with metadata) | Sweep / Watch: person detection | TensorFlow Hub / `storage.googleapis.com/download.tensorflow.org` | Apache-2.0 |
| MobileFaceNet (Qualcomm AI Hub export v0.68.0, float TFLite) | Seek: 128-d face code | aihub.qualcomm.com/models/mobile_facenet, derived from github.com/foamliu/MobileFaceNet | Apache-2.0 (as stated on the AI Hub page) |
| COCO class labels (`labels.txt`) | label names for EfficientDet | COCO dataset | CC BY 4.0 |
| Qwen2.5-0.5B-Instruct (optional, on-device planner) | goal → mission plan | Hugging Face, Qwen | Apache-2.0. Not bundled; the owner copies it to the phone |
| Gemma 3 1B (optional alternative) | goal → mission plan | Hugging Face, litert-community | Gemma Terms of Use. Not bundled; each user accepts the terms and downloads it |

Training-data note: according to the AI Hub page, MobileFaceNet was trained with
ArcFace loss on MS-Celeb-1M, a dataset Microsoft later withdrew. HordeOS uses only
the published weights, never the dataset. The Seek mission treats every match as a
lead for a person to check, not as an identification.

## On-device ML runtimes (Android)

| Component | Licence |
|---|---|
| Google ML Kit Face Detection (`com.google.mlkit:face-detection`, bundled model) | ML Kit Terms of Service (Google APIs Terms) |
| TensorFlow Lite runtime (via `tflite_flutter`) | Apache-2.0 |
| MediaPipe LLM inference (via `flutter_gemma`) | Apache-2.0 |

## Flutter app (`drone_app/`), direct dependencies

| Package | Licence |
|---|---|
| flutter, flutter_test, flutter_lints | BSD-3-Clause |
| shadcn_ui (bundles the Geist and Geist Mono fonts) | MIT (fonts: SIL Open Font License 1.1) |
| lucide_icons_flutter (via shadcn_ui; Lucide icons) | MIT (icons: ISC) |
| flutter_animate | BSD-3-Clause |
| crypto, web_socket_channel, yaml (MIT), shared_preferences, path_provider | BSD-3-Clause unless noted |
| battery_plus, device_info_plus | BSD-3-Clause |
| camera, image_picker | BSD-3-Clause |
| mobile_scanner | BSD-3-Clause |
| qr_flutter | BSD-3-Clause |
| permission_handler | MIT |
| cryptography | Apache-2.0 |
| tflite_flutter | Apache-2.0 |
| flutter_gemma | MIT |
| cupertino_icons | MIT |

Transitive packages keep their own licences. Flutter's `LicenseRegistry` collects
them in the release build.

## Python drone (`drone_py/`)

| Package | Licence |
|---|---|
| aiohttp | Apache-2.0 |
| psutil | BSD-3-Clause |
| opencv-python-headless (optional camera) | Apache-2.0 (OpenCV) / MIT (wrapper) |
| picamera2 (optional, Raspberry Pi) | BSD-2-Clause |
| pytest, pytest-asyncio (tests only) | MIT / Apache-2.0 |

## ESP32 lite drone (`drone_esp32/`)

SHA-256, HMAC and JSON are written for this project (MIT). Building the sketch needs
the Arduino ESP32 core (LGPL-2.1) and the `WebSockets` library by Links2004
(LGPL-2.1). Both are installed by the user and are not redistributed here.

# HordeOS developer commands. `make` (or `make help`) lists them.
#
# Every phone target works on ALL connected Android devices unless DEV=<serial>
# picks one (serials: `make doctor` or `adb devices -l`). Logic lives in
# tools/devmesh.py (Python stdlib only); this file only wires the commands.

.DEFAULT_GOAL := help
SHELL := /bin/bash

APP_DIR  := drone_app
PY_DIR   := drone_py
# Package id detected from the Gradle build file, never hardcoded.
PKG      := $(shell sed -n 's/.*applicationId *= *"\([^"]*\)".*/\1/p' $(APP_DIR)/android/app/build.gradle.kts | head -1)
DEV      ?=
RUNS     ?= 1
N        ?= 3
JOIN     ?=
WATCH    ?=
BROWSER  ?=
MINUTES  ?= 30
APK      ?=
PYTHON   ?= python3
VENV     := $(PY_DIR)/.venv
VPY      := $(VENV)/bin/python
# `make try` keeps its throwaway horde here (gitignored), never in ~/.config.
TRY_HOME := .hordeos-try
DEVMESH  := python3 tools/devmesh.py --pkg "$(PKG)" $(if $(DEV),--dev "$(DEV)")

MODEL := $(APP_DIR)/assets/models/efficientdet_lite0.tflite
MODEL_URL := https://storage.googleapis.com/download.tensorflow.org/models/tflite/task_library/object_detection/android/lite-model_efficientdet_lite0_detection_metadata_1.tflite
# Seek: MobileFaceNet (Qualcomm AI Hub export, Apache-2.0), 112x112 RGB -> 128-d face embedding.
FACE_MODEL := $(APP_DIR)/assets/models/mobilefacenet.tflite
FACE_MODEL_URL := https://qaihub-public-assets.s3.us-west-2.amazonaws.com/qai-hub-models/models/mobile_facenet/releases/v0.68.0/mobile_facenet-tflite-float.zip

.PHONY: help setup venv try phones doctor models webapp build build-store install grant prep onboard launch stop logs wifi-adb ips dashboard \
        mirror record devices deploy esp32-config esp32-test failover-test torture seek-calibrate sweep-calibrate web-check demo-reset soak keystore release store virtual test clean _pkg

help: ## List every command (default)
	@echo "HordeOS make targets  (package: $(or $(PKG),NOT FOUND))"
	@echo
	@echo "START HERE (evaluators)"
	@echo "  make try        No phones, no Flutter: 3 virtual drones on this computer + live dashboard."
	@echo "                  Type 'kill 0' to kill the leader and watch a new one take over."
	@echo "  make phones     Android phones on USB (debugging on): install the APK from release/"
	@echo "                  (or APK=<file>), grant permissions, launch. No Flutter needed."
	@echo "  make setup      Full toolchain: Python venv + deps, Flutter packages, AI models."
	@echo "  make test       Every unit test: Python, Flutter, ESP32 host test."
	@echo "  make onboard    Build from source and put it on every connected phone."
	@echo
	@echo "All targets (phone targets act on all connected devices; DEV=<serial> picks one):"
	@grep -hE '^[a-z][a-zA-Z_-]+:.*## ' $(MAKEFILE_LIST) | \
	  awk 'BEGIN {FS = ":.*## "}; {printf "  make %-15s %s\n", $$1, $$2}'

setup: venv ## Python venv + deps; Flutter packages + models if Flutter is installed; says what is missing
	@if command -v flutter >/dev/null; then \
	  (cd $(APP_DIR) && flutter pub get) && $(MAKE) --no-print-directory models; \
	else echo "NOTE: Flutter not found: building the app needs Flutter 3.41+ (https://docs.flutter.dev/get-started/install)."; \
	     echo "      Without it: 'make try' (laptop demo) and 'make phones' (prebuilt APK) still work."; fi
	@command -v adb >/dev/null || echo "NOTE: adb not found: phone targets need Android platform-tools (sudo apt install adb)."
	@command -v g++ >/dev/null || echo "NOTE: g++ not found: 'make esp32-test' needs it (sudo apt install g++)."
	@echo "Setup done. Next: make try  |  make phones  |  make test"

venv: $(VENV)/.installed ## Python 3.11+ venv in drone_py/.venv with the drone + test dependencies

$(VENV)/.installed: $(PY_DIR)/requirements.txt $(PY_DIR)/requirements-dev.txt
	@$(PYTHON) -c 'import sys; sys.exit(sys.version_info < (3, 11))' || { echo "ERROR: Python 3.11+ needed (found $$($(PYTHON) --version)). Use PYTHON=python3.11"; exit 1; }
	@test -x $(VPY) || $(PYTHON) -m venv $(VENV) || { echo "ERROR: venv failed. Debian/Ubuntu: sudo apt install python3-venv"; exit 1; }
	$(VPY) -m pip install -q --upgrade pip
	$(VPY) -m pip install -q -r $(PY_DIR)/requirements-dev.txt
	@touch $@

try: venv ## Laptop-only demo: new throwaway horde of 3 virtual drones, dashboard on :7700 (N=3; 'kill 0' fails the leader)
	@echo "Open http://127.0.0.1:7700/ in a browser. Commands: list | kill i | start i | battery i N | charge i on|off. Ctrl-C ends."
	cd $(PY_DIR) && .venv/bin/python -m hordeos_drone --create --virtual $(N) --no-udp --quiet --home ../$(TRY_HOME)

phones: _pkg ## Prebuilt APK on every USB phone: install (APK= or build output or release/) + grant + prep + launch
	@command -v adb >/dev/null || { echo "ERROR: adb not found (sudo apt install adb, or Android platform-tools)."; exit 1; }
	@$(DEVMESH) install $(if $(APK),--apk "$(APK)")
	@$(DEVMESH) grant
	@$(DEVMESH) prep
	@$(DEVMESH) launch
	@echo "Next: phone 1 'Start a new horde', phone 2 'Scan QR to join'. Dashboard URLs: make dashboard"

_pkg:
	@test -n "$(PKG)" || { echo "ERROR: applicationId not found in $(APP_DIR)/android/app/build.gradle.kts"; exit 1; }

doctor: _pkg ## flutter doctor, adb devices, model/Android/ABI/battery/Wi-Fi/app per phone
	@$(DEVMESH) doctor

models: $(MODEL) $(FACE_MODEL) ## Download the models (EfficientDet-Lite0 4.4 MB, MobileFaceNet 4 MB; build time only)

$(MODEL):
	@mkdir -p $(dir $(MODEL))
	curl -fL --retry 3 -o $@ "$(MODEL_URL)"

$(FACE_MODEL):
	@mkdir -p $(dir $(FACE_MODEL))
	curl -fL --retry 3 -o $@.zip "$(FACE_MODEL_URL)"
	unzip -p $@.zip '*/face_recognizer.tflite' > $@ && rm $@.zip

webapp: ## Flutter web build packed into the APK; every phone serves it at /app/ (iPhone Commander)
	cd $(APP_DIR) && flutter build web --release --no-web-resources-cdn --base-href /app/
	python3 tools/pack_webapp.py

build: $(MODEL) $(FACE_MODEL) webapp ## Demo-flavor release APKs, one per ABI (direct SOS SMS; sideload)
	cd $(APP_DIR) && flutter build apk --release --split-per-abi --flavor demo

build-store: $(MODEL) $(FACE_MODEL) webapp ## Store-flavor release APKs (no SEND_SMS; Gateway opens a pre-filled SMS)
	cd $(APP_DIR) && flutter build apk --release --split-per-abi --flavor store

keystore: ## One time: release signing key outside the repo + gitignored android/key.properties (back both up)
	@python3 tools/release.py keystore

store: $(MODEL) $(FACE_MODEL) webapp ## Play Store kit: signed store-flavor AAB + split APKs -> store/build/ with SHA256SUMS
	cd $(APP_DIR) && flutter build apk --release --split-per-abi --flavor store && flutter build appbundle --release --flavor store
	@python3 tools/release.py pack --flavor store

release: build ## Signed per-ABI release APKs -> release/ with SHA256SUMS + SIZES.md (refuses debug-signed APKs)
	@python3 tools/release.py pack

devices: ## Find every drone: Android phones (adb), ESP32 boards (USB serial), Raspberry Pi (ssh, PI=<host>)
	@python3 tools/devices.py devices $(if $(PI),--pi "$(PI)")

deploy: _pkg ## Deploy to each found device: APK to phones, flash the ESP32, Python drone + service to the Pi (ONLY=android,esp32,pi; JOIN= for the Pi)
	@python3 tools/devices.py deploy $(if $(PI),--pi "$(PI)") $(if $(ONLY),--only "$(ONLY)")

esp32-config: ## Write the ESP32's gitignored config.h: JOIN='<join string>' SSID=<wifi> PASS=<password> [NAME=...]
	@python3 tools/devices.py esp32-config --ssid "$(SSID)" $(if $(NAME),--name "$(NAME)")

esp32-test: ## Check the ESP32 lite drone's protocol code against the shared vectors (host g++)
	@python3 tests/esp32/run_host_test.py

install: _pkg ## Install the APK matching each phone's ABI (APK=<file or folder>; else build output, else release/)
	@$(DEVMESH) install $(if $(APK),--apk "$(APK)")

grant: _pkg ## Grant every runtime permission the app declares (camera, mic, location...)
	@$(DEVMESH) grant

prep: _pkg ## Keep screen on while on USB + exempt app from battery optimisation
	@$(DEVMESH) prep

onboard: _pkg ## Fresh phone in one command: build + install + grant + prep + launch
	@$(MAKE) --no-print-directory build
	@$(DEVMESH) install
	@$(DEVMESH) grant
	@$(DEVMESH) prep
	@$(DEVMESH) launch

launch: _pkg ## Start the app
	@$(DEVMESH) launch

stop: _pkg ## Force-stop the app
	@$(DEVMESH) stop

logs: _pkg ## Follow logcat tag "HordeOS" (+ crashes); needs DEV= with >1 phone
	@$(DEVMESH) logs

wifi-adb: _pkg ## Switch phones to ADB over Wi-Fi (port 5555) so they can be unplugged
	@$(DEVMESH) wifi-adb

ips: _pkg ## Each phone's Wi-Fi IPv4
	@$(DEVMESH) ips

dashboard: _pkg ## Dashboard URL http://<ip>:7700 for every phone drone
	@$(DEVMESH) dashboard

mirror: _pkg ## scrcpy window of one phone (DEV=)
	@$(DEVMESH) mirror

record: _pkg ## scrcpy recording to recordings/<model>-<timestamp>.mp4 (DEV=)
	@$(DEVMESH) record

failover-test: _pkg ## Kill the leader phone, time new leader, log metrics/failover.csv (RUNS=5, WATCH=url)
	@python3 tools/devmesh.py --pkg "$(PKG)" failover-test --runs $(RUNS) $(if $(WATCH),--watch "$(WATCH)")

torture: _pkg ## Phones: 20 leader kills + 10 leaves + 10 handoffs with Sweep running; asserts one leader, no flip-back, failover < 3.5 s, tasks moved, no duplicate Findings (demo build)
	@$(DEVMESH) torture $(if $(KILLS),--kills $(KILLS)) $(if $(LEAVES),--leaves $(LEAVES)) $(if $(HANDOFFS),--handoffs $(HANDOFFS))

seek-calibrate: _pkg ## Seek threshold from data: PHOTO=face.jpg (record) or FROM=metrics/seek_calibration_*.json; APPLY=1 writes missions/seek.yaml
	@$(DEVMESH) seek-calibrate $(if $(PHOTO),--photo "$(PHOTO)") $(if $(FROM),--from "$(FROM)") $(if $(APPLY),--apply)

sweep-calibrate: _pkg ## Sweep person threshold: record empty scene + person (SECONDS=30) or FROM=metrics/sweep_calibration_*.json; APPLY=1 writes missions/sweep.yaml
	@$(DEVMESH) sweep-calibrate $(if $(SECONDS),--seconds $(SECONDS)) $(if $(FROM),--from "$(FROM)") $(if $(APPLY),--apply)

web-check: ## Web Console (iPhone build) in headless Chrome: join by invite link, press a Finding action, leader must record it (MISSION=sweep)
	@drone_py/.venv/bin/python tools/web_check.py $(if $(MISSION),--mission $(MISSION))

demo-reset: _pkg ## Demo from scratch with the DEMO profile (D20): A73 pinned Leader+Brain, J7 Max Eyes, J7 Prime Gateway, Oppo SOS phone; checklist (BROWSER=J7 Prime)
	@$(DEVMESH) demo-reset $(if $(BROWSER),--browser "$(BROWSER)")

soak: _pkg ## Soak test: every 30 s per phone memory, battery, temp, alive, fps, drops, errors -> metrics/soak.csv + summary (MINUTES=30)
	@$(DEVMESH) soak --minutes $(MINUTES)

virtual: venv ## N Python virtual drones joining a real horde (N=3; JOIN='hordeos://...' or the saved horde). Laptop-only demo: make try
	cd $(PY_DIR) && .venv/bin/python -m hordeos_drone --virtual $(N) $(if $(JOIN),--join "$(JOIN)")

test: venv ## Every unit test: Python, Dart analyzer + Flutter tests, ESP32 host test (g++)
	cd $(PY_DIR) && .venv/bin/pytest -q
	cd $(APP_DIR) && flutter analyze && flutter test
	@if command -v g++ >/dev/null; then python3 tests/esp32/run_host_test.py; else echo "SKIP esp32 host test: no g++"; fi

clean: ## Remove build outputs and caches (keeps recordings/ and metrics/)
	cd $(APP_DIR) && flutter clean
	find $(PY_DIR) tools tests -name __pycache__ -type d -prune -exec rm -rf {} +
	rm -rf $(PY_DIR)/.pytest_cache

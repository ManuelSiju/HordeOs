// HordeOS lite drone for an ESP32 (item 17): water sensor + siren, Watch mission.
//
// What it does (DEVELOPMENT_NOTES.md section 4, "lite"):
//  - joins the horde Wi-Fi, signs every message with the mesh key (HMAC-SHA256),
//    checks every message it receives (sig, mesh, replay window, term);
//  - UDP beacon on 7701 every second (broadcast + unicast to the leader) with its
//    manifest: tools water.level + siren, platform esp32, never leader-eligible;
//  - WebSocket to the leader's /ws: hello, 1 Hz heartbeat listing its running tasks;
//  - runs the water.level task the leader gives it: reads the sensor once a
//    second and reports {"dets":[["water", level %, 0,0,0,0]]}; the Watch rule
//    turns >= 70 % into a "Water rising" Finding;
//  - siren: sounds for 10 s when someone presses "Sound siren" on a Watch Finding
//    (it sees the Finding's status in the leader's state).
// It never plans, never leads, never stores anything.
//
// Build: Arduino IDE or arduino-cli, board "ESP32 Dev Module", library
// "WebSockets" by Markus Sattler. Copy config.h.example to config.h first
// (config.h is gitignored: it holds the Wi-Fi password and the mesh key).

#include <Preferences.h>
#include <WebSocketsClient.h>
#include <WiFi.h>
#include <WiFiUdp.h>

#include "config.h"
#include "protocol.h"

using namespace hordeos;

static const uint16_t kUdpPort = 7701;
static uint8_t meshKey[32];
static std::string mesh, myId;
static uint32_t bootCount = 0, msgN = 0;
static int64_t term = 0;
static std::string leader;
static IPAddress leaderIp;
static uint16_t leaderPort = 0;
static uint32_t leaderHeardMs = 0;
static ReplayGuard replay;
static WiFiUDP udp;
static WebSocketsClient ws;
static bool wsUp = false;
static IPAddress wsIp;
static uint16_t wsPort = 0;

// Running task (at most one water.level task per drone).
static std::string taskId;
static int64_t taskAttempt = 0;
static uint32_t lastReadMs = 0;
static int lastLevel = 0;
static std::string sirenDone;  // Finding ids already sounded for
static uint32_t sirenUntil = 0;

static int64_t nextSeq() { return int64_t(bootCount) * 4294967296LL + int64_t(++msgN); }  // D6, no shifts

static std::string sealMsg(const char* type, const Value& body) {
  return seal(meshKey, 32, mesh, myId, nextSeq(), type, term, body);
}

static int hexVal(char c) { return c <= '9' ? c - '0' : (c | 32) - 'a' + 10; }

static Value manifest() {
  Value tools = Value::arr();
  tools.push(Value::str("water.level")).push(Value::str("siren"));
  Value hw = Value::obj();
  hw.set("ram_gb", Value::integer(0)).set("cores", Value::integer(2)).set("camera", Value::boolean(false))
      .set("mic", Value::boolean(false)).set("gps", Value::boolean(false));
  Value consent = Value::obj();  // nothing personal to lend; the owner flashed it for this job
  for (const char* k : {"camera", "mic", "location", "compute", "internet", "share_frames"}) consent.set(k, Value::boolean(false));
  Value m = Value::obj();
  m.set("id", Value::str(myId)).set("name", Value::str(DRONE_NAME)).set("platform", Value::str("esp32"))
      .set("v", Value::integer(1)).set("tools", tools).set("hw", hw).set("live", Value::obj())
      .set("consent", consent).set("leader_eligible", Value::boolean(false));
  return m;
}

static Value live() {
  Value l = Value::obj();
  l.set("battery", Value::integer(100)).set("charging", Value::boolean(true))  // mains / USB powered
      .set("thermal", Value::str("none")).set("load_pct", Value::integer(0)).set("link", Value::integer(60))
      .set("still", Value::boolean(true)).set("screen_off", Value::boolean(true))
      .set("water_pct", Value::integer(lastLevel));
  return l;
}

static int readLevel() {
  // Analog water sensor: 0..4095 -> 0..100 % (calibrate WATER_DRY / WATER_WET in config.h).
  long raw = analogRead(WATER_PIN);
  long pct = (raw - WATER_DRY) * 100 / (WATER_WET - WATER_DRY);
  return int(pct < 0 ? 0 : pct > 100 ? 100 : pct);
}

// ------------------------------------------------------------------ receiving
static bool accept(const std::string& raw, const char* channel, Value& env) {
  Opened o = openWire(meshKey, 32, mesh, raw);
  if (!o.drop.empty()) {
    if (o.drop != "mesh") Serial.printf("[security] dropped %s message: %s\n", channel, o.drop.c_str());
    return false;
  }
  std::string from = o.env.getStr("from");
  std::string type = o.env.getStr("type");
  if (from == myId) return false;
  if (!replay.accept(from, o.env.getInt("seq"))) { Serial.printf("[security] replay from %s\n", from.c_str()); return false; }
  int64_t t = o.env.getInt("term");
  if (t < term && type != "beacon" && type != "hello") return false;  // D7
  env = o.env;
  return true;
}

static void learnLeader(const Value& env, IPAddress ip, uint16_t port) {
  // Never a candidate: follow the highest term we hear and whoever it names.
  const Value* body = env.get("body");
  int64_t t = env.getInt("term");
  std::string from = env.getStr("from");
  std::string named = body ? body->getStr("leader") : "";
  if (t > term || (t == term && leader.empty() && !named.empty())) {
    term = t;
    if (!named.empty() && named != leader) {
      leader = named;
      Serial.printf("[election] leader is %s, term %lld\n", leader.c_str(), (long long)term);
    }
  }
  if (!leader.empty() && from == leader && port > 0) {
    leaderIp = ip;
    leaderPort = port;
    leaderHeardMs = millis();
  }
}

static void runTasks(const Value& state) {
  // Which water.level task is ours (state task table)? Stop if it moved or ended.
  std::string id;
  int64_t attempt = 0;
  const Value* tasks = state.get("tasks");
  if (state.get("mission") && state.get("mission")->kind == Value::Obj && tasks && tasks->kind == Value::Arr) {
    for (const Value& t : tasks->a) {
      std::string st = t.getStr("status");
      if (t.getStr("assigned") == myId && t.getStr("tool") == "water.level" && (st == "assigned" || st == "running")) {
        id = t.getStr("id");
        attempt = t.getInt("attempt");
      }
    }
  }
  if (id != taskId || attempt != taskAttempt) {
    if (!taskId.empty()) Serial.printf("[task] %s water.level stopped here\n", taskId.c_str());
    taskId = id;
    taskAttempt = attempt;
    if (!id.empty()) {
      Value ack = Value::obj();
      ack.set("id", Value::str(id)).set("attempt", Value::integer(attempt));
      std::string w = sealMsg("task.ack", ack);
      ws.sendTXT(w.c_str(), w.size());
      Serial.printf("[task] %s water.level running here (attempt %lld)\n", id.c_str(), (long long)attempt);
    }
  }
  // Siren: a Watch Finding whose status is the "siren" action.
  const Value* fs = state.get("findings");
  if (fs && fs->kind == Value::Arr) {
    for (const Value& f : fs->a) {
      std::string fid = f.getStr("id");
      if (f.getStr("status") == "siren" && sirenDone.find("|" + fid + "|") == std::string::npos) {
        sirenDone += "|" + fid + "|";
        sirenUntil = millis() + 10000;
        Serial.printf("[siren] on for 10 s (%s)\n", fid.c_str());
      }
    }
  }
}

static void onWs(WStype_t type, uint8_t* payload, size_t length) {
  if (type == WStype_CONNECTED) {
    wsUp = true;
    Value hello = Value::obj();
    hello.set("manifest", manifest()).set("port", Value::integer(0)).set("uptime_s", Value::integer(millis() / 1000));
    std::string w = sealMsg("hello", hello);
    ws.sendTXT(w.c_str(), w.size());
    Serial.println("[link] connected to the leader");
  } else if (type == WStype_DISCONNECTED) {
    wsUp = false;
  } else if (type == WStype_TEXT) {
    Value env;
    if (!accept(std::string(reinterpret_cast<char*>(payload), length), "ws", env)) return;
    std::string t = env.getStr("type");
    const Value* body = env.get("body");
    if (!body) return;
    if (t == "state" && env.getStr("from") == leader) {
      leaderHeardMs = millis();
      runTasks(*body);
    } else if (t == "task.assign" && env.getStr("from") == leader && body->getStr("tool") == "water.level") {
      Value st = Value::obj();
      Value arr = Value::arr();
      arr.push(*body);
      st.set("mission", Value::obj()).set("tasks", arr);
      runTasks(st);
    }
  }
}

// ---------------------------------------------------------------------- setup
void setup() {
  Serial.begin(115200);
  pinMode(SIREN_PIN, OUTPUT);
  digitalWrite(SIREN_PIN, LOW);
  const char* hex = MESH_KEY_HEX;
  for (int i = 0; i < 32; i++) meshKey[i] = uint8_t(hexVal(hex[2 * i]) << 4 | hexVal(hex[2 * i + 1]));
  mesh = meshId(meshKey, 32);

  // Identity and boot counter survive restarts (seq never repeats, D6).
  Preferences prefs;
  prefs.begin("hordeos", false);
  String id = prefs.getString("id", "");
  if (id.length() != 36) {
    char buf[37];
    uint32_t r[4] = {esp_random(), esp_random(), esp_random(), esp_random()};
    snprintf(buf, sizeof(buf), "%08x-%04x-4%03x-%04x-%04x%08x", r[0], r[1] >> 16, r[1] & 0xfff,
             (r[2] >> 16 & 0x3fff) | 0x8000, r[2] & 0xffff, r[3]);
    id = buf;
    prefs.putString("id", id);
  }
  bootCount = prefs.getUInt("boot", 0) + 1;
  prefs.putUInt("boot", bootCount);
  prefs.end();
  myId = id.c_str();

  WiFi.mode(WIFI_STA);
  WiFi.begin(WIFI_SSID, WIFI_PASS);
  Serial.printf("HordeOS lite drone %s, mesh %s, joining %s\n", myId.c_str(), mesh.c_str(), WIFI_SSID);
  while (WiFi.status() != WL_CONNECTED) delay(250);
  Serial.printf("Wi-Fi up: %s\n", WiFi.localIP().toString().c_str());
  udp.begin(kUdpPort);
  ws.onEvent(onWs);
  ws.setReconnectInterval(2000);
}

// ----------------------------------------------------------------------- loop
static uint32_t lastBeaconMs = 0, lastBeatMs = 0;

void loop() {
  ws.loop();
  uint32_t now = millis();

  // Receive beacons (learn term, leader and its address).
  int n = udp.parsePacket();
  if (n > 0 && n < 4096) {
    std::string raw(n, '\0');
    udp.read(reinterpret_cast<uint8_t*>(&raw[0]), n);
    Value env;
    if (accept(raw, "udp", env) && env.getStr("type") == "beacon") {
      const Value* body = env.get("body");
      learnLeader(env, udp.remoteIP(), body ? uint16_t(body->getInt("port")) : 0);
    }
  }

  // Follow the leader: (re)connect when it changes, drop it after 5 s of silence.
  if (leaderPort && (leaderIp != wsIp || leaderPort != wsPort)) {
    ws.disconnect();
    ws.begin(leaderIp.toString(), leaderPort, "/ws");
    wsIp = leaderIp;
    wsPort = leaderPort;
  }
  if (leaderPort && now - leaderHeardMs > 5000) {
    leader = "";
    leaderPort = 0;
    taskId = "";
  }

  if (now - lastBeaconMs >= 1000) {
    lastBeaconMs = now;
    Value body = Value::obj();
    Value man = manifest();
    man.set("live", live());
    body.set("manifest", man).set("port", Value::integer(0)).set("leader", Value::str(leader))
        .set("uptime_s", Value::integer(now / 1000));
    std::string w = sealMsg("beacon", body);
    udp.beginPacket(IPAddress(255, 255, 255, 255), kUdpPort);
    udp.write(reinterpret_cast<const uint8_t*>(w.data()), w.size());
    udp.endPacket();
    if (leaderPort) {  // unicast too: some phones drop broadcast (D10)
      udp.beginPacket(leaderIp, kUdpPort);
      udp.write(reinterpret_cast<const uint8_t*>(w.data()), w.size());
      udp.endPacket();
    }
  }

  if (wsUp && now - lastBeatMs >= 1000) {
    lastBeatMs = now;
    Value tasks = Value::arr();
    if (!taskId.empty()) {
      Value pair = Value::arr();
      pair.push(Value::str(taskId)).push(Value::integer(taskAttempt));
      tasks.push(pair);
    }
    Value hb = Value::obj();
    hb.set("live", live()).set("uptime_s", Value::integer(now / 1000)).set("tasks", tasks);
    std::string w = sealMsg("heartbeat", hb);
    ws.sendTXT(w.c_str(), w.size());
  }

  if (now - lastReadMs >= 1000) {
    lastReadMs = now;
    lastLevel = readLevel();
    if (wsUp && !taskId.empty()) {
      Value det = Value::arr();
      det.push(Value::str("water")).push(Value::integer(lastLevel));
      for (int k = 0; k < 4; k++) det.push(Value::integer(0));
      Value dets = Value::arr();
      dets.push(det);
      Value result = Value::obj();
      result.set("dets", dets).set("camera", Value::str(myId));
      Value msg = Value::obj();
      msg.set("id", Value::str(taskId)).set("attempt", Value::integer(taskAttempt)).set("result", result);
      std::string w = sealMsg("task.result", msg);
      ws.sendTXT(w.c_str(), w.size());
    }
  }

  digitalWrite(SIREN_PIN, now < sirenUntil ? HIGH : LOW);
}

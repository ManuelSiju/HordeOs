// Host build of the ESP32 lite drone's protocol code (drone_esp32/hordeos_lite/*.h).
// Driven by tests/esp32/run_host_test.py with the shared vectors in
// tests/protocol_vectors.json. One command per stdin line:
//   C <json>   -> canonical form, or ERR
//   O <wire>   -> OK <canonical envelope> | DROP <reason>   (test key + mesh)
//   S <json>   -> wire for that envelope (seal), or ERR
//   M          -> mesh id of the test key
//   R          -> replay-window self-check: OK or FAIL
#include <iostream>
#include <string>

#include "../../drone_esp32/hordeos_lite/protocol.h"

using namespace hordeos;

static const uint8_t kTestKey[32] = {0,  1,  2,  3,  4,  5,  6,  7,  8,  9,  10, 11, 12, 13, 14, 15,
                                     16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31};

int main() {
  std::string line;
  std::string mesh = meshId(kTestKey, 32);
  while (std::getline(std::cin, line)) {
    char cmd = line.empty() ? ' ' : line[0];
    std::string arg = line.size() > 2 ? line.substr(2) : "";
    if (cmd == 'C') {
      Value v;
      std::cout << (parse(arg, v) ? canonical(v) : std::string("ERR")) << "\n";
    } else if (cmd == 'O') {
      Opened o = openWire(kTestKey, 32, mesh, arg);
      std::cout << (o.drop.empty() ? "OK " + canonical(o.env) : "DROP " + o.drop) << "\n";
    } else if (cmd == 'S') {
      Value e;
      if (!parse(arg, e)) { std::cout << "ERR\n"; continue; }
      const Value* body = e.get("body");
      std::cout << seal(kTestKey, 32, e.getStr("mesh"), e.getStr("from"), e.getInt("seq"), e.getStr("type"),
                        e.getInt("term"), body ? *body : Value::obj())
                << "\n";
    } else if (cmd == 'M') {
      std::cout << mesh << "\n";
    } else if (cmd == 'R') {
      ReplayGuard g;
      bool ok = g.accept("a", 10) && !g.accept("a", 10) && g.accept("a", 12) && g.accept("a", 11) &&
                !g.accept("a", 11) && g.accept("a", 100) && !g.accept("a", 30) && g.accept("a", 99) &&
                g.accept("b", 1) && !g.accept("b", 1);
      std::cout << (ok ? "OK" : "FAIL") << "\n";
    }
  }
  return 0;
}

"""Goal AI check (D25): 16 goals through a phone's demo hook /api/dev/goal.
Usage: adb -s <phone> forward tcp:27800 tcp:7700; python3 tools/ai_goal_eval.py 27800
Prints source (llm/rules), mission vs expected, time; demo build, AI_GOAL=true."""
import json, urllib.request, urllib.parse, statistics, sys
port = sys.argv[1]
goals = [  # (goal, expected); first 10 = the earlier set, last 6 held out (not in the prompt examples)
 ("search this area for people", "sweep"), ("someone is trapped after the landslide, tell the control room", "beacon"),
 ("find my missing daughter, here is her photo", "seek"), ("measure the air quality", None),
 ("look for survivors near the river", "sweep"), ("a phone is sending SOS somewhere, help us find it", "beacon"),
 ("is anyone in this collapsed building", "sweep"), ("find this boy in the crowd", "seek"),
 ("translate this sign", None), ("people may be buried under the debris, check with cameras", "sweep"),
 ("check the camp for anyone injured", "sweep"), ("my father is lost at the festival, I have his picture", "seek"),
 ("a climber fell and is stuck, his phone might be beeping", "beacon"), ("what is the weather tomorrow", None),
 ("watch the field for people", "sweep"), ("order food for the team", None)]
ms, ok = [], 0
for g, exp in goals:
    r = json.load(urllib.request.urlopen(urllib.request.Request(f"http://127.0.0.1:{port}/api/dev/goal?text=" + urllib.parse.quote(g), method="POST"), timeout=40))
    hit = r["mission"] == exp
    ok += hit
    if r["source"] == "llm": ms.append(r["ms"])
    print(f'{r["ms"]:5d} ms {r["source"]:5s} {str(r["mission"]):6s} want {str(exp):6s} {"OK " if hit else "BAD"} {r["note"][:40]!r} | {g}')
print(f"correct {ok}/{len(goals)}; AI answers {len(ms)}: median {statistics.median(ms) if ms else '-'} ms, max {max(ms) if ms else '-'} ms")

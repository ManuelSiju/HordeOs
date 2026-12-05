"""Unit tests for scores and pure election rules."""

from hordeos_drone.election import Candidate, better, eligible, expected_winner, judge_claim
from hordeos_drone.scores import brain_score, leader_score, s_energy, s_uptime


def cand(i, battery=80, charging=False, uptime=600, platform="android", link=80, load=0, **kw):
    return Candidate(id=f"{i:08d}", name=f"d{i}", platform=platform, uptime_s=uptime,
                     live={"battery": battery, "charging": charging, "link": link, "load_pct": load,
                           "thermal": "none", "infer_ms": 200}, **kw)


def test_energy():
    assert s_energy({"charging": True, "battery": 5}) == 1000
    assert s_energy({"battery": 14}) == 0
    assert s_energy({"battery": 15}) == 150
    assert s_energy({"battery": 82}) == 820


def test_uptime_minute_steps():
    assert s_uptime(59) == 0 and s_uptime(60) == 100 and s_uptime(10_000) == 1000


def test_leader_score_formula():
    # D22: 0.35*energy 1000 + 0.25*spec (500 + 500 + 100)//3 + 0.15*thermal 1000 + 0.15*link 800
    #      + 0.10*idle (500 still, + 500 screen off)
    assert leader_score({"charging": True, "link": 80, "load_pct": 0}, 600) == 711
    assert leader_score({"charging": True, "link": 80, "load_pct": 0, "still": True}, 600) == 761
    assert brain_score({"charging": True, "link": 80, "load_pct": 0, "infer_ms": 100, "thermal": "none"}) == 880
    # D22 brain stability: lying still with the screen off adds 0.10 of 1000
    assert brain_score({"charging": True, "link": 80, "load_pct": 0, "infer_ms": 100, "thermal": "none", "still": True, "screen_off": True}) == 980


def test_eligibility():
    assert eligible(cand(1))
    assert not eligible(cand(1, battery=20))
    assert eligible(cand(1, battery=5, charging=True))
    assert not eligible(cand(1, platform="esp32"))
    assert not eligible(cand(1, platform="web"))
    assert not eligible(cand(1, leader_eligible=False))


def test_expected_winner_and_tie_break():
    a, b, c = cand(3, battery=60), cand(2, battery=90), cand(1, battery=90)
    assert expected_winner([a, b, c]).id == c.id   # tie on score -> lower UUID
    assert better(c, b) and not better(b, c)
    assert expected_winner([cand(1, platform="web")]) is None


def test_judge_claim():
    best, ok, weak = cand(1, charging=True), cand(2, battery=95), cand(3, battery=40)
    pool = [best, ok, weak]
    assert judge_claim(best, pool, None, False)[0]
    assert not judge_claim(weak, pool, None, False)[0]
    # within tolerance of the expected winner -> accepted (views may differ slightly)
    close = cand(4, battery=99)
    assert judge_claim(close, [close, cand(5, battery=100)], None, False)[0]
    # healthy leader: claim must beat it by > 0.2 (minus tolerance)
    leader = cand(6, battery=70)
    assert not judge_claim(ok, pool + [leader], leader, True)[0]
    assert judge_claim(best, pool + [cand(7, battery=30, uptime=0)], cand(7, battery=30, uptime=0), True)[0]


def test_all_low_battery_still_elects_a_leader():
    # Nobody has > 20 % or a charger: the best platform-ok drone leads anyway.
    low = [cand(1, battery=18), cand(2, battery=12), cand(3, battery=50, platform="esp32")]
    assert not any(eligible(c) for c in low[:2])
    assert expected_winner(low).id == "00000001"
    # As soon as one drone can lead normally, the fallback is off.
    assert expected_winner(low + [cand(4, battery=60)]).id == "00000004"


def test_d20_small_ram_and_throttled_phones_do_not_lead():
    base = {"battery": 90, "charging": True, "thermal": "none"}
    big = Candidate(id="b", live={**base, "ram_gb": 8})
    small = Candidate(id="a", live={**base, "ram_gb": 2})
    hot = Candidate(id="c", live={**base, "ram_gb": 8, "thermal": "moderate"})
    unknown = Candidate(id="d", live=dict(base))  # no ram_gb reported: not held against it
    assert eligible(big) and not eligible(small) and not eligible(hot) and eligible(unknown)
    assert expected_winner([small, big]).id == "b"
    # Nobody eligible (all small or hot): the best platform-ok drone still leads.
    assert expected_winner([small, hot]) is not None


def test_d20_pinned_phone_wins():
    plain = Candidate(id="a", live={"battery": 100, "charging": True, "still": True, "screen_off": True})
    pinned = Candidate(id="b", live={"battery": 40, "pinned": True})
    assert expected_winner([plain, pinned]).id == "b"
    assert leader_score(pinned.live, 0) >= 2000


def test_d22_scoring_config_and_parts():
    from hordeos_drone.scores import CONFIG, s_hands, s_heat, s_spec
    assert CONFIG["leader"] == {"energy": 35, "spec": 25, "thermal": 15, "link": 15, "idle": 10}
    assert CONFIG["hysteresis_s"] == 10 and CONFIG["preempt_margin"] == 200
    assert s_spec({"ram_gb": 8, "cores": 8, "infer_ms": 100}) == 1000
    assert s_heat({"temp_dc": 420}) == 300
    assert s_heat({"temp_dc": 300, "thermal": "moderate"}) == 500
    assert s_hands({"still": True, "screen_off": True}) == 1000
    table = Candidate(id="b", live={"charging": True, "still": True, "screen_off": True})
    hand = Candidate(id="a", live={"charging": True})
    assert expected_winner([hand, table]).id == "b"

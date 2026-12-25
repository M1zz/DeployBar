"""햇빛바라기 — 앱의 캡처 도구가 실행 인자로 넣는 예시 기록을 앱 설정에 넣는다. (앱 폴더에서 부른다)"""
import datetime as dt, json, os, subprocess, sys
sys.path.insert(0, "scripts")
import capture_screenshots as c
def put(key, *value): subprocess.run(["xcrun", "simctl", "spawn", os.environ["DEVICE"], "defaults", "write", c.BUNDLE, key, *value], check=True)
raw = lambda obj: json.dumps(obj, ensure_ascii=False, separators=(",", ":")).encode().hex()
put("sunlight_records_v2", "-data", raw(c.records(os.environ["SHOT_LANG"])))
put("sunflower_health", "-data", raw({"currentEnergy": c.ENERGY, "lastUpdateTime": c.ts(dt.datetime.now(dt.timezone.utc)), "decayRatePerHour": 2.5}))

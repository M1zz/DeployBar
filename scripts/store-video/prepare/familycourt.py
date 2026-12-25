"""우리집 가정법원 — 앱의 캡처 도구에 있는 예시 재판을 앱 문서 폴더에 넣는다. (앱 폴더에서 부른다)"""
import json, os, pathlib, sys
sys.path.insert(0, "scripts")
import capture_raw_screenshots as c
tr = c.tr      # 앱의 번역 키가 "%lld민사%lld호" 에서 "%@민사%@호" 로 바뀌었다
c.tr = lambda key, lang: tr(key if key in c.CATALOG else key.replace("%lld", "%@"), lang)
docs = pathlib.Path(os.environ["DATA"]) / "Documents"
docs.mkdir(parents=True, exist_ok=True)
(docs / "familycourt.json").write_text(json.dumps(c.demo_state(os.environ["SHOT_LANG"]), ensure_ascii=False), encoding="utf-8")

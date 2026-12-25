"""밑줄 — 예시 서재와 책장 사진을 만든다. (앱 폴더에서 부른다)"""
import json, os, pathlib, sys
sys.path.insert(0, "scripts")
import capture_screenshots as c
lang = os.environ["SHOT_LANG"]
box = pathlib.Path("/tmp/store-video-underline") / lang
box.mkdir(parents=True, exist_ok=True)
seed = json.loads((c.SEED / f"{lang}.json").read_text(encoding="utf-8"))
(box / "seed.json").write_text(json.dumps(seed, ensure_ascii=False), encoding="utf-8")
if not (box / "page_photo.png").exists(): c.render_page(lang, seed, box / "page_photo.png")

"""팔랑북 — 앱의 견본 그림을 넣되, 재생하면 끝까지 움직이게 모든 장을 그려 둔다. (앱 폴더에서 부른다)"""
import os, pathlib, sys
sys.path.insert(0, "scripts")
import make_sample_projects as m
docs = pathlib.Path(os.environ["DATA"]) / "Documents"
docs.mkdir(parents=True, exist_ok=True)
for work in m.WORKS: m.build({**work, "frame": m.FRAMES - 1}, docs)

"""Validate the live classroom catalog and all editor bindings before publication."""
from datetime import datetime
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
URL = re.compile(
    r"https://(?:(?:www\.)?bilibili\.com/video/(?:BV[A-Za-z0-9]{10}|av[0-9]+)/?(?:\?[pt]=[0-9]+(?:&[pt]=[0-9]+)?)?"
    r"|(?:www\.)?youtube\.com/watch\?v=[A-Za-z0-9_-]{11}(?:&t=[0-9]+s?)?"
    r"|youtu\.be/[A-Za-z0-9_-]{11}(?:\?t=[0-9]+s?)?)"
)


def bindings():
    assigned = {}
    for path in (ROOT / "Gui").rglob("*"):
        if path.suffix.lower() != ".ahk":
            continue
        text = path.read_text(encoding="utf-8-sig")
        calls = re.findall(r"(?:BindCmdEditorChrome|Classroom\.Bind)\(this\.ui,\s*([^,\n)]+)", text)
        if len(calls) != len(re.findall(r"XAMLHost\.Add(?:Cmd|Macro)TitleBar\(", text)):
            raise ValueError(f"Missing video binding in {path}")
        for expression in calls:
            if expression == "this.VideoTopic":
                expression = " ".join(re.findall(r"^\s*VideoTopic := (\d+)", text, re.M))
            topics = re.findall(r"\b[1-9]\d{4}\b", expression)
            if not topics:
                raise ValueError(f"Missing topic ID in {path}")
            for topic in map(int, topics):
                if topic in assigned:
                    raise ValueError(f"Duplicate topic {topic}: {path}, {assigned[topic]}")
                assigned[topic] = path
    return assigned


def valid_label(value):
    return isinstance(value, str) and value.strip() and len(value) <= 180 and not re.search(r"[\x00-\x1f]", value)


def check():
    path = ROOT / "Common/VideoCatalog.json"
    data = json.loads(path.read_text(encoding="utf-8"))
    if (path.stat().st_size > 2**21 or type(data["schema"]) is not int or data["schema"] != 1
            or not isinstance(data["categories"], list) or not isinstance(data["videos"], list)):
        raise ValueError("Invalid catalog size or schema")
    if type(data["revision"]) is not int or data["revision"] < 1:
        raise ValueError("Invalid catalog revision")
    cats, ids, primary = set(), set(), set()
    for category in data["categories"]:
        key = category["id"]
        if type(key) is not int or key < 1 or key in cats or not valid_label(category["name"]):
            raise ValueError(f"Invalid category {key}")
        cats.add(key)
    if not set(range(1, 7)) <= cats:
        raise ValueError("Missing built-in category")
    for row in data["videos"]:
        key, url = row["id"], row["url"]
        if (type(key) is not int or not 10000 <= key <= 99999 or key in ids
                or type(row["category"]) is not int or row["category"] not in cats):
            raise ValueError(f"Invalid video or category {key}")
        ids.add(key)
        if not isinstance(url, str) or len(url) > 512 or (url and not URL.fullmatch(url)):
            raise ValueError(f"Invalid video URL for {key}")
        duration, published = row["duration"], row["publishedOn"]
        if not isinstance(duration, str) or not isinstance(published, str):
            raise ValueError(f"Invalid metadata for {key}")
        if url or duration or published:
            if not re.fullmatch(r"(?:[0-9]{2}:)?[0-5][0-9]:[0-5][0-9]", duration) or not re.search("[1-9]", duration):
                raise ValueError(f"Invalid duration for {key}")
            try:
                stamp = datetime.strptime(published, "%Y-%m-%d")
                if stamp.year < 1601 or stamp.strftime("%Y-%m-%d") != published:
                    raise ValueError(published)
            except ValueError as exc:
                raise ValueError(f"Invalid publishedOn for {key}") from exc
        if not valid_label(row["title"]):
            raise ValueError(f"Invalid title for {key}")
        if not isinstance(row["primaryTopics"], list) or not isinstance(row["relatedTopics"], list):
            raise ValueError(f"Expected topic lists for {key}")
        topics = row["primaryTopics"] + row["relatedTopics"]
        if len(set(topics)) != len(topics) or any(type(t) is not int or not 10000 <= t <= 99999 for t in topics):
            raise ValueError(f"Invalid topics for {key}")
        primary.update(row["primaryTopics"])
    assigned = bindings()
    missing = assigned.keys() - primary
    if missing:
        raise ValueError(f"Missing catalog topics: {sorted(missing)}")
    print(f"OK: {len(assigned)} topics, {len(cats)} categories, {len(ids)} videos including placeholders")


if __name__ == "__main__":
    check()

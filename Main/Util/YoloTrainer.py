"""Local YOLO training worker. The window reads atomic progress snapshots."""
import hashlib
import json
import math
import os
from pathlib import Path
import random
import subprocess
import sys
import time
import urllib.request

WORK = Path(__file__).resolve().parent
STATE = WORK / "progress.json"
WEIGHT_SHA = "9b09cc8bf347f0fc8a5f7657480587f25db09b34bf33b0652110fb03a8ad4fef"
PACKAGES = ["ultralytics==8.4.244", "torch==2.11.0", "torchvision==0.26.0",
            "onnx==1.23.2", "onnxruntime==1.32.0"]


def progress(stage, percent, **fields):
    tmp = STATE.with_suffix(".tmp")
    tmp.write_text(json.dumps(dict(stage=stage, percent=percent, **fields)), encoding="utf-8")
    for attempt in range(20):
        try:
            tmp.replace(STATE)
            return
        except PermissionError:
            if attempt == 19:
                raise
            time.sleep(0.025)


def check_cancel():
    if (WORK / "cancel").exists():
        raise InterruptedError()


def run(args, *, installing=False):
    check_cancel()
    with subprocess.Popen(args, cwd=WORK, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                          stderr=subprocess.PIPE, creationflags=subprocess.CREATE_NO_WINDOW) as child:
        while True:
            try:
                _, stderr = child.communicate(timeout=0.25 if installing else None)
                break
            except subprocess.TimeoutExpired:
                if not (WORK / "cancel").exists() or child.poll() is not None:
                    continue
                # On Windows the venv launcher may have spawned a second Python process.
                taskkill = Path(os.environ["SystemRoot"]) / "System32" / "taskkill.exe"
                subprocess.run([taskkill, "/PID", str(child.pid), "/T", "/F"],
                               stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                               stderr=subprocess.DEVNULL, creationflags=subprocess.CREATE_NO_WINDOW)
                if child.poll() is None:
                    child.kill()
                child.communicate()
                raise InterruptedError()
    check_cancel()
    if child.returncode:
        detail = stderr.decode("utf-8", "replace").strip().splitlines()
        raise RuntimeError(detail[-1] if detail else f"exit code {child.returncode}")


def packages_ready(env):
    from importlib.metadata import version, PackageNotFoundError

    try:
        return (Path(sys.prefix).resolve() == env.resolve()
                and (3, 12) <= sys.version_info[:2] <= (3, 14) and sys.maxsize > 2**32
                and not (env / ".installing").exists()
                and all(version(package) == required for package, required in
                        (spec.split("==") for spec in PACKAGES)))
    except PackageNotFoundError:
        return False


def weights_ready(path):
    return path.is_file() and hashlib.sha256(path.read_bytes()).hexdigest() == WEIGHT_SHA


def prepare(cache):
    env = cache / "venv"
    python = env / "Scripts/python.exe"
    if not packages_ready(env):
        progress("install", 2)
        if Path(sys.prefix).resolve() != env.resolve():
            run([sys.executable, "-I", "-m", "venv", str(env)], installing=True)
        elif not (env / "Lib/site-packages/pip/__main__.py").is_file():
            # A cancelled venv bootstrap can leave python.exe without pip.
            run([python, "-I", "-m", "ensurepip", "--upgrade"], installing=True)
        marker = env / ".installing"
        retry = ["--force-reinstall"] if marker.exists() else []
        marker.touch()
        run([python, "-I", "-m", "pip", "install", "--disable-pip-version-check",
             "--only-binary=:all:", "--no-input", *retry, *PACKAGES], installing=True)
        marker.unlink()
    progress("weights", 5)
    weights = cache / "yolo26n.pt"
    if not weights_ready(weights):
        tmp = WORK / "download.pt"
        url = "https://github.com/ultralytics/assets/releases/download/v8.4.0/yolo26n.pt"
        with urllib.request.urlopen(url, timeout=45) as response, tmp.open("wb") as out:
            while chunk := response.read(262144):
                check_cancel()
                out.write(chunk)
        if hashlib.sha256(tmp.read_bytes()).hexdigest() != WEIGHT_SHA:
            raise ValueError("yolo26n.pt SHA-256")
        tmp.replace(weights)
    run([python, "-I", "-X", "utf8", __file__, "--train"])


def sample_stamp(image, label):
    # Match FileStamp() in the Windows UI. Preserve 100 ns precision for quick edits.
    def stamp(path):
        stat = path.stat()
        ticks = stat.st_mtime_ns // 100 + 116444736000000000
        return f"{ticks}|{stat.st_size >> 32}|{stat.st_size & 0xffffffff}"
    return stamp(image) + ":" + stamp(label)


def dataset(project, sources=None):
    from PIL import Image

    # One source image can have annotations in several target directories.
    samples = {}
    names = []
    for folder in sorted(project.iterdir(), key=lambda p: p.name.casefold()):
        if folder.name.lower() == ".models" or not folder.is_dir() or folder.is_symlink() or folder.is_junction():
            continue
        cls = len(names)
        for image in sorted(folder.iterdir()):
            check_cancel()
            if image.suffix.lower() not in {".jpg", ".jpeg", ".png", ".bmp"} or not image.is_file() or image.is_symlink():
                continue
            label = Path(str(image) + ".json")
            if not label.is_file() or label.is_symlink():
                continue
            stamp = sample_stamp(image, label)
            boxes = json.loads(label.read_text(encoding="utf-8-sig"))
            if boxes == []:
                continue
            if not isinstance(boxes, list) or any(not isinstance(b, list) or len(b) != 4 for b in boxes):
                raise ValueError(label.name)
            digest = hashlib.sha256(image.read_bytes()).digest()
            if digest not in samples:
                with Image.open(image) as im:
                    # Keep raw pixel orientation, matching the GDI+ annotation canvas.
                    dest = WORK / f"{len(samples)}.png"
                    im.convert("RGB").save(dest)
                    samples[digest] = (dest, im.width, im.height, set())
            dest, w, h, labels = samples[digest]
            if sources is not None:
                sources.setdefault(dest.name, []).append((cls, image.name, stamp, boxes))
            if cls == len(names):
                names.append(folder.name)
            for left, top, right, bottom in boxes:
                if (any(type(x) not in (int, float) for x in (left, top, right, bottom))
                        or not (0 <= left < right <= w and 0 <= top < bottom <= h)):
                    raise ValueError(label.name)
                labels.add((cls, (left+right)/(2*w), (top+bottom)/(2*h), (right-left)/w, (bottom-top)/h))
    if not samples:
        return None

    # Reserve a validation subset only when every class stays represented in training.
    rows = list(samples.values())
    random.Random(42).shuffle(rows)
    remaining = [0] * len(names)
    for _, _, _, labels in rows:
        for cls in {box[0] for box in labels}:
            remaining[cls] += 1
    # Spread the holdout across classes before filling the remaining 20% budget.
    validation = [0] * len(names)
    reserved = set()
    quota = [n // 5 for n in remaining]
    for fill in (False, True):
        for path, _, _, labels in rows:
            if len(reserved) >= len(rows) // 5:
                break
            classes = {box[0] for box in labels}
            if path in reserved or any(remaining[c] <= 1 for c in classes):
                continue
            if not fill and not any(validation[c] < quota[c] for c in classes):
                continue
            reserved.add(path)
            for c in classes:
                remaining[c] -= 1
                validation[c] += 1
    nval = len(reserved)
    for path, _, _, labels in rows:
        check_cancel()
        split = "val" if path in reserved else "train"
        dest = WORK / "images" / split / path.name
        txt = WORK / "labels" / split / path.with_suffix(".txt").name
        dest.parent.mkdir(parents=True, exist_ok=True)
        txt.parent.mkdir(parents=True, exist_ok=True)
        path.replace(dest)
        txt.write_text("".join(" ".join(map(str, box)) + "\n" for box in sorted(labels)), encoding="ascii")
    config = WORK / "dataset.yaml"
    config.write_text(json.dumps({"path": WORK.as_posix(), "train": "images/train",
                                  "val": "images/val" if nval else "images/train",
                                  "names": names}, ensure_ascii=False), encoding="utf-8")
    targets = [dict(name=name, train=remaining[i], val=validation[i]) for i, name in enumerate(names)]
    return config, names, dict(train=len(rows) - nval, val=nval, targets=targets)


def collect_scores(report, metrics):
    """Use the exported checkpoint's final validation, never the training-set fallback."""
    if not report["val"]:
        return
    box = metrics.box
    for row, cls in enumerate(box.ap_class_index):
        target = report["targets"][int(cls)]
        if target["val"] < 2 or metrics.nt_per_image[cls] != target["val"]:
            continue
        precision, recall, ap50, _ = box.class_result(row)
        if all(math.isfinite(v) and 0 <= v <= 1 for v in (ap50, precision, recall)):
            target.update(ap50=float(ap50), precision=float(precision), recall=float(recall))
    if all("ap50" in t for t in report["targets"]):
        report["map50"] = float(box.map50)


def box_iou(a, b):
    overlap = (max(0, min(a[2], b[2]) - max(a[0], b[0])) *
               max(0, min(a[3], b[3]) - max(a[1], b[1])))
    return overlap / ((a[2]-a[0])*(a[3]-a[1]) + (b[2]-b[0])*(b[3]-b[1]) - overlap)


def score_image(boxes, predictions):
    # Match each prediction and annotation at most once, highest confidence first.
    unused = set(range(len(boxes)))
    overlaps = []
    for pred in sorted(predictions, key=lambda p: -p[4]):
        if not unused:
            break
        iou, index = max((box_iou(pred, boxes[i]), i) for i in unused)
        if iou >= 0.5:
            unused.remove(index)
            overlaps.append(iou)
    tp = len(overlaps)
    f1 = 2 * tp / (len(boxes) + len(predictions))
    mean = sum(overlaps) / tp if tp else 0
    return dict(score=round(60 * f1 + 40 * mean), tp=tp, fn=len(unused),
                iou=round(mean, 6), predictions=predictions)


def evaluate_samples(model, sources, scores, device):
    images = [[] for _ in scores["targets"]]
    for index, (filename, references) in enumerate(sources.items()):
        check_cancel()
        path = WORK / "images" / "train" / filename
        validation = not path.exists()
        if validation:
            path = WORK / "images" / "val" / filename
        # Use the same lossless, orientation-normalized copy as the training loader.
        result = model.predict(str(path), imgsz=640, conf=0.4, device=device, verbose=False, save=False)[0]
        predictions = {}
        for x1, y1, x2, y2, conf, cls in result.boxes.data.tolist():
            # Clipping to the image and rounding can collapse boxes in the padded area.
            if not all(math.isfinite(v) for v in (x1, y1, x2, y2, conf, cls)):
                continue
            box = [round(v, 4) for v in (x1, y1, x2, y2, conf)]
            if not (0 <= box[0] < box[2] and 0 <= box[1] < box[3] and 0 <= conf <= 1):
                continue
            predictions.setdefault(int(cls), []).append(box)
        for cls, name, stamp, boxes in references:
            record = score_image(boxes, predictions.get(cls, []))
            images[cls].append(dict(file=name, stamp=stamp, validation=validation, **record))
        percent = 92 + (index + 1) * 5 // len(sources)
        if index == 0 or percent != 92 + index * 5 // len(sources):
            progress("evaluate", percent)
    for target, samples in zip(scores["targets"], images):
        target["samples"] = samples


def train(job, cache):
    progress("dataset", 8)
    sources = {}
    data = dataset(Path(job["project"]), sources)
    if not data:
        progress("error", 0, at="empty", error="")
        return
    config, names, scores = data
    count = scores["train"]
    progress("load", 12)
    import torch
    import onnx
    from ultralytics import YOLO, settings

    settings.update({"sync": False})
    torch.set_num_threads(min(8, os.cpu_count() or 1))
    model = YOLO(str(cache / "yolo26n.pt"))
    batch = 0

    def report(trainer):
        nonlocal batch
        check_cancel()
        batch += 1
        batches = len(trainer.train_loader)
        fraction = batch / (trainer.epochs * batches)
        progress("train", min(92, 15 + int(fraction * 77)), epoch=trainer.epoch + 1, epochs=trainer.epochs)

    model.add_callback("on_train_batch_end", report)
    check_cancel()
    device = 0 if torch.cuda.is_available() else "cpu"
    model.train(data=str(config), epochs=job["epochs"], imgsz=640, batch=min(4, count),
                project=str(WORK), name="run", exist_ok=True, workers=0, device=device,
                plots=False, verbose=False, amp=False, fliplr=0, mosaic=0, close_mosaic=0, val=False)
    check_cancel()
    collect_scores(scores, model.trainer.validator.metrics)
    progress("export", 92)
    best = model.trainer.best
    trained = YOLO(str(best if best.exists() else model.trainer.last))
    path = trained.export(format="onnx", imgsz=640, opset=17, dynamic=False, simplify=False, device="cpu")
    graph = onnx.load(path)
    onnx.checker.check_model(graph)
    check_cancel()
    # Strip machine-local paths and keep class names exactly as entered in RMT.
    for entry in graph.metadata_props:
        if entry.key == "names":
            entry.value = str(dict(enumerate(names)))
        elif entry.key == "description":
            entry.value = "RMT YOLO26n"
    onnx.save(graph, WORK / "model.onnx")
    progress("evaluate", 92)
    try:
        evaluate_samples(trained, sources, scores, device)
    except InterruptedError:
        raise
    except Exception as error:
        # Keep the completed ONNX and validation report even if prediction fails.
        progress("ready", 98, names=names, scores=scores, evaluation_error=str(error)[:400])
        return
    progress("ready", 98, names=names, scores=scores)


if __name__ == "__main__":
    os.chdir(WORK)
    os.environ.update(YOLO_OFFLINE="true", YOLO_AUTOINSTALL="false", YOLO_VERBOSE="false",
                      YOLO_CONFIG_DIR=str(WORK / "config"), PYTHONUTF8="1")
    if "--check" in sys.argv:
        root = Path(sys.argv[-1])
        sys.exit(0 if packages_ready(root / "venv") and weights_ready(root / "yolo26n.pt") else 1)
    try:
        job = json.loads((WORK / "job.json").read_text(encoding="utf-8-sig"))
        cache = Path(job["cache"])
        if "--train" in sys.argv:
            train(job, cache)
        else:
            prepare(cache)
    except InterruptedError:
        progress("cancel", 0)
    except Exception as error:
        stage = json.loads(STATE.read_text(encoding="utf-8"))["stage"] if STATE.exists() else "install"
        progress("error", 0, at=stage, error=str(error)[:400])

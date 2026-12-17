"""Local YOLO training worker. The window reads atomic progress snapshots."""
import hashlib
import json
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


def dataset(project):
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
            _, w, h, labels = samples[digest]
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
    nval = 0
    for path, _, _, labels in rows:
        check_cancel()
        classes = {box[0] for box in labels}
        split = "train"
        if nval < len(rows)//5 and all(remaining[c] > 1 for c in classes):
            split = "val"
            nval += 1
            for c in classes:
                remaining[c] -= 1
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
    return config, names, len(rows)-nval


def train(job, cache):
    progress("dataset", 8)
    data = dataset(Path(job["project"]))
    if not data:
        progress("error", 0, at="empty", error="")
        return
    config, names, count = data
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
    model.train(data=str(config), epochs=job["epochs"], imgsz=640, batch=min(4, count),
                project=str(WORK), name="run", exist_ok=True, workers=0, device=0 if torch.cuda.is_available() else "cpu",
                plots=False, verbose=False, amp=False, fliplr=0, mosaic=0, close_mosaic=0, val=False)
    check_cancel()
    progress("export", 94)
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
    progress("ready", 98, names=names)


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

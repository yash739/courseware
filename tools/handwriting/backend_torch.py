"""The reader's two models on PyTorch and Hugging Face transformers, for where Apple's MLX isn't there (Windows, Linux).
transcribe.py uses it; the CPU does the work, or an NVIDIA graphics card when there's one that can.

    backend_torch.py fetch           downloads the two models beside this file (setup.ps1 runs it)
    backend_torch.py test <folder>   reads one small made-up page from start to finish and checks what came out
"""

import json, os, subprocess, sys, threading
from pathlib import Path

HERE = Path(__file__).resolve().parent
MODELS = HERE / "models"
# name on huggingface.co, the exact version, where it's kept
GLM = ("zai-org/GLM-OCR", "2e85a62840ccac27daa451df36c736c4636b8628", MODELS / "GLM-OCR")
LAYOUT = (
    "PaddlePaddle/PP-DocLayoutV3_safetensors",
    "e4f489dc536556fc1be02b973ba06756e0d4a2ac",
    MODELS / "PP-DocLayoutV3",
)
BYTES = 2_791_000_000  # both together, for the progress bar


def memory():
    """How much memory the PC has, in bytes."""
    if os.name != "nt":
        return os.sysconf("SC_PAGE_SIZE") * os.sysconf("SC_PHYS_PAGES")
    import ctypes

    class Status(ctypes.Structure):
        _fields_ = [("size", ctypes.c_ulong), ("load", ctypes.c_ulong)] + [
            (n, ctypes.c_ulonglong) for n in ("total", "free", "paging", "paging_free", "virtual", "virtual_free", "more")
        ]

    s = Status()
    s.size = ctypes.sizeof(s)
    ctypes.windll.kernel32.GlobalMemoryStatusEx(ctypes.byref(s))
    return s.total


def graphics(torch):
    """Whether there's a graphics card that can really do this: enough memory, and one this PyTorch knows how to drive."""
    if os.environ.get("COURSEWARE_CPU"):
        return False
    try:
        if not torch.cuda.is_available() or torch.cuda.get_device_properties(0).total_memory < 5.5e9:
            return False
        x = torch.ones(8, 8, device="cuda")
        (x @ x).sum().item()
        return True
    except Exception:
        return False


class Layout:
    """PP-DocLayoutV3: what is where on a page, and the order to read it in. Answers like the MLX version does."""

    def __init__(self, torch, device):
        from transformers import AutoImageProcessor, AutoModelForObjectDetection

        self.torch, self.device = torch, device
        self.processor = AutoImageProcessor.from_pretrained(LAYOUT[2])
        self.model = AutoModelForObjectDetection.from_pretrained(LAYOUT[2]).to(device).eval()

    def detect(self, im, conf=0.5):
        """Boxes as [y0, x0, y1, x1] in thousandths of the page, each with its label, score and place in the order."""
        torch = self.torch
        inputs = self.processor(images=im.convert("RGB"), return_tensors="pt").to(self.device)
        with torch.inference_mode():
            out = self.model(**inputs)
        best, labels = out.logits[0].float().sigmoid().max(-1)
        keep = (best > conf).nonzero().flatten()
        if not len(keep):
            return []
        # each pair of boxes votes on which comes first
        s = out.order_logits[0][keep][:, keep].float().sigmoid()
        sequence = (s.triu(1).sum(0) + (1 - s.T).tril(-1).sum(0)).argsort().tolist()
        rank = [0] * len(sequence)
        for r, at in enumerate(sequence):
            rank[at] = r + 1
        names = self.model.config.id2label
        found = []
        for j, q in enumerate(keep.tolist()):
            cx, cy, w, h = out.pred_boxes[0][q].tolist()
            box = [cy - h / 2, cx - w / 2, cy + h / 2, cx + w / 2]
            found.append(
                dict(
                    bbox=[min(1000.0, max(0.0, v * 1000)) for v in box],
                    label=names[int(labels[q])],
                    reading_order=rank[j],
                    score=float(best[q]),
                )
            )
        return found


class Reader:
    """GLM-OCR: the words, formulas and tables in a picture."""

    def __init__(self, torch, device, say):
        from transformers import AutoProcessor, GlmOcrForConditionalGeneration

        self.torch, self.device, self.say = torch, device, say
        if device == "cuda":
            kind = torch.bfloat16 if torch.cuda.is_bf16_supported() else torch.float32
        else:  # full precision is much the quicker on most processors, but needs the room
            kind = torch.float32 if memory() > 12e9 else torch.bfloat16
        self.processor = AutoProcessor.from_pretrained(GLM[2])
        self.model = GlmOcrForConditionalGeneration.from_pretrained(GLM[2], dtype=kind).to(device).eval()

    def once(self, im, kind):
        messages = [
            {
                "role": "user",
                "content": [{"type": "image", "image": im}, {"type": "text", "text": f"{kind} Recognition:"}],
            }
        ]
        inputs = self.processor.apply_chat_template(
            messages, tokenize=True, add_generation_prompt=True, return_dict=True, return_tensors="pt"
        ).to(self.device)
        inputs.pop("token_type_ids", None)
        with self.torch.inference_mode():
            out = self.model.generate(**inputs, max_new_tokens=4096, do_sample=False)
        return self.processor.decode(out[0][inputs["input_ids"].shape[1] :], skip_special_tokens=True)

    def ask(self, im, kind):
        try:
            return self.once(im.convert("RGB"), kind)
        except self.torch.cuda.OutOfMemoryError:
            pass  # outside the handler, what was half done can be let go of
        self.say("note The graphics card didn't have enough memory, so the processor did some of the reading.")
        self.device = "cpu"
        self.model.to("cpu").float()
        self.torch.cuda.empty_cache()
        return self.once(im.convert("RGB"), kind)


def load(say):
    """(layout, ask), which is what transcribe.py reads pages with."""
    if not all((m[2] / "model.safetensors").is_file() for m in (GLM, LAYOUT)):
        raise RuntimeError("The reader's models aren't here yet. Run its setup again.")
    import torch
    from transformers.utils import logging

    logging.set_verbosity_error()
    logging.disable_progress_bar()
    device = "cuda" if graphics(torch) else "cpu"
    say("status", f"Loading the reader ({'graphics card' if device == 'cuda' else 'processor'})")
    return Layout(torch, device), Reader(torch, device, say).ask


def fetch():
    """Downloads both models, saying how far it has got."""
    for k in ("HF_HUB_OFFLINE", "TRANSFORMERS_OFFLINE"):
        os.environ.pop(k, None)
    os.environ.update(HF_HOME=str(MODELS / ".hub"), HF_HUB_DISABLE_SYMLINKS_WARNING="1", HF_HUB_DISABLE_TELEMETRY="1")
    from huggingface_hub import snapshot_download

    done = threading.Event()

    def watch():
        while not done.wait(2):
            try:
                have = sum(f.stat().st_size for m in (LAYOUT, GLM) for f in m[2].rglob("*") if f.is_file())
                print(f"progress {min(0.99, have / BYTES):.3f}", flush=True)
            except OSError:  # a file was renamed while it was being counted
                pass

    threading.Thread(target=watch, daemon=True).start()
    try:
        for name, revision, folder in (LAYOUT, GLM):
            snapshot_download(
                name, revision=revision, local_dir=folder, allow_patterns=["*.json", "*.jinja", "*.safetensors"]
            )
    finally:
        done.set()
    print("progress 1", flush=True)


def test(folder):
    """One small page through transcribe.py, as the app would run it. Returns whether the words came out."""
    from PIL import Image, ImageDraw, ImageFont

    folder = Path(folder).resolve()
    folder.mkdir(parents=True, exist_ok=True)
    page = Image.new("RGB", (900, 600), "white")
    draw = ImageDraw.Draw(page)
    draw.text((60, 60), "Reading Test", font=ImageFont.load_default(size=52), fill="black")
    for i, line in enumerate(("The quick brown fox jumps over", "the lazy dog near the river.")):
        draw.text((60, 180 + 70 * i), line, font=ImageFont.load_default(size=40), fill="black")
    page.save(folder / "page.png")
    asked = dict(dir=str(folder), title="Test", sub="", format="md", pages=[str(folder / "page.png")], figures=True)
    (folder / "Test.md.new").unlink(missing_ok=True)
    run = subprocess.run(
        [sys.executable, "-X", "utf8", str(HERE / "transcribe.py"), "read", json.dumps(asked)],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        env=dict(os.environ, TELL="1", COURSEWARE_BACKEND="torch", PYTHONDONTWRITEBYTECODE="1"),
        timeout=1800,
    )
    print(run.stdout)
    made = folder / "Test.md.new"
    text = made.read_text(encoding="utf-8") if made.is_file() else ""
    print("---- what was read ----")
    print(text)
    words = [w for w in ("reading test", "quick brown fox", "lazy dog") if w not in " ".join(text.lower().split())]
    if run.returncode or "done" not in run.stdout.splitlines() or words:
        print(run.stderr[-4000:])
        print("FAILED" + (f": missing {', '.join(words)}" if words else ""))
        return False
    print("PASSED")
    return True


if __name__ == "__main__":
    if os.name == "nt":
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    a = sys.argv[1:]
    try:
        if a == ["fetch"]:
            fetch()
        elif a[:1] == ["test"] and len(a) == 2:
            sys.exit(0 if test(a[1]) else 1)
        else:
            sys.exit(__doc__)
    except Exception as e:
        print("error", f"{type(e).__name__}: {e}", flush=True)
        sys.exit(1)

"""Restore local trip benchmark images from the recorded public originals on macOS."""
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parent
(root / "images").mkdir(exist_ok=True)
for row in json.loads((root / "manifest.json").read_text()):
    target = root / "images" / (row["image"] + ".jpg")
    if target.exists() and hashlib.sha256(target.read_bytes()).hexdigest() == row["sha256"]:
        continue
    with tempfile.TemporaryDirectory() as directory:
        original = Path(directory) / "original"
        subprocess.run(["curl", "-fLsS", row["imageURL"], "-o", original], check=True)
        result = original
        if row.get("resized"):
            result = Path(directory) / "scaled.jpg"
            subprocess.run(["sips", "-s", "format", "jpeg", "-Z", "1600", original, "--out", result], check=True)
        data = result.read_bytes()
        if hashlib.sha256(data).hexdigest() != row["sha256"]:
            raise SystemExit(f"Image checksum differs for {target.name}")
        target.write_bytes(data)

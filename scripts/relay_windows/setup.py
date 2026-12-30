"""Windows-only setup. Keep the Python environment out of the web build."""

from pathlib import Path
import os
import subprocess
import venv

folder = Path(__file__).resolve().parent
env = folder.parents[1] / "work/relay-windows/venv"
python = env / "Scripts/python.exe"
if not python.exists():
    venv.create(env, with_pip=True)
subprocess.run([python, "-m", "pip", "install", "-r", folder / "requirements.txt"], check=True)
os.environ.setdefault("HF_HUB_DOWNLOAD_TIMEOUT", "150")
subprocess.run([python, "-B", folder / "models.py"], check=True)

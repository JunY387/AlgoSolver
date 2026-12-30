"""Rebuild the English prompts for Relay's local, single-user practice page."""
from pathlib import Path
import subprocess
import wave

root = Path(__file__).resolve().parents[1]
clips = {
    "Limit": "Assume each user can send at most one hundred requests per minute.",
    "Race": "What happens if two requests arrive at exactly the same time?",
    "Function": "Write a Python function that returns the first repeated number in a list.",
    "Change": "Change the function so it returns the index of the second occurrence instead.",
    "Complexity": "What is the time and space complexity?",
    "Introduction": "Can you give me a brief introduction?",
    "Team": "Tell me about a time you disagreed with a teammate.",
    "Lesson": "What did you learn from that?",
    "Discuss": "The demo is on Friday, and the search results are still inconsistent. I think we should cut the scope.",
    "Invite": "I would love to hear your thoughts on this.",
}

if __name__ == "__main__":
    out = root / "Resources" / "PracticeClips"
    out.mkdir(exist_ok=True)
    for name, line in clips.items():
        path = out / (name + ".wav")
        subprocess.run(["/usr/bin/say", "-v", "Samantha", "-r", "157", "--file-format=WAVE",
                        "--data-format=LEI16@22050", "-o", str(path), line], check=True)
        with wave.open(str(path), "rb") as f:
            seconds = f.getnframes() / f.getframerate()
            if seconds < 1:
                raise ValueError(f"Missing speech for {name}")
            print(f"{name} {seconds:.1f}s")

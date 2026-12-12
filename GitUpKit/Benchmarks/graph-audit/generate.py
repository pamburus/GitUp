#!/usr/bin/env python3
"""Generate a seeded bare Git repository for compact-history layout tests."""
import argparse
import os
from pathlib import Path
import random
import subprocess
import tempfile


def generate(path, seed, commits, trunks, features, merge_rate, markers, tags, epoch):
    rng = random.Random(seed)
    names = ["main"] + [f"stable-{i}" for i in range(1, trunks)]
    names += [f"feature-{i}" for i in range(features)]
    tips = {}
    with tempfile.TemporaryFile(mode="w+b") as stream:
        def emit(s):
            stream.write((s + "\n").encode("ascii"))

        for i in range(1, commits + 1):
            if i <= len(names):
                name = names[i - 1]
            elif features and rng.random() < 0.35:
                name = rng.choice(names[trunks:])
            else:
                name = rng.choice(names[:trunks])
            base = tips.get(name)
            if i > 1 and base is None:
                base = tips[rng.choice(names[:min(i - 1, trunks)])]
            emit(f"commit refs/heads/{name}\nmark :{i}")
            emit(f"committer Fixture <fixture@example.invalid> {epoch+i*60} +0000")
            msg = f"{name} change {i}"
            emit(f"data {len(msg)}\n{msg}")
            if base is not None:
                emit(f"from :{base}")
                if len(tips) > 1 and rng.random() < merge_rate:
                    other = rng.choice(list(tips))
                    if tips[other] != base:
                        emit(f"merge :{tips[other]}")
            emit("")
            tips[name] = i
        for prefix, count in [("refs/remotes/origin/marker", markers), ("refs/tags/v", tags)]:
            for i, mark in enumerate(rng.sample(range(1, commits + 1), count)):
                emit(f"reset {prefix}-{i}\nfrom :{mark}\n")
        emit("done")
        stream.seek(0)
        # Publish only a completed archive. Never reuse an existing directory.
        path.parent.mkdir(parents=True, exist_ok=True)
        if path.exists():
            raise ValueError(f"destination exists: {path}")
        with tempfile.TemporaryDirectory(dir=path.parent) as scratch:
            repo = Path(scratch) / "history.git"
            subprocess.run(["git", "init", "-q", "--bare", "--object-format=sha1",
                            "--initial-branch=main", str(repo)], check=True)
            subprocess.run(["git", "-C", str(repo), "fast-import", "--quiet", "--done"],
                           stdin=stream, check=True)
            os.rename(repo, path)


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("destination", type=Path)
    for name, default in [("seed", 1), ("commits", 1500), ("trunks", 3), ("features", 40),
                          ("markers", 30), ("tags", 20), ("epoch", 1735689600)]:
        p.add_argument("--" + name, type=int, default=default)
    p.add_argument("--merge-rate", type=float, default=0.22)
    a = p.parse_args()
    if not (1 <= a.trunks <= a.commits and 0 <= a.features <= a.commits-a.trunks
            and 0 <= a.markers <= a.commits and 0 <= a.tags <= a.commits
            and 0 <= a.merge_rate <= 1 and a.epoch >= 0):
        p.error("invalid sizes, timestamp or merge probability")
    try:
        generate(a.destination, a.seed, a.commits, a.trunks, a.features, a.merge_rate,
                 a.markers, a.tags, a.epoch)
    except (ValueError, OSError, subprocess.CalledProcessError) as err:
        p.exit(1, f"{err}\n")

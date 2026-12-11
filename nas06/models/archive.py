"""Archive the Hugging Face models listed in models.txt into /models/<org>/<repo>.

Each archived model gets a .archive.json next to its files recording the requested revision,
the exact commit downloaded, file count, size and date. A model whose .archive.json matches
its models.txt line is skipped without contacting Hugging Face, so archived models survive
being removed upstream. Exits non-zero if any model failed, after trying all of them.
"""

import datetime
import fnmatch
import json
import os
import sys

from huggingface_hub import HfApi, snapshot_download

ROOT = "/models"
LIST = "/app/models.txt"
# Small files always fetched alongside an include filter: model card, license, configs.
EXTRAS = ["README.md", "LICENSE*", "*.json", "*.txt"]
# When a repo has safetensors weights, skip the same weights in older/duplicate formats
# (PyTorch pickles, TF/Flax, ONNX/OpenVINO exports, Meta's original/ checkpoints).
DUPLICATE_FORMATS = ["*.bin", "*.pt", "*.pth", "*.ckpt", "*.h5", "*.msgpack",
                     "original/*", "onnx/*", "openvino/*", "*.onnx", "*.onnx_data"]


def wanted(name, patterns, ignore):
    if patterns is not None and not any(fnmatch.fnmatch(name, p) for p in patterns):
        return False
    return not any(fnmatch.fnmatch(name, p) for p in ignore)


def parse(path):
    for n, raw in enumerate(open(path), 1):
        fields = raw.split("#", 1)[0].split()
        if fields:
            repo = fields[0]
            rev = fields[1] if len(fields) > 1 else "main"
            include = fields[2].split(",") if len(fields) > 2 else None
            yield n, repo, rev, include


def main():
    api = HfApi()
    failed = []
    for n, repo, rev, include in parse(LIST):
        dest = os.path.join(ROOT, repo)
        marker = os.path.join(dest, ".archive.json")
        spec = {"repo": repo, "revision": rev, "include": include}
        if os.path.exists(marker):
            done = json.load(open(marker))
            if all(done.get(k) == v for k, v in spec.items()):
                print(f"ok        {repo} ({done['commit'][:10]}, {done['bytes'] / 2**30:.1f} GiB)")
                continue
        try:
            info = api.model_info(repo, revision=rev, files_metadata=True)
            patterns = include + EXTRAS if include else None
            has_safetensors = any(s.rfilename.endswith(".safetensors") for s in info.siblings)
            ignore = DUPLICATE_FORMATS if (include is None and has_safetensors) else []
            files = [s for s in info.siblings if wanted(s.rfilename, patterns, ignore)]
            size = sum(s.size or 0 for s in files)
            st = os.statvfs(ROOT)
            free = st.f_bavail * st.f_frsize
            if size > free * 0.9:
                raise RuntimeError(f"needs {size / 2**30:.0f} GiB, only {free / 2**30:.0f} GiB free")
            print(f"download  {repo}@{info.sha[:10]}: {len(files)} files, {size / 2**30:.1f} GiB", flush=True)
            snapshot_download(repo, revision=info.sha, local_dir=dest,
                              allow_patterns=patterns, ignore_patterns=ignore or None, max_workers=8)
            record = {**spec, "commit": info.sha, "files": len(files), "bytes": size,
                      "downloaded": datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds")}
            with open(marker, "w") as f:
                json.dump(record, f, indent=1)
            print(f"done      {repo}", flush=True)
        except Exception as e:  # keep going; report at the end
            print(f"FAILED    {repo} (models.txt line {n}): {type(e).__name__}: {e}", file=sys.stderr, flush=True)
            failed.append(repo)
    if failed:
        print(f"{len(failed)} model(s) failed: {', '.join(failed)}", file=sys.stderr)
        sys.exit(1)
    print("all models archived")


if __name__ == "__main__":
    main()

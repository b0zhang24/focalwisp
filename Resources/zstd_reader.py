import contextlib
import os
import shutil
import subprocess


@contextlib.contextmanager
def open_log(path):
    if path.suffix == ".jsonl":
        with path.open("rb") as stream:
            yield stream
        return
    try:
        from compression import zstd
    except ImportError:
        zstd = None
    if zstd:
        with zstd.open(path, "rb") as stream:
            yield stream
        return

    search = os.environ.get("PATH", "") + ":/opt/homebrew/bin:/usr/local/bin"
    decoder = shutil.which("zstd", path=search)
    if decoder:
        command = [decoder, "-dc", "--", str(path)]
    else:
        node = shutil.which("node", path=search)
        if not node:
            raise OSError("No zstd decoder available for DeepSeek Harness")
        # dsh's Node runtime can decode the same frames on Python versions before 3.14.
        script = """const fs = require('node:fs'), z = require('node:zlib');
            require('node:stream').pipeline(fs.createReadStream(process.argv[1]),
              z.createZstdDecompress(), process.stdout, err => { if (err) process.exitCode = 1 });"""
        command = [node, "-e", script, str(path)]
    with subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL) as proc:
        try:
            yield proc.stdout
            if proc.stdout.peek(1) == b"" and proc.wait(timeout=2):
                raise OSError("Incomplete zstd session log")
        finally:
            proc.stdout.close()
            if proc.poll() is None:
                proc.kill()

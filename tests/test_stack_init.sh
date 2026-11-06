#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

python3 - "${ROOT_DIR}" <<'PY'
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

root = Path(sys.argv[1])
passed = 0
failed = 0

def check(description, condition):
    global passed, failed
    if condition:
        passed += 1
        print(f"ok {passed + failed} - {description}")
    else:
        failed += 1
        print(f"not ok {passed + failed} - {description}")

print("TAP version 14")
print("# Isolated stack initialization")
with tempfile.TemporaryDirectory() as temp:
    project = Path(temp)
    (project / "env").mkdir()
    shutil.copy(root / "stack-alpine.sh", project / "stack-alpine.sh")
    template = project / "env" / "template.env"
    shutil.copy(root / "env" / "template.env", template)
    local = project / "env" / ".env"
    env = os.environ.copy()
    env.pop("KOHA_ENV_FILE", None)
    env.pop("KOHA_CONTAINER_ENV_FILE", None)

    def run(*args, environment=env):
        return subprocess.run(
            ["bash", str(project / "stack-alpine.sh"), *args],
            env=environment, text=True, capture_output=True,
        )

    result = run("init")
    check("init creates the default file from the template",
          result.returncode == 0 and local.read_bytes() == template.read_bytes())
    check("init reports configuration guidance",
          "Environment file ready:" in result.stdout and "Edit this file" in result.stdout)
    check("init creates no other project resources",
          sorted(p.relative_to(project).as_posix() for p in project.rglob("*"))
          == ["env", "env/.env", "env/template.env", "stack-alpine.sh"])

    local.write_text("KOHA_IMAGE_MODE=prod\nKOHA_PASS=keep-existing\n")
    result = run("init")
    check("init preserves existing settings and does not require production TLS",
          result.returncode == 0 and local.read_text() == "KOHA_IMAGE_MODE=prod\nKOHA_PASS=keep-existing\n")
    result = run("init", "--image-mode", "prod")
    check("init rejects extra options without changing settings",
          result.returncode != 0 and local.read_text() == "KOHA_IMAGE_MODE=prod\nKOHA_PASS=keep-existing\n")

    custom = project / "custom.env"
    custom_env = dict(env, KOHA_ENV_FILE=str(custom))
    result = run("init", environment=custom_env)
    check("init reports a missing custom environment file without creating it",
          result.returncode != 0 and "not found" in result.stderr and not custom.exists())
    custom.write_text("CUSTOM=value\n")
    result = run("init", environment=custom_env)
    check("init accepts an existing custom environment file without changing it",
          result.returncode == 0 and custom.read_text() == "CUSTOM=value\n")

    local.unlink()
    template.unlink()
    result = run("init")
    check("init reports a missing template without creating an environment file",
          result.returncode != 0 and not local.exists())
    local.symlink_to(project / "missing-target")
    template.write_text("TEST=value\n")
    result = run("init")
    check("init refuses to overwrite a dangling symlink",
          result.returncode != 0 and local.is_symlink() and not (project / "missing-target").exists())

    local.unlink()
    result = run("--help")
    check("other commands retain automatic creation of the default file",
          result.returncode == 0 and local.read_bytes() == template.read_bytes())

print(f"1..{passed + failed}")
print(f"# Passed: {passed}  Failed: {failed}")
raise SystemExit(1 if failed else 0)
PY

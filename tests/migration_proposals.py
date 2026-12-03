"""Generate, compile and run a reviewed migration against pre-existing data."""

import os
from pathlib import Path
import subprocess
import sys
import tempfile
from uuid import uuid4


def build_fixture(valac, library, fixture, executable, *generated):
    build_dir = library.parent
    subprocess.run(
        [valac, f"--vapidir={build_dir}", "--pkg=valareborn", "--pkg=gio-2.0",
         "--pkg=libsoup-3.0", "-X", f"-I{build_dir}", "-X", f"-L{build_dir}",
         "-X", "-lvalareborn", "-X", "-lsqlite3", "-X", "-lpq", "-X", "-lcrypto",
         "-o", executable, fixture, *generated],
        cwd=executable.parent, check=True,
    )


def check_proposals(work, cli, fixture):
    def snapshot(variant):
        state = work / f"{variant}.snapshot"
        state.write_bytes(subprocess.check_output([fixture, "snapshot", variant], cwd=work))
        return state

    def propose(previous, current, output):
        return subprocess.run(
            [sys.executable, cli, "makemigrations", previous, current, "--version", "5", "--output", output],
            cwd=work, capture_output=True, text=True,
        )

    previous = snapshot("before")
    current = snapshot("after")
    baseline = previous.read_bytes()
    assert current.read_bytes() == snapshot("reverse").read_bytes()
    output = work / "migration_5.vala"
    result = propose(previous, previous, output)
    assert result.returncode == 0 and not output.exists(), result

    for variant, name in {"removed": "title", "renamed": "title", "type": "title",
                          "length": "title", "nullability": "project_id", "unsupported": "estimate",
                          "relation": "task_tags", "added-table": "other", "removed-table": "tags"}.items():
        result = propose(previous, snapshot(variant), output)
        assert result.returncode != 0 and name in result.stderr and not output.exists(), (variant, result)

    invalid = work / "invalid.snapshot"
    invalid.write_bytes(b"not a snapshot\n")
    result = propose(previous, invalid, output)
    assert result.returncode != 0 and not output.exists(), result

    result = propose(previous, current, previous)
    assert result.returncode != 0 and previous.read_bytes() == baseline, result
    result = propose(previous, current, output)
    assert result.returncode == 0, result
    copy = work / "copy.vala"
    result = propose(previous, current, copy)
    assert result.returncode == 0 and copy.read_bytes() == output.read_bytes(), result
    assert b"new Migration.schema (5," in output.read_bytes()
    assert previous.read_bytes() == baseline

    copy.write_text("Migration déjà relue\n", encoding="utf-8")
    result = propose(previous, current, copy)
    assert result.returncode != 0 and copy.read_text(encoding="utf-8") == "Migration déjà relue\n", result
    result = propose(previous, snapshot("multiple"), work / "multiple.vala")
    assert result.returncode == 0, result
    multiple = (work / "multiple.vala").read_text(encoding="utf-8")
    assert multiple.count("new SchemaOperation.") == 2 and multiple.index('"cost"') < multiple.index('"estimate"')
    return output


def main(valac, library, cli, fixture):
    with tempfile.TemporaryDirectory(prefix="valareborn-proposals-") as directory:
        work = Path(directory)
        snapshot_fixture = work / "snapshot-fixture"
        build_fixture(valac, library, fixture, snapshot_fixture)
        postgres = "VR_TEST_POSTGRES" in os.environ
        schema = "proposals_" + uuid4().hex
        try:
            subprocess.run([snapshot_fixture, "seed", schema], cwd=work, check=True)
            migration = check_proposals(work, cli, snapshot_fixture)
            upgraded_fixture = work / "upgraded-fixture"
            build_fixture(valac, library, fixture, upgraded_fixture, "-D", "GENERATED", migration)
            subprocess.run([upgraded_fixture, "apply", schema], cwd=work, check=True)
            subprocess.run([upgraded_fixture, "again", schema], cwd=work, check=True)
        finally:
            if postgres:
                subprocess.run([snapshot_fixture, "cleanup", schema], cwd=work, check=True)


if __name__ == "__main__":
    main(sys.argv[1], *(Path(path).resolve() for path in sys.argv[2:]))

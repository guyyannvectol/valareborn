"""Generate, compile and run a reviewed migration against pre-existing data."""

import os
from pathlib import Path
import shlex
import subprocess
import sys
import tempfile
from uuid import uuid4


BASELINE_V060 = (
    b"valareborn-model-snapshot\t1\n"
    b"table\tprojects\n"
    b"column\tprojects\tname\ttext\trequired\t200\n"
    b"table\ttags\n"
    b"column\ttags\tname\ttext\trequired\t200\n"
    b"table\ttasks\n"
    b"column\ttasks\tproject_id\tforeign_key\trequired\tprojects\n"
    b"column\ttasks\ttitle\ttext\trequired\t200\n"
    b"relation\ttask_tags\ttasks\ttags\n"
)


def build_fixture(compiler, fixture, executable, *generated):
    subprocess.run(
        [*compiler, "-o", executable, fixture, *generated],
        cwd=executable.parent, check=True,
    )


def check_proposals(work, cli, fixture):
    def snapshot(variant):
        state = work / f"{variant}.snapshot"
        state.write_bytes(subprocess.check_output([fixture, "snapshot", variant], cwd=work))
        return state

    def propose(previous, current, output):
        return subprocess.run(
            [*cli, "makemigrations", previous, current, "--version", "5", "--output", output],
            cwd=work, capture_output=True, text=True,
        )

    previous = work / "v0.6.0.snapshot"
    previous.write_bytes(BASELINE_V060)
    assert previous.read_bytes() == snapshot("before").read_bytes()
    current = snapshot("after")
    assert b"column\ttasks\tnotes\ttext\tnullable\t4\n" in current.read_bytes()
    assert current.read_bytes() == snapshot("reverse").read_bytes()
    output = work / "migration_5.vala"
    for unchanged in (previous, current):
        result = propose(unchanged, unchanged, output)
        assert result.returncode == 0 and not output.exists(), result

    for variant, name in {"removed": "title", "renamed": "title", "type": "title",
                          "length": "title", "nullability": "project_id", "unsupported": "estimate",
                          "required-text": "notes", "relation": "task_tags",
                          "added-table": "other", "removed-table": "tags"}.items():
        result = propose(previous, snapshot(variant), output)
        assert result.returncode != 0 and name in result.stderr and not output.exists(), (variant, result)

    # A supported addition to projects sorts before the changed length in tasks.
    changed_length = snapshot("optional-length")
    result = propose(current, changed_length, output)
    assert result.returncode != 0 and "longueur maximale modifiée : tasks.notes" in result.stderr, result
    assert not output.exists()

    invalid = work / "invalid.snapshot"
    for contents in (b"not a snapshot\n", current.read_bytes().replace(b"nullable\t4\n", b"nullable\t0\n")):
        invalid.write_bytes(contents)
        result = propose(previous, invalid, output)
        assert result.returncode != 0 and not output.exists(), result

    result = propose(previous, current, previous)
    assert result.returncode != 0 and previous.read_bytes() == BASELINE_V060, result
    result = propose(previous, current, output)
    assert result.returncode == 0, result
    copy = work / "copy.vala"
    result = propose(previous, snapshot("reverse"), copy)
    assert result.returncode == 0 and copy.read_bytes() == output.read_bytes(), result
    mixed = output.read_text(encoding="utf-8")
    integer_operation = 'new SchemaOperation.add_nullable_integer_column ("tasks", "estimate")'
    text_operation = 'new SchemaOperation.add_nullable_text_column ("tasks", "notes", 4)'
    assert "new Migration.schema (5," in mixed
    assert mixed.count("new SchemaOperation.") == 2 and mixed.index(integer_operation) < mixed.index(text_operation)
    assert previous.read_bytes() == BASELINE_V060

    copy.write_text("Migration déjà relue\n", encoding="utf-8")
    result = propose(previous, current, copy)
    assert result.returncode != 0 and copy.read_text(encoding="utf-8") == "Migration déjà relue\n", result
    result = propose(previous, snapshot("unsupported"), copy)
    assert result.returncode != 0 and "tasks.estimate" in result.stderr, result
    assert copy.read_text(encoding="utf-8") == "Migration déjà relue\n"
    result = propose(current, changed_length, copy)
    assert result.returncode != 0 and "tasks.notes" in result.stderr, result
    assert copy.read_text(encoding="utf-8") == "Migration déjà relue\n"

    for variant, operation in (("integer-only", integer_operation), ("text-only", text_operation)):
        isolated = work / f"{variant}.vala"
        result = propose(previous, snapshot(variant), isolated)
        assert result.returncode == 0, result
        proposed = isolated.read_text(encoding="utf-8")
        assert proposed.count("new SchemaOperation.") == 1 and operation in proposed

    result = propose(previous, snapshot("multiple"), work / "multiple.vala")
    assert result.returncode == 0, result
    multiple = (work / "multiple.vala").read_text(encoding="utf-8")
    assert multiple.count("new SchemaOperation.") == 3
    assert multiple.index('"cost"') < multiple.index('"estimate"') < multiple.index('"notes"')
    return output


def main(compiler, cli, fixture):
    with tempfile.TemporaryDirectory(prefix="valareborn-proposals-") as directory:
        work = Path(directory)
        snapshot_fixture = work / "snapshot-fixture"
        build_fixture(compiler, fixture, snapshot_fixture)
        postgres = "VR_TEST_POSTGRES" in os.environ
        schema = "proposals_" + uuid4().hex
        fresh_schema = "proposals_" + uuid4().hex
        try:
            migration = check_proposals(work, cli, snapshot_fixture)
            upgraded_fixture = work / "upgraded-fixture"
            build_fixture(compiler, fixture, upgraded_fixture, "-D", "GENERATED", migration)
            subprocess.run([snapshot_fixture, "seed", schema], cwd=work, check=True)
            subprocess.run([upgraded_fixture, "apply", schema], cwd=work, check=True)
            subprocess.run([upgraded_fixture, "again", schema], cwd=work, check=True)
            subprocess.run([upgraded_fixture, "fresh", fresh_schema], cwd=work, check=True)
        finally:
            if postgres:
                for test_schema in (schema, fresh_schema):
                    subprocess.run([snapshot_fixture, "cleanup", test_schema], cwd=work, check=True)


def compiler_command(valac, vapidir, flags):
    command = [valac, f"--vapidir={vapidir}", "--pkg=valareborn", "--pkg=gio-2.0", "--pkg=libsoup-3.0"]
    for flag in flags:
        command.extend(("-X", flag))
    return command


if __name__ == "__main__":
    if sys.argv[1:] == ["--installed"]:
        vapidir = subprocess.check_output(["pkg-config", "--variable=vapidir", "valareborn"], text=True).strip()
        flags = subprocess.check_output(["pkg-config", "--cflags", "--libs", "valareborn"], text=True)
        main(compiler_command("valac", vapidir, shlex.split(flags)), ["valareborn"],
             Path(__file__).with_suffix(".vala").resolve())
    else:
        library, cli, fixture = (Path(path).resolve() for path in sys.argv[2:])
        build_dir = library.parent
        flags = [f"-I{build_dir}", f"-L{build_dir}", "-lvalareborn", "-lsqlite3", "-lpq", "-lcrypto"]
        main(compiler_command(sys.argv[1], build_dir, flags), [sys.executable, cli], fixture)

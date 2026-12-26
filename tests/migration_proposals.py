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
BASELINE_V070 = BASELINE_V060.replace(
    b"table\ttasks\n",
    b"table\ttasks\ncolumn\ttasks\testimate\tinteger\tnullable\n"
    b"column\ttasks\tnotes\ttext\tnullable\t4\n",
)


def build_fixture(compiler, fixture, executable, *generated):
    subprocess.run(
        [*compiler, "-o", executable, fixture, *generated],
        cwd=executable.parent, check=True,
    )


def check_read_only_mode(work, cli):
    directory = work / "check-mode"
    directory.mkdir()
    files = {
        "previous.snapshot": BASELINE_V060,
        "equivalent.snapshot": BASELINE_V060.replace(b"snapshot\t1\n", b"snapshot\t2\n"),
        "changed.snapshot": BASELINE_V070,
        "renamed.snapshot": BASELINE_V060.replace(b"\ttitle\ttext\t", b"\tsummary\ttext\t"),
        "invalid.snapshot": b"not a snapshot\n",
        "migration.vala": b"Migration already reviewed\n",
    }
    for name, contents in files.items():
        (directory / name).write_bytes(contents)

    def run(current, *options):
        return subprocess.run([*cli, "makemigrations", "previous.snapshot", current, *options],
                              cwd=directory, capture_output=True, text=True)

    for equivalent in ("previous.snapshot", "equivalent.snapshot"):
        result = run(equivalent, "--check")
        assert result.returncode == 0 and not result.stdout and not result.stderr, result

    for current, options, message in (
        ("changed.snapshot", (), "une migration est nécessaire"),
        ("renamed.snapshot", ("--rename-column", "tasks.title:summary"), "une migration est nécessaire"),
        ("renamed.snapshot", (), "colonne supprimée : tasks.title"),
        ("invalid.snapshot", (), "format ou version d’instantané inconnu"),
        ("missing.snapshot", (), "missing.snapshot"),
    ):
        result = run(current, "--check", *options)
        assert result.returncode == 1 and message in result.stderr and not result.stdout, result

    for options, message in (
        (("--check", "--version", "5"), "--check est incompatible"),
        (("--check", "--output", "migration.vala"), "--check est incompatible"),
        (("--version", "5"), "--version et --output sont requis"),
        (("--output", "migration.vala"), "--version et --output sont requis"),
        ((), "--version et --output sont requis"),
    ):
        result = run("changed.snapshot", *options)
        assert result.returncode == 2 and message in result.stderr and not result.stdout, result

    assert {path.name: path.read_bytes() for path in directory.iterdir()} == files


def check_proposals(work, cli, fixture):
    def snapshot(variant):
        state = work / f"{variant}.snapshot"
        state.write_bytes(subprocess.check_output([fixture, "snapshot", variant], cwd=work))
        return state

    def propose(previous, current, output, *options, version=5):
        return subprocess.run(
            [*cli, "makemigrations", previous, current, "--version", str(version), "--output", output, *options],
            cwd=work, capture_output=True, text=True,
        )

    previous = work / "v0.6.0.snapshot"
    previous.write_bytes(BASELINE_V060)
    assert previous.read_bytes() == snapshot("before").read_bytes()
    current = snapshot("after")
    assert current.read_bytes() == BASELINE_V070
    assert current.read_bytes() == snapshot("reverse").read_bytes()
    output = work / "migration_5.vala"
    for unchanged in (previous, current):
        result = propose(unchanged, unchanged, output)
        assert result.returncode == 0 and not output.exists(), result

    for variant, name in {"removed": "title", "renamed": "title", "type": "title",
                          "length": "title", "nullability": "project_id", "unsupported": "estimate",
                          "required-text": "notes", "relation": "task_tags",
                          "removed-table": "tags"}.items():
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
    indexed = check_index_proposals(work, fixture, propose, snapshot, previous)
    migration, tables = check_table_proposals(work, propose, snapshot, previous, indexed)
    return migration, check_column_renames(work, propose, tables)


def check_index_proposals(work, fixture, propose, snapshot, previous):
    baseline = work / "v0.7.0.snapshot"
    baseline.write_bytes(BASELINE_V070)
    indexed = snapshot("indexes")
    expected = BASELINE_V070.replace(b"snapshot\t1\n", b"snapshot\t2\n") + (
        b"index\ttasks\ttasks_notes_idx\tnotes\tproject_id\n"
        b"index\ttasks\ttasks_title_idx\ttitle\n"
    )
    assert indexed.read_bytes() == snapshot("indexes-reverse").read_bytes() == expected

    isolated = work / "index-only.vala"
    result = propose(baseline, indexed, isolated)
    assert result.returncode == 0, result
    notes = 'new SchemaOperation.create_index ("tasks", "tasks_notes_idx", { "notes", "project_id" })'
    title = 'new SchemaOperation.create_index ("tasks", "tasks_title_idx", { "title" })'
    proposed = isolated.read_text(encoding="utf-8")
    assert proposed.count("new SchemaOperation.") == 2 and proposed.index(notes) < proposed.index(title)
    result = propose(indexed, indexed, isolated)
    assert result.returncode == 0 and isolated.read_text(encoding="utf-8") == proposed, result
    result = propose(baseline, indexed, isolated)
    assert result.returncode != 0 and isolated.read_text(encoding="utf-8") == proposed, result

    rejected = work / "rejected.vala"
    for variant, message in (("index-renamed", "index supprimé ou renommé"),
                             ("index-changed", "index modifié"),
                             ("index-removed", "index supprimé ou renommé")):
        result = propose(indexed, snapshot(variant), rejected)
        assert result.returncode != 0 and f"{message} : tasks_notes_idx" in result.stderr, result
        assert not rejected.exists()

    for variant, name in (("index-collision", "task_tags"), ("index-unknown-column", "missing"),
                          ("index-duplicate-name", "shared_idx")):
        result = subprocess.run([fixture, "snapshot", variant], cwd=work, capture_output=True, text=True)
        assert result.returncode != 0 and name in result.stderr and not result.stdout, result

    invalid = work / "invalid-index.snapshot"
    for contents in (expected.replace(b"notes\tproject_id\n", b"notes\tmissing\n"),
                     expected.replace(b"notes\tproject_id\n", b"notes\tnotes\n"),
                     expected.replace(b"index\ttasks", b"unique_index\ttasks"),
                     expected + b"index\ttasks\ttasks_notes_idx\ttitle\n"):
        invalid.write_bytes(contents)
        result = propose(baseline, invalid, rejected)
        assert result.returncode != 0 and not rejected.exists(), result

    combined = work / "combined.vala"
    result = propose(previous, indexed, combined)
    assert result.returncode == 0, result
    source = combined.read_text(encoding="utf-8")
    assert source.count("new SchemaOperation.") == 4
    assert source.index("add_nullable_integer_column") < source.index("add_nullable_text_column")
    assert source.index("add_nullable_text_column") < source.index(notes) < source.index(title)
    copy = work / "combined-copy.vala"
    result = propose(previous, snapshot("indexes-reverse"), copy)
    assert result.returncode == 0 and copy.read_bytes() == combined.read_bytes(), result
    return indexed


def check_table_proposals(work, propose, snapshot, previous, indexed):
    current = snapshot("tables")
    output = work / "create-tables.vala"
    result = propose(previous, current, output)
    assert result.returncode == 0, result
    source = output.read_text(encoding="utf-8")
    assert source.count("new SchemaOperation.") == 15
    table_order = [source.index(f'create_table ("{table}"') for table in ("other", "releases", "artifacts")]
    assert table_order == sorted(table_order)
    first_index = source.index('create_index ("artifacts"')
    assert table_order[-1] < first_index and source.index("add_nullable_text_column") < first_index
    junction = 'create_many_to_many_table ("task_artifacts", "tasks", "artifacts")'
    assert table_order[-1] < source.index(junction) < first_index
    assert 'create_index ("task_artifacts", "task_artifacts_target_idx", { "target_id" })' in source
    assert '"release_artifacts_for_distribution__dfbe07846adc42bc_target_idx"' in source
    release = 'add_nullable_foreign_key_column ("tasks", "release_id", "releases")'
    project = 'add_nullable_foreign_key_column ("tasks", "review_project_id", "projects")'
    assert table_order[-1] < source.index(release) < source.index(project) < first_index

    without_other_additions = work / "tables-and-foreign-keys.vala"
    result = propose(indexed, current, without_other_additions)
    assert result.returncode == 0, result
    assert without_other_additions.read_text(encoding="utf-8").count("new SchemaOperation.") == 11
    result = propose(previous, current, output)
    assert result.returncode != 0 and output.read_text(encoding="utf-8") == source, result

    contents = current.read_bytes()
    modified = work / "modified-tables.snapshot"
    rejected = work / "rejected-tables.vala"
    for candidate, fragments in (
        (contents + b"column\treleases\tartifact_id\tforeign_key\trequired\tartifacts\n",
         ("dépendance cyclique", "artifacts", "releases")),
        (contents + b"column\tother\tparent_id\tforeign_key\tnullable\tother\n",
         ("dépendance cyclique", "other")),
        (contents.replace(b"\ttags", b"\tlabels"), ("table supprimée", "tags")),
        (contents.replace(b"relation\ttask_tags\t", b"relation\ttask_labels\t"),
         ("relation supprimée", "task_tags")),
        (contents.replace(b"relation\ttask_tags\ttasks\ttags\n", b""), ("relation supprimée", "task_tags")),
        (contents + b"relation\tartifact_tags\tartifacts\tmissing\n", ("relation incohérente", "artifact_tags")),
        (contents + b"index\ttasks\ttask_artifacts_target_idx\tid\n",
         ("nom d’index de liaison déjà utilisé", "task_artifacts_target_idx")),
        (contents + b"index\ttasks\ttask_tags_target_idx\tid\n",
         ("nom d’index de liaison déjà utilisé", "task_tags_target_idx")),
        (contents.replace(b"review_project_id\tforeign_key\tnullable\tprojects\n",
                          b"review_project_id\tforeign_key\trequired\tprojects\n"),
         ("ajout non pris en charge", "tasks.review_project_id")),
        (contents.replace(b"review_project_id\tforeign_key\tnullable\tprojects\n",
                          b"review_project_id\tforeign_key\tnullable\tmissing\n"),
         ("cible absente", "tasks.review_project_id")),
    ):
        modified.write_bytes(candidate)
        result = propose(previous, modified, rejected)
        assert result.returncode != 0 and not rejected.exists(), result
        assert all(fragment in result.stderr for fragment in fragments), result
    modified.write_bytes(contents.replace(b"review_project_id\tforeign_key\tnullable\tprojects\n",
                                          b"review_project_id\tforeign_key\tnullable\ttags\n"))
    result = propose(current, modified, rejected)
    assert result.returncode != 0 and not rejected.exists(), result
    assert "cible de clé étrangère modifiée : tasks.review_project_id" in result.stderr, result
    result = propose(current, current, rejected)
    assert result.returncode == 0 and not rejected.exists(), result

    relation_only = work / "relation-only.snapshot"
    relation_only.write_bytes(BASELINE_V060 + b"relation\tproject_tags\tprojects\ttags\n")
    relation_migration = work / "relation-only.vala"
    result = propose(previous, relation_only, relation_migration)
    assert result.returncode == 0, result
    relation_source = relation_migration.read_text(encoding="utf-8")
    assert relation_source.count("new SchemaOperation.") == 2
    assert 'create_many_to_many_table ("project_tags", "projects", "tags")' in relation_source
    assert 'create_index ("project_tags", "project_tags_target_idx", { "target_id" })' in relation_source
    return output, current


def check_column_renames(work, propose, tables):
    renamed = work / "renamed-columns.snapshot"
    contents = tables.read_bytes().replace(b"\tnotes\t", b"\tdetails\t").replace(b"\testimate\t", b"\tduration\t")
    renamed.write_bytes(contents)
    rejected = work / "rejected-rename.vala"
    result = propose(tables, renamed, rejected, version=6)
    assert result.returncode != 0 and "colonne supprimée" in result.stderr and not rejected.exists(), result

    text = ("--rename-column", "tasks.notes:details")
    integer = ("--rename-column", "tasks.estimate:duration")
    output = work / "migration_6.vala"
    result = propose(tables, renamed, output, *text, *integer, version=6)
    assert result.returncode == 0, result
    source = output.read_text(encoding="utf-8")
    assert source.count("new SchemaOperation.") == 2
    estimate = 'new SchemaOperation.rename_column ("tasks", "estimate", "duration")'
    notes = 'new SchemaOperation.rename_column ("tasks", "notes", "details")'
    assert source.index(estimate) < source.index(notes)
    copy = work / "rename-copy.vala"
    result = propose(tables, renamed, copy, *integer, *text, version=6)
    assert result.returncode == 0 and copy.read_bytes() == output.read_bytes(), result
    result = propose(tables, renamed, output, *text, *integer, version=6)
    assert result.returncode != 0 and output.read_text(encoding="utf-8") == source, result

    for options, message in (
        (("--rename-column", "tasks:details"), "renommage attendu"),
        (("--rename-column", "tasks.notes:notes"), "noms de colonnes"),
        (("--rename-column", "tasks.id:details"), "différents de id"),
        (("--rename-column", "tasks.summary:details"), "la source"),
        (("--rename-column", "tasks.project_id:details"), "la source"),
        (("--rename-column", "tasks.notes:project_id"), "la destination"),
        (("--rename-column", "tasks.notes:missing"), "la destination"),
        (("--rename-column", "tasks.notes:estimate", *integer), "la destination"),
        ((*text, *text), "déclaration en double ou ambiguë"),
        ((*integer, "--rename-column", "tasks.notes:duration"), "déclaration en double ou ambiguë"),
    ):
        result = propose(tables, renamed, rejected, *options, version=6)
        assert result.returncode != 0 and message in result.stderr and not rejected.exists(), result

    modified = work / "modified-rename.snapshot"
    for candidate, message in (
        (contents.replace(b"details\ttext\tnullable\t4\n", b"details\ttext\tnullable\t5\n"),
         "la définition de la colonne a changé"),
        (contents.replace(b"details\tproject_id\n", b"project_id\tdetails\n"), "index modifié : tasks_notes_idx"),
    ):
        modified.write_bytes(candidate)
        result = propose(tables, modified, rejected, *text, *integer, version=6)
        assert result.returncode != 0 and message in result.stderr and not rejected.exists(), result

    modified.write_bytes(contents + b"index\ttasks\ttasks_duration_idx\tduration\n")
    mixed = work / "mixed-rename.vala"
    result = propose(tables, modified, mixed, *text, *integer, version=6)
    assert result.returncode == 0, result
    mixed_source = mixed.read_text(encoding="utf-8")
    assert mixed_source.index(estimate) < mixed_source.index('create_index ("tasks", "tasks_duration_idx"')
    return output


def check_required_columns(work, cli):
    previous = work / "required-before.snapshot"
    current = work / "required-after.snapshot"
    output = work / "migration_7.vala"
    previous.write_bytes(BASELINE_V060)
    current.write_bytes(BASELINE_V060
                        + b"column\ttasks\tarchived\tboolean\trequired\n"
                        + b"column\ttasks\tbalance\tinteger\trequired\n"
                        + b"column\ttasks\tstatus\ttext\trequired\t12\n")
    command = [*cli, "makemigrations", previous, current]
    check = subprocess.run([*command, "--check"], capture_output=True, text=True)
    assert check.returncode == 1 and "une migration est nécessaire" in check.stderr
    command += ["--version", "7", "--output", output]
    for options, message in (
        ([], "sans --default"),
        (["--default", "tasks.archived=1"], "valeur par défaut invalide"),
        (["--default", "tasks.archived=false", "--default", "tasks.archived=true"], "plusieurs valeurs"),
        (["--default", "tasks.archived=false", "--default", "tasks.balance=9223372036854775808"],
         "valeur par défaut invalide"),
    ):
        result = subprocess.run([*command, *options], capture_output=True, text=True)
        assert result.returncode == 1 and message in result.stderr and not output.exists(), result
    subprocess.run([*command, "--default", "tasks.archived=false",
                    "--default", "tasks.balance=-9223372036854775808",
                    "--default", "tasks.status=L'été\\ok"], check=True)
    return output


def check_unique_indexes(work, cli, fixture):
    previous = work / "unique-before.snapshot"
    current = work / "unique-after.snapshot"
    output = work / "migration_8.vala"
    captured = subprocess.check_output([fixture, "snapshot", "unique-indexes"], cwd=work)
    assert captured.startswith(b"valareborn-model-snapshot\t3\n")
    ordinary = b"index\ttasks\ttasks_notes_idx\tdetails\tproject_id\n"
    simple = b"unique_index\tprojects\tprojects_name_unique\tname\n"
    compound = b"unique_index\ttasks\ttasks_project_details_unique\tproject_id\tdetails\n"
    assert captured.endswith(simple + ordinary + compound)
    baseline = captured.replace(simple, b"").replace(compound, b"").replace(b"snapshot\t3\n", b"snapshot\t2\n")
    previous.write_bytes(baseline)
    current.write_bytes(captured)
    command = [*cli, "makemigrations", previous, current]
    drift = subprocess.run([*command, "--check"], capture_output=True, text=True)
    assert drift.returncode == 1 and "une migration est nécessaire" in drift.stderr, drift
    subprocess.run([*command, "--version", "8", "--output", output], check=True)
    source = output.read_text(encoding="utf-8")
    assert source.count("new SchemaOperation.") == 2
    assert 'create_unique_index ("projects", "projects_name_unique", { "name" })' in source
    assert 'create_unique_index ("tasks", "tasks_project_details_unique", { "project_id", "details" })' in source

    before_backwards = work / "unique-equivalent-v3.snapshot"
    before_backwards.write_bytes(baseline.replace(b"snapshot\t2\n", b"snapshot\t3\n"))
    subprocess.run([*cli, "makemigrations", previous, before_backwards, "--check"], check=True)

    extended = work / "unique-new-table.snapshot"
    extended.write_bytes(captured + b"table\treleases\ncolumn\treleases\tname\ttext\trequired\t200\n"
                         b"unique_index\treleases\treleases_name_unique\tname\n")
    new_table = work / "unique-new-table.vala"
    subprocess.run([*cli, "makemigrations", current, extended, "--version", "9", "--output", new_table], check=True)
    operations = new_table.read_text(encoding="utf-8")
    assert operations.index('create_table ("releases"') < operations.index('create_unique_index ("releases"')

    renamed = work / "unique-rename.snapshot"
    renamed.write_bytes(captured.replace(b"\tdetails\t", b"\tremark\t").replace(b"\tdetails\n", b"\tremark\n"))
    renamed_file = work / "unique-rename.vala"
    subprocess.run([*cli, "makemigrations", current, renamed, "--rename-column", "tasks.details:remark",
                    "--version", "9", "--output", renamed_file], check=True)
    operations = renamed_file.read_text(encoding="utf-8")
    assert operations.count("new SchemaOperation.") == 1
    assert 'rename_column ("tasks", "details", "remark")' in operations

    ordinary_snapshot = work / "ordinary-index.snapshot"
    ordinary_snapshot.write_bytes(captured.replace(compound, compound.replace(b"unique_index", b"index")))
    replacement = work / "unique-replacement.vala"
    subprocess.run([*cli, "makemigrations", ordinary_snapshot, current, "--version", "9", "--output", replacement,
                    "--change-index-uniqueness", "tasks_project_details_unique"], check=True)
    operations = replacement.read_text(encoding="utf-8")
    assert operations.index('drop_index ("tasks_project_details_unique")') < operations.index(
        'create_unique_index ("tasks", "tasks_project_details_unique", { "project_id", "details" })'
    )

    for candidate, message in (
        (captured.replace(compound, compound.replace(b"unique_index", b"index")), "index modifié"),
        (captured.replace(compound, compound.replace(b"project_id\tdetails", b"details\tproject_id")), "index modifié"),
        (captured + simple.replace(b"unique_index", b"index"), "index invalide ou en double"),
        (captured.replace(b"snapshot\t3\n", b"snapshot\t2\n"), "entrée d’instantané inconnue"),
    ):
        changed = work / "unique-invalid.snapshot"
        changed.write_bytes(candidate)
        refused = subprocess.run([*cli, "makemigrations", current, changed, "--check"],
                                 capture_output=True, text=True)
        assert refused.returncode == 1 and message in refused.stderr, refused
    collision = subprocess.run([fixture, "snapshot", "unique-index-collision"], cwd=work,
                               capture_output=True, text=True)
    assert collision.returncode != 0 and "tasks_title_idx" in collision.stderr and not collision.stdout
    return output


def check_column_change(work, cli):
    previous = work / "column-before.snapshot"
    current = work / "column-after.snapshot"
    output = work / "column-change.vala"
    base = (b"valareborn-model-snapshot\t3\ntable\tnumbers\n"
            b"column\tnumbers\tvalue\ttext\tnullable\t32\n")
    previous.write_bytes(base)
    current.write_bytes(base.replace(b"text\tnullable\t32", b"integer\trequired"))
    command = [*cli, "makemigrations", previous, current]
    drift = subprocess.run([*command, "--check"], capture_output=True, text=True)
    assert drift.returncode == 1 and "--change-column" in drift.stderr, drift
    subprocess.run([*command, "--change-column", "numbers.value", "--version", "2", "--output", output],
                   check=True)
    source = output.read_text(encoding="utf-8")
    assert 'new Migration.change_column (2, "numbers", {' in source
    assert 'new SchemaColumn.text ("value", 32, true)' in source
    assert 'new SchemaColumn.integer ("value")' in source
    current.write_bytes(current.read_bytes() + b"column\tnumbers\tother\tinteger\tnullable\n")
    refused = subprocess.run([*command, "--check", "--change-column", "numbers.value"],
                             capture_output=True, text=True)
    assert refused.returncode == 1 and "seule modification" in refused.stderr, refused
    return output


def check_drop_operations(work, cli):
    indexed = work / "drop-indexed.snapshot"
    indexed.write_bytes(BASELINE_V070.replace(b"snapshot\t1\n", b"snapshot\t2\n") + (
        b"index\ttasks\ttasks_notes_idx\tnotes\tproject_id\n"
        b"index\ttasks\ttasks_title_idx\ttitle\n"
    ))
    previous = indexed.read_bytes()
    without_notes = work / "drop-notes.snapshot"
    without_notes.write_bytes(previous
                              .replace(b"column\ttasks\tnotes\ttext\tnullable\t4\n", b"")
                              .replace(b"index\ttasks\ttasks_notes_idx\tnotes\tproject_id\n", b""))
    without_title_index = work / "drop-title-index.snapshot"
    without_title_index.write_bytes(previous.replace(b"index\ttasks\ttasks_title_idx\ttitle\n", b""))
    without_tags = work / "drop-tags.snapshot"
    without_tags.write_bytes(previous
                             .replace(b"table\ttags\n", b"")
                             .replace(b"column\ttags\tname\ttext\trequired\t200\n", b"")
                             .replace(b"relation\ttask_tags\ttasks\ttags\n", b""))
    without_relation = work / "drop-relation.snapshot"
    without_relation.write_bytes(previous.replace(b"relation\ttask_tags\ttasks\ttags\n", b""))
    without_estimate = work / "drop-estimate.snapshot"
    without_estimate.write_bytes(previous.replace(b"column\ttasks\testimate\tinteger\tnullable\n", b""))
    without_tasks = work / "drop-tasks.snapshot"
    without_tasks.write_bytes(previous
                              .replace(b"table\ttasks\n", b"")
                              .replace(b"column\ttasks\tproject_id\tforeign_key\trequired\tprojects\n", b"")
                              .replace(b"column\ttasks\ttitle\ttext\trequired\t200\n", b"")
                              .replace(b"column\ttasks\testimate\tinteger\tnullable\n", b"")
                              .replace(b"column\ttasks\tnotes\ttext\tnullable\t4\n", b"")
                              .replace(b"relation\ttask_tags\ttasks\ttags\n", b"")
                              .replace(b"index\ttasks\ttasks_notes_idx\tnotes\tproject_id\n", b"")
                              .replace(b"index\ttasks\ttasks_title_idx\ttitle\n", b""))

    def propose(current, output_name, *options, check=False):
        output = work / output_name
        if output.exists():
            output.unlink()
        if check:
            command = [*cli, "makemigrations", indexed, current, "--check", *options]
        else:
            command = [*cli, "makemigrations", indexed, current, "--version", "9",
                       "--output", output, *options]
        return subprocess.run(command, cwd=work, capture_output=True, text=True), output

    result, output = propose(without_notes, "drop-notes.vala")
    assert result.returncode != 0 and "colonne supprimée : tasks.notes" in result.stderr
    assert not output.exists(), result
    result, output = propose(without_notes, "drop-notes.vala", "--drop-column", "tasks.notes")
    assert result.returncode != 0 and "utilisez --drop-index" in result.stderr and not output.exists(), result
    result, output = propose(without_notes, "drop-notes.vala", "--drop-index", "tasks_notes_idx",
                             "--drop-column", "tasks.notes")
    assert result.returncode == 0, result
    source = output.read_text(encoding="utf-8")
    assert source.count("new SchemaOperation.") == 2
    assert source.index('drop_index ("tasks_notes_idx")') < source.index('drop_column ("tasks", "notes")')
    result, output = propose(without_notes, "drop-notes.vala", "--drop-index", "tasks_notes_idx",
                             "--drop-column", "tasks.notes", check=True)
    assert result.returncode == 1 and "une migration est nécessaire" in result.stderr and not output.exists(), result

    result, output = propose(without_title_index, "drop-title-index.vala")
    assert result.returncode != 0 and "index supprimé ou renommé : tasks_title_idx" in result.stderr, result
    result, output = propose(without_title_index, "drop-title-index.vala", "--drop-index", "tasks_title_idx")
    assert result.returncode == 0, result
    source = output.read_text(encoding="utf-8")
    assert source.count("new SchemaOperation.") == 1
    assert 'drop_index ("tasks_title_idx")' in source

    result, output = propose(without_estimate, "drop-estimate.vala")
    assert result.returncode != 0 and "colonne supprimée : tasks.estimate" in result.stderr, result
    result, output = propose(without_estimate, "drop-estimate.vala", "--drop-column", "tasks.estimate")
    assert result.returncode == 0, result
    source = output.read_text(encoding="utf-8")
    assert source.count("new SchemaOperation.") == 1
    assert 'drop_column ("tasks", "estimate")' in source

    result, output = propose(without_tags, "drop-tags.vala")
    assert result.returncode != 0 and "table supprimée : tags" in result.stderr, result
    result, output = propose(without_tags, "drop-tags.vala", "--drop-table", "tags")
    assert result.returncode != 0 and "relation supprimée : task_tags" in result.stderr, result
    result, output = propose(without_tags, "drop-tags.vala", "--drop-table", "tags",
                             "--drop-table", "task_tags")
    assert result.returncode == 0, result
    source = output.read_text(encoding="utf-8")
    assert source.count("new SchemaOperation.") == 2
    assert source.index('drop_table ("task_tags")') < source.index('drop_table ("tags")')

    result, output = propose(without_relation, "drop-relation.vala")
    assert result.returncode != 0 and "relation supprimée : task_tags" in result.stderr, result
    result, output = propose(without_relation, "drop-relation.vala", "--drop-table", "task_tags")
    assert result.returncode == 0, result
    source = output.read_text(encoding="utf-8")
    assert source.count("new SchemaOperation.") == 1 and 'drop_table ("task_tags")' in source

    result, output = propose(without_tasks, "drop-tasks.vala", "--drop-table", "tasks")
    assert result.returncode != 0 and "relation supprimée : task_tags" in result.stderr, result
    result, output = propose(without_tasks, "drop-tasks.vala", "--drop-table", "tasks",
                             "--drop-table", "task_tags")
    assert result.returncode == 0, result
    source = output.read_text(encoding="utf-8")
    assert "drop_index" not in source
    assert source.count("new SchemaOperation.") == 2
    assert source.index('drop_table ("task_tags")') < source.index('drop_table ("tasks")')

    self_reference = work / "drop-self.snapshot"
    self_reference.write_bytes(BASELINE_V060
                               + b"table\tcategories\n"
                               + b"column\tcategories\tname\ttext\trequired\t200\n"
                               + b"column\tcategories\tparent_id\tforeign_key\tnullable\tcategories\n")
    without_self = work / "drop-self-current.snapshot"
    without_self.write_bytes(BASELINE_V060)
    self_output = work / "drop-self.vala"
    result = subprocess.run([*cli, "makemigrations", self_reference, without_self,
                             "--drop-table", "categories", "--version", "9",
                             "--output", self_output], cwd=work, capture_output=True, text=True)
    assert result.returncode == 0, result
    self_source = self_output.read_text(encoding="utf-8")
    assert self_source.count("new SchemaOperation.") == 1 and 'drop_table ("categories")' in self_source

    mixed = work / "drop-mixed.snapshot"
    mixed.write_bytes(without_tags.read_bytes()
                      .replace(b"column\ttasks\testimate\tinteger\tnullable\n", b""))
    result, output = propose(mixed, "drop-mixed.vala", "--drop-table", "tags",
                             "--drop-table", "task_tags", "--drop-column", "tasks.estimate")
    assert result.returncode == 0, result
    source = output.read_text(encoding="utf-8")
    assert source.index('drop_column ("tasks", "estimate")') < source.index('drop_table ("task_tags")')

    for options, message in (
        (("--drop-table", "tags"), "table encore présente : tags"),
        (("--drop-table", "missing"), "table à supprimer inconnue : missing"),
        (("--drop-column", "tasks.title"), "colonne encore présente : tasks.title"),
        (("--drop-column", "missing.title"), "colonne à supprimer inconnue : missing.title"),
        (("--drop-index", "missing"), "index à supprimer inconnu : missing"),
        (("--drop-index", "tasks_title_idx"), "index encore présent : tasks_title_idx"),
        (("--drop-table", "tags", "--drop-table", "tags"), "suppression de table déclarée en double"),
        (("--drop-column", "tasks.estimate", "--drop-column", "tasks.estimate"),
         "suppression de colonne déclarée en double"),
        (("--drop-index", "tasks_title_idx", "--drop-index", "tasks_title_idx"),
         "suppression d’index déclarée en double"),
    ):
        result, output = propose(without_estimate if "estimate" in message else indexed, "drop-invalid.vala", *options)
        assert result.returncode != 0 and message in result.stderr and not output.exists(), (options, result)
    result, output = propose(without_tags, "drop-invalid.vala", "--drop-table", "tags",
                             "--drop-table", "task_tags", "--drop-column", "tags.name")
    assert result.returncode != 0 and "déjà supprimée" in result.stderr and not output.exists(), result

    for options, message in (
        (("--drop-column", "tasks.id"), "suppression attendue"),
        (("--drop-column", "tasks"), "suppression attendue"),
        (("--drop-table", "bad-name"), "nom de table à supprimer invalide"),
    ):
        result, output = propose(indexed, "drop-invalid.vala", *options)
        assert result.returncode == 2 and message in result.stderr and not output.exists(), (options, result)

    renamed = work / "drop-renamed.snapshot"
    renamed.write_bytes(previous.replace(b"column\ttasks\testimate\tinteger\tnullable\n",
                                         b"column\ttasks\tduration\tinteger\tnullable\n"))
    result, output = propose(renamed, "drop-rename-conflict.vala", "--rename-column", "tasks.estimate:duration",
                             "--drop-column", "tasks.estimate")
    assert result.returncode != 0 and "colonne renommée : tasks.estimate" in result.stderr, result
    assert not output.exists()


def check_plan_and_reversible(work, cli, compiler):
    directory = work / "plan-reversible"
    directory.mkdir()
    prev = directory / "prev.snapshot"
    curr = directory / "curr.snapshot"
    dropped = directory / "dropped.snapshot"
    prev.write_bytes(BASELINE_V060)
    curr.write_bytes(BASELINE_V070.replace(b"snapshot\t1\n", b"snapshot\t2\n")
                     + b"index\ttasks\ttasks_notes_idx\tnotes\n")
    dropped.write_bytes(BASELINE_V060.replace(b"column\ttasks\ttitle\ttext\trequired\t200\n", b""))

    # --plan on identical snapshots prints clean message without writing files.
    same = subprocess.run([*cli, "makemigrations", prev, prev, "--plan"],
                          cwd=directory, capture_output=True, text=True)
    assert same.returncode == 0 and "Aucune migration nécessaire." in same.stdout, same

    # --plan on additive diff lists operations and automatic rollback operations.
    plan = subprocess.run([*cli, "makemigrations", prev, curr, "--plan", "--depends-on", "4"],
                          cwd=directory, capture_output=True, text=True)
    assert plan.returncode == 0, plan
    assert "Destructive : non" in plan.stdout and "Réversible automatiquement : oui" in plan.stdout, plan.stdout
    assert "Dépendances : v4" in plan.stdout, plan.stdout
    assert "Retour arrière automatique (3 opération(s))" in plan.stdout, plan.stdout
    assert 'drop_index ("tasks_notes_idx")' in plan.stdout, plan.stdout

    # --plan on destructive diff flags non-reversibility and --reversible refuses it.
    dest_plan = subprocess.run([*cli, "makemigrations", prev, dropped, "--plan", "--drop-column", "tasks.title"],
                               cwd=directory, capture_output=True, text=True)
    assert dest_plan.returncode == 0, dest_plan
    assert "Destructive : oui" in dest_plan.stdout and "Réversible automatiquement : non" in dest_plan.stdout, dest_plan.stdout
    assert "sauvegarde/restauration" in dest_plan.stdout, dest_plan.stdout

    rev_out = directory / "rev_fail.vala"
    rev_fail = subprocess.run([*cli, "makemigrations", prev, dropped, "--drop-column", "tasks.title",
                               "--reversible", "--version", "5", "--output", rev_out],
                              cwd=directory, capture_output=True, text=True)
    assert rev_fail.returncode != 0 and "--reversible est incompatible" in rev_fail.stderr and not rev_out.exists(), rev_fail

    # Invalid --depends-on rejected.
    bad_dep = subprocess.run([*cli, "makemigrations", prev, curr, "--depends-on", "5",
                              "--version", "5", "--output", rev_out],
                             cwd=directory, capture_output=True, text=True)
    assert bad_dep.returncode != 0 and "antérieure à v5" in bad_dep.stderr and not rev_out.exists(), bad_dep

    # Generate reversible migration with --depends-on, compile with valac, apply & rollback on populated DB!
    rev_file = directory / "migration_5.vala"
    gen = subprocess.run([*cli, "makemigrations", prev, curr, "--reversible", "--depends-on", "4",
                          "--version", "5", "--output", rev_file],
                         cwd=directory, capture_output=True, text=True)
    assert gen.returncode == 0, gen
    code = rev_file.read_text(encoding="utf-8")
    assert ".with_rollback_schema ({" in code and ".depends_on ({ 4 })" in code, code

    runner = directory / "rollback_runner.vala"
    runner.write_text("""using ValaReborn;
int main (string[] args) {
    try {
        string? dsn = Environment.get_variable ("VR_TEST_POSTGRES");
        var db = dsn == null ? new Database.sqlite (args[1]) : new Database.postgres (dsn);
        if (dsn != null) {
            db.query ("CREATE SCHEMA " + args[1]);
            db.query ("SET search_path TO " + args[1]);
        }
        try {
            var projects = new Model ("projects", "Projets", { new TextField ("name", "Nom") });
            var tasks = new Model.with_fields ("tasks", "Tâches", {
                new TextField ("title", "Titre"),
                new ForeignKey ("project_id", "Projet", projects)
            });
            var tags = new Model ("tags", "Étiquettes", { new TextField ("name", "Nom") });
            var links = new ManyToMany ("task_tags", tasks, tags);
            Migration[] base_m = { projects.create_table (1), tasks.create_table (2),
                                   tags.create_table (3), links.create_table (4) };
            db.migrate (base_m);
            int64 pid = projects.insert (db, { "Alpha" });
            tasks.insert (db, { "Initiale", pid.to_string () });
            Migration[] full_m = { base_m[0], base_m[1], base_m[2], base_m[3], migration_5 () };
            var plan = db.plan_migrations (full_m);
            assert (plan.pending_steps ().length == 1 && plan.pending_steps ()[0].reversible);
            db.migrate (full_m);
            db.query ("UPDATE tasks SET notes = 'ok', estimate = 7");
            var rb = db.plan_rollback (full_m, 4);
            assert (rb.steps.length == 1 && rb.steps[0].version == 5);
            db.rollback_to (full_m, 4);
            assert (db.query ("SELECT title FROM tasks")[0].get (0) == "Initiale");
            try {
                db.query ("SELECT notes FROM tasks");
                assert_not_reached ();
            } catch (DatabaseError.QUERY expected) {}
        } finally {
            if (dsn != null) {
                try { db.query ("DROP SCHEMA " + args[1] + " CASCADE"); }
                catch (Error e) {}
            }
        }
        return 0;
    } catch (Error error) {
        stderr.printf ("%s\\n", error.message);
        return 1;
    }
}
""", encoding="utf-8")
    exe = directory / "rollback-runner"
    build_fixture(compiler, runner, exe, rev_file)
    target = ("plan_rb_" + uuid4().hex) if "VR_TEST_POSTGRES" in os.environ else str(directory / "rb.sqlite")
    subprocess.run([exe, target], cwd=directory, check=True)


def main(compiler, cli, fixture):
    with tempfile.TemporaryDirectory(prefix="valareborn-proposals-") as directory:
        work = Path(directory)
        check_read_only_mode(work, cli)
        check_plan_and_reversible(work, cli, compiler)
        snapshot_fixture = work / "snapshot-fixture"
        build_fixture(compiler, fixture, snapshot_fixture)
        postgres = "VR_TEST_POSTGRES" in os.environ
        schema = "proposals_" + uuid4().hex
        fresh_schema = "proposals_" + uuid4().hex
        try:
            migration, rename = check_proposals(work, cli, snapshot_fixture)
            required = check_required_columns(work, cli)
            unique = check_unique_indexes(work, cli, snapshot_fixture)
            changed = check_column_change(work, cli)
            check_drop_operations(work, cli)
            upgraded_fixture = work / "upgraded-fixture"
            build_fixture(compiler, fixture, upgraded_fixture, "-D", "GENERATED", migration, rename, required, unique, changed)
            subprocess.run([snapshot_fixture, "seed", schema], cwd=work, check=True)
            subprocess.run([upgraded_fixture, "apply", schema], cwd=work, check=True)
            subprocess.run([upgraded_fixture, "again", schema], cwd=work, check=True)
            subprocess.run([upgraded_fixture, "rename", schema], cwd=work, check=True)
            subprocess.run([upgraded_fixture, "rename", schema], cwd=work, check=True)
            subprocess.run([upgraded_fixture, "fresh", fresh_schema], cwd=work, check=True)
            subprocess.run([upgraded_fixture, "required", schema], cwd=work, check=True)
            subprocess.run([upgraded_fixture, "unique", schema], cwd=work, check=True)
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
        flags = [f"-I{build_dir}", f"-L{build_dir}", "-lvalareborn", "-lsqlite3", "-lpq", "-lcrypto", "-ljson-glib-1.0"]
        main(compiler_command(sys.argv[1], build_dir, flags), [sys.executable, cli], fixture)

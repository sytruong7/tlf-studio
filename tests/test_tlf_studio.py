# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""Focused regression tests for Run Programs progress."""

from contextlib import contextmanager
from pathlib import Path
import json
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "python"))
_failures = []


def check(condition, description):
    if not condition:
        _failures.append(description)
        print("FAIL", description)
    return condition


def equal(actual, expected, description):
    check(actual == expected, f"{description} (expected {expected!r}, got {actual!r})")


@contextmanager
def temp_dir():
    """A temporary folder that is removed even when a log file is still open.

    Importing tlf_server opens <home>/logs/tlf_studio_server.log. On Windows
    TemporaryDirectory cannot delete it while the handler holds it, so close
    the handler first and ignore anything left behind.
    """
    folder = tempfile.mkdtemp(prefix="tlf-test-")
    try:
        yield folder
    finally:
        log = sys.modules.get("tlf_log")
        if log is not None and hasattr(log, "close"):
            log.close()
        shutil.rmtree(folder, ignore_errors=True)


def test_run_progress_estimates():
    print("\nRun Programs progress estimates")
    import tlf_run as RUN

    with temp_dir() as folder:
        program = Path(folder) / "a.sas"
        program.touch()
        log = program.with_suffix(".log")
        parser = getattr(RUN, "prior_run_seconds", None)
        if check(callable(parser), "prior SAS log timing is available"):
            equal(parser(log), None, "missing log has no estimate")
            for last_line, seconds in (
                ("real time           24.79 seconds", 24.79),
                ("real time           1:05.32", 65.32),
                ("real time           1:02:03.45", 3723.45),
                ("real time           0.00 seconds", None),
            ):
                log.write_text("real time 0.08 seconds\n" + "x" * 65536 +
                               "\n      " + last_line + "\n", encoding="utf-8")
                equal(parser(log), seconds, "last timing in the log tail wins")
            log.write_text("real time 1 seconds\n" + "x" * 65536, encoding="utf-8")
            equal(parser(log), None, "an older timing outside the log tail is ignored")
            log.write_text("No timing available.\n", encoding="utf-8")
            equal(parser(log), None, "log without timings has no estimate")

        log.write_text("real time 24.79 seconds\n", encoding="utf-8")

        class FakeSas:
            returncode = 0

            def communicate(self):
                log.write_text("real time 1.5 seconds\n", encoding="utf-8")
                return "", None

        steps = []
        result = RUN.run_programs([program], {"sasPath": "sas"},
                                  progress=lambda *step: steps.append(step),
                                  popen=lambda *args, **kwargs: FakeSas())
        equal(result[0]["status"], "ok", "fake SAS replaces its prior log")
        equal([step[4] for step in steps if len(step) >= 5],
              [{"a.sas": 24.79}, {"a.sas": 24.79}],
              "the prior timing survives the log overwrite in every callback")

    import os
    import threading
    from unittest import mock

    with temp_dir() as server_home, mock.patch.dict(
            os.environ, {"TLF_STUDIO_HOME": os.environ.get("TLF_STUDIO_HOME") or server_home}):
        import tlf_server

    published = threading.Event()
    release = threading.Event()

    def handler(query, body, progress):
        progress(0, 1, "a.sas", ["a.sas"], {"a.sas": 24.79})
        published.set()
        release.wait(5)
        return {"ok": True}, 200

    job, status = tlf_server._start_job(handler, {}, {"programs": ["a.sas"]})
    try:
        equal(int(status), 202, "background job starts")
        if check(published.wait(5), "background job publishes its progress"):
            payload, status = tlf_server.api_job({"id": [job["jobId"]]}, {})
            equal(int(status), 200, "running job can be polled")
            equal(payload.get("estimates"), {"a.sas": 24.79},
                  "running job publishes its estimates")
    finally:
        release.set()
        with tlf_server._JOBS_LOCK:
            tlf_server._JOBS.pop(job["jobId"], None)

    script = r"""
const assert = require('assert');
require('./js/tlf-run-progress.js');
const P = global.TLFRunProgress;
const a = ['a.sas'], prior = {'a.sas': 20};
const fallback = P.create(1);
for (const [now, percent] of [[0, 0], [2999, 0], [3000, 1], [30000, 10],
                              [87000, 29], [400000, 99]]) {
  assert.strictEqual(P.update(fallback, 0, a, {}, now), percent);
}
assert.strictEqual(P.update(fallback, 1, [], {}, 400000), 100);
const timed = P.create(1);
assert.strictEqual(P.update(timed, 0, a, prior, 0), 0);
assert.strictEqual(P.update(timed, 0, a, prior, 10000), 50);
assert.strictEqual(P.update(timed, 0, [], prior, 12000), 50);
assert.strictEqual(P.update(timed, 0, a, prior, 60000), 99);
const concurrent = P.create(2);
const running = ['a.sas', 'b.sas'];
P.update(concurrent, 0, running, prior, 0);
assert.strictEqual(P.update(concurrent, 0, running, prior, 12000), 32);
assert.strictEqual(P.update(concurrent, 1, ['b.sas'], prior, 12000), 52);
assert.strictEqual(P.update(concurrent, 2, [], prior, 12000), 100);
"""
    result = subprocess.run(["node", "-e", script], cwd=ROOT, text=True, capture_output=True)
    equal(result.returncode, 0, "estimated progress advances and caps safely: " + result.stderr)


def test_run_rtf_only_when_fresh():
    print("\nRun Programs RTF freshness")
    import os
    import time
    import tlf_run as RUN

    cases = (
        ("stale log and RTF", "old.rtf", False, False, 0, "error"),
        ("fresh log with missing RTF", "new.rtf", True, False, 0, "ok"),
        ("fresh log and RTF", "new.rtf", True, True, 0, "ok"),
        ("fresh log with stale RTF", "old.rtf", True, False, 0, "ok"),
        ("fresh RTF despite SAS error", "new.rtf", True, True, 2, "error"),
    )
    for description, filename, writes_log, writes_rtf, exit_code, expected_status in cases:
        with temp_dir() as folder:
            program = Path(folder) / "a.sas"
            program.touch()
            log = program.with_suffix(".log")
            rtf = program.with_name(filename)
            log_line = f"NOTE: Writing RTF Body file: {filename}\n"
            old_time = time.time() - 3600
            if not writes_log:
                log.write_text(log_line, encoding="utf-8")
                os.utime(log, (old_time, old_time))
            if filename == "old.rtf":
                rtf.write_bytes(b"{\\rtf1 old}")
                os.utime(rtf, (old_time, old_time))

            class FakeSas:
                returncode = exit_code

                def communicate(self):
                    if writes_log:
                        log.write_text(log_line, encoding="utf-8")
                    if writes_rtf:
                        rtf.write_bytes(b"{\\rtf1 new}")
                    return "", None

            result, = RUN.run_programs([program], {"sasPath": "sas"},
                                       popen=lambda *args, **kwargs: FakeSas())
            equal(result["status"], expected_status, f"{description} preserves run status")
            if writes_rtf:
                equal(result.get("rtf"), str(rtf.resolve()), f"{description} returns the RTF")
            else:
                check("rtf" not in result, f"{description} omits the RTF")


def test_save_macros():
    print("\nSave SAS Macros")
    import os
    import time
    from unittest import mock

    page = (ROOT / "index.html").read_text(encoding="utf-8")
    shell_item = 'data-action="download-tlf-shells"'
    macro_item = 'data-action="save-macros"'
    check(macro_item in page and page.index(shell_item) < page.index(macro_item),
          "Save SAS Macros follows Download TLF Shells")
    for marker in ('id="macroDialog"', 'Save SAS TLF Macros', 'Study Macro Location',
                   'id="macroHint"', 'TLF Studio SAS macros (<span class="mono">m_*.sas</span>)',
                   'id="macroBrowse"', 'id="macroSave">Save Macros'):
        check(marker in page, f"macro dialog contains {marker}")
    check("'save-macros'" in (ROOT / "js/tlf-studio.js").read_text(encoding="utf-8"),
          "menu dispatches the macro action")
    check("api.saveMacros" in (ROOT / "js/tlf-api.js").read_text(encoding="utf-8"),
          "client exposes the macro save API")

    with temp_dir() as temp:
        root = Path(temp)
        with mock.patch.dict(os.environ, {"TLF_STUDIO_HOME":
                             os.environ.get("TLF_STUDIO_HOME") or str(root / "home")}):
            import tlf_server as server
        if not check(callable(getattr(server, "api_save_macros", None)),
                     "server exposes the macro save API"):
            return
        source = root / "content" / "macros"
        target = root / "target"
        source.mkdir(parents=True)
        target.mkdir()
        files = {f"{name}.sas": f"%macro {name};\r\n%mend;\r\n".encode("ascii")
                 for name in ("m_a", "m_b", "m_c")}
        for name, content in files.items():
            (source / name).write_bytes(content)
        (source / "jm_client.sas").touch()
        (source / "other.sas").touch()
        (source / "m_directory.sas").mkdir()
        (source / "notes.txt").write_text("notes", encoding="ascii")
        (source / "archive").mkdir()
        (source / "archive" / "m_old.sas").touch()
        equal([p.name for p in server._sas_macro_files(source)], ["m_a.sas", "m_b.sas", "m_c.sas"],
              "only top-level m_ SAS files are selected")
        (source / "M_EXTRA.SAS").touch()
        check("M_EXTRA.SAS" in [p.name for p in server._sas_macro_files(source)],
              "macro prefix and extension are case-insensitive")
        (source / "M_EXTRA.SAS").unlink()
        with mock.patch.dict(os.environ, {"TLF_STUDIO_CONTENT": str(source.parent)}):
            body = {"folder": str(target)}
            steps = []
            result, status = server.api_save_macros({}, body, lambda *step: steps.append(step))
            equal(int(status), 200, "synchronous save succeeds")
            equal(result["counts"], {"created": 3, "replaced": 0, "failed": 0}, "all macros created")
            equal(steps, [(i, 3, name) for i, name in enumerate(files, 1)], "progress per macro")
            equal({path.name: path.read_bytes() for path in target.iterdir()}, files,
                  "only the top-level m_ SAS files are copied, byte for byte")

            (target / "m_a.sas").write_bytes(b"old")
            result, status = server.api_save_macros({}, body)
            equal(int(status), 200, "replacing macros succeeds")
            equal(result["files"][0], {"fileName": "m_a.sas", "status": "replaced"},
                  "existing macro is reported as replaced")
            equal((target / "m_a.sas").read_bytes(), files["m_a.sas"], "replacement uses source bytes")

            for folder, message in (
                ("", "Choose a destination folder before saving SAS macros."),
                ("relative", "The destination folder must be an absolute path."),
                (root / "missing", f"The destination folder {root / 'missing'} does not exist."),
                (r"\\server\share", "The destination folder uses a network UNC path."),
                (source, "outside the app's SAS macro folder"),
                (source / "archive", "outside the app's SAS macro folder"),
            ):
                result, status = server.api_save_macros({}, {"folder": str(folder)})
                equal(int(status), 400, f"refuse invalid destination {folder}")
                check(message in result["error"], f"macro destination error for {folder}")
            with mock.patch.object(server.tempfile, "NamedTemporaryFile", side_effect=PermissionError("denied")):
                result, status = server.api_save_macros({}, body)
                equal(int(status), 400, "refuse unwritable macro destination")
                equal(result["error"], "The destination folder is not writable: denied", "macro write error")
            with mock.patch.dict(os.environ, {"TLF_STUDIO_CONTENT": str(root / "empty")}):
                excluded_source = root / "empty" / "macros"
                excluded_source.mkdir(parents=True)
                (excluded_source / "jm_client.sas").touch()
                result, status = server.api_save_macros({}, body)
                equal(int(status), 400, "reject source with only a client macro")
                check("No SAS macro programs" in result.get("error", ""), "empty selection explains failure")

            (target / "m_b.sas").unlink()
            (target / "m_b.sas").mkdir()
            (target / "m_c.sas").unlink()
            steps.clear()
            result, status = server.api_save_macros({}, body, lambda *step: steps.append(step))
            equal(int(status), 200, "partial copy returns per-file results")
            equal(result["counts"], {"created": 1, "replaced": 1, "failed": 1},
                  "copy continues after a file fails")
            check(bool(result["files"][1].get("error")), "failed copy includes an error")
            equal(steps[-1], (3, 3, "m_c.sas"), "progress reaches the total after a failure")
            (target / "m_b.sas").rmdir()

            request = object.__new__(server.Handler)
            request.path = "/api/save-macros"
            request._send_json = mock.Mock()
            check(request._dispatch(server.POST_ROUTES, {**body, "async": True}),
                  "async POST dispatches Save SAS Macros")
            job, status = request._send_json.call_args.args
            equal(int(status), 202, "async POST starts a background job")
            equal(job["total"], 3, "job starts with the number of eligible SAS macros")
            job_id = job["jobId"]
            try:
                deadline = time.monotonic() + 5
                while True:
                    result, status = server.api_job({"id": [job_id]}, {})
                    if result.get("state") == "done" or time.monotonic() >= deadline:
                        break
                    time.sleep(0.01)
                equal(int(status), 200, "background job is available")
                equal((result.get("state"), result.get("done"), result.get("total")),
                      ("done", 3, 3), "background job finishes every macro")
                equal(result.get("status"), 200, "background save succeeds")
            finally:
                with server._JOBS_LOCK:
                    server._JOBS.pop(job_id, None)


def test_state_without_git():
    print("\nServer state without Git")
    import os
    from unittest import mock

    import tlf_git as GIT

    with temp_dir() as temp:
        root = Path(temp)
        metadata = root / "tlf_metadata.json"
        with mock.patch.dict(os.environ, {"TLF_STUDIO_HOME":
                             os.environ.get("TLF_STUDIO_HOME") or str(root)}):
            import tlf_server as server
        with mock.patch.object(GIT, "is_installed", return_value=False), \
                mock.patch.dict(os.environ, {"PATH": ""}), \
                mock.patch.multiple(server, ROOT=root, DATA_DIR=root, METADATA_FILE=metadata):
            equal(GIT._run_raw(["git", "--version"], cwd=None).returncode, 127,
                  "missing Git is reported as a failed command")
            equal(GIT.read_author(root), (GIT.DEFAULT_AUTHOR_NAME, GIT.DEFAULT_AUTHOR_EMAIL),
                  "missing Git uses the default author")
            (root / GIT.USER_NAME_FILE).write_text("Name: Local Author\n", encoding="utf-8")
            equal(GIT.read_author(root), ("Local Author", GIT.DEFAULT_AUTHOR_EMAIL),
                  "missing Git preserves profile values and defaults missing fields")
            equal(GIT.Repo(root, metadata).open().status()["available"], False,
                  "repository status is unavailable without Git")
            payload, status = server.api_state({}, {})
            equal(int(status), 200, "server state succeeds without Git")
            equal(payload["git"]["storage"], "files", "server state uses file versioning")


def test_run_folder_fallback():
    print("\nRun Programs generated folder fallback")
    import os
    from unittest import mock

    with temp_dir() as temp:
        root = Path(temp).resolve()
        generated = root / "generated"
        with mock.patch.dict(os.environ, {"TLF_STUDIO_HOME":
                             os.environ.get("TLF_STUDIO_HOME") or str(root)}):
            import tlf_server as server
        with mock.patch.multiple(server, ROOT=root, DATA_DIR=root, GENERATED_DIR=generated,
                                 PROGRAM_FOLDER_FILE=root / "program_folder.json"):
            try:
                server._validate_run_folder(str(generated))
            except ValueError as error:
                check("Generate SAS first" in str(error), "missing generated folder prompts generation")
            else:
                check(False, "missing generated folder is rejected")

            equal(server._validate_run_folder(str(generated), create_generated=True), generated,
                  "regeneration accepts a missing generated folder")
            check(generated.is_dir(), "regeneration creates the generated folder")
            generated.rmdir()

            generated.mkdir()
            equal(server._validate_run_folder(str(generated)), generated,
                  "Run Programs accepts the generated folder")
            subfolder = generated / "nested"
            subfolder.mkdir()
            for validate, folder in ((server._validate_export_folder, generated),
                                     (server._validate_run_folder, subfolder)):
                try:
                    validate(str(folder))
                except ValueError as error:
                    check("outside TLF Studio's generated folder" in str(error),
                          "generated folder exception applies only to runs in the exact folder")
                else:
                    check(False, "folder still requires export validation")

            program = generated / "t_x.sas"
            program.touch()
            output = generated / "t_x.rtf"
            output.write_bytes(b"{\\rtf1 Test}")
            with mock.patch.object(server.RUN, "find_rtf_outputs",
                                   return_value=[str(output)]) as find_rtf:
                payload, status = server.api_rtf({}, {"program": program.name})
                equal(int(status), 200, "Download RTF works without a saved program folder")
                equal(payload.get("fileName"), output.name, "Download RTF returns the generated output")
                equal(find_rtf.call_args, mock.call(program.with_suffix(".log")),
                      "Download RTF checks the log in the generated folder")

            selected = root / "selected"
            selected.mkdir()
            (selected / program.name).touch()
            selected_output = selected / "selected.rtf"
            selected_output.write_bytes(b"{\\rtf1 Selected}")
            with mock.patch.object(server.RUN, "find_rtf_outputs",
                                   return_value=[str(selected_output)]) as find_rtf:
                payload, status = server.api_rtf({}, {"program": program.name, "folder": str(selected)})
                equal(int(status), 200, "Download RTF accepts the folder used for the run")
                equal(payload.get("fileName"), selected_output.name, "Download RTF uses the run output")
                equal(find_rtf.call_args, mock.call(selected / "t_x.log"),
                      "Download RTF checks the log in the selected folder")

    editor = (ROOT / "js/tlf-studio.js").read_text(encoding="utf-8")
    for name in ("renderRunProgramsButton", "runCheckedPrograms"):
        body = editor.split(f"  function {name}() {{", 1)[1].split("\n  }", 1)[0]
        check("runFolder()" in body, f"{name} uses the effective run folder")


def test_run_programs_regenerates():
    print("\nRun Programs regenerates from current Open metadata")
    import os
    from unittest import mock

    program = "t_pop_001.sas"
    document = json.loads((ROOT / "data/tlf_metadata.json").read_text(encoding="utf-8"))
    report = next(r for r in document["reports"] if r.get("tab_program_name") == program)
    document["reports"] = [report]
    original_label = report["rows"][0]["row_text"]
    original_datasets = report["tab_datasets"]

    with temp_dir() as temp:
        root = Path(temp).resolve()
        generated = root / "generated"
        metadata = root / "tlf_metadata.json"
        with mock.patch.dict(os.environ, {"TLF_STUDIO_HOME":
                             os.environ.get("TLF_STUDIO_HOME") or str(root)}):
            import tlf_server as server
        fake = root / "fake_sas.py"
        fake.write_text("""import sys
from pathlib import Path
args = sys.argv
program = Path(args[args.index('-sysin') + 1])
Path(args[args.index('-log') + 1]).write_bytes(program.read_bytes())
""", encoding="utf-8")
        (root / "tlf_run_settings.json").write_text(json.dumps({
            "sasPath": f'"{sys.executable}" "{fake}"',
        }), encoding="utf-8")
        saved = root / "selected"
        saved.mkdir()
        with mock.patch.multiple(server, ROOT=root, DATA_DIR=root, GENERATED_DIR=generated,
                                 METADATA_FILE=metadata, PROGRAM_FOLDER_FILE=root / "program_folder.json",
                                 STUDIES_FILE=root / "studies.json"):
            check(not generated.exists(), "first run starts without a generated folder")
            report["rows"][0]["row_text"] = "Screened FIRST RUN"
            metadata.write_text(json.dumps(document), encoding="utf-8")
            missing = "t_missing.sas"
            fresh, status = server.api_run_programs({}, {
                "folder": str(generated), "programs": [program, missing],
                "protocolNumber": "P-001", "regenerate": True,
            })
            equal(int(status), 200, "first regenerating run succeeds without Generate SAS")
            if int(status) == 200:
                equal(fresh["files"][0]["status"], "ok", "first regenerating run executes SAS")
                equal(fresh["files"][1].get("error"), f"No report matches {missing}.",
                      "a missing report error names the requested program")
            first_log = generated / "t_pop_001.log"
            check(first_log.is_file() and "Screened FIRST RUN" in first_log.read_text(encoding="utf-8"),
                  "first run uses current row text")

            for folder in (saved, generated):
                report["rows"][0]["row_text"] = original_label
                report["tab_datasets"] = original_datasets
                metadata.write_text(json.dumps(document), encoding="utf-8")
                body = {"folder": str(folder), "programs": [program], "protocolNumber": "P-001"}
                if folder == generated:
                    _, status = server.api_generate({}, {"report": program, "protocolNumber": "P-001"})
                else:
                    _, status = server.api_generate_to_folder({}, body)
                equal(int(status), 200, f"{folder.name}: initial generation")
                log = folder / "t_pop_001.log"

                report["rows"][0]["row_text"] = "Screened EDITED"
                metadata.write_text(json.dumps(document), encoding="utf-8")
                old, status = server.api_run_programs({}, body)
                equal(int(status), 200, f"{folder.name}: legacy run succeeds")
                check("Screened EDITED" not in log.read_text(encoding="utf-8"),
                      f"{folder.name}: run without regeneration uses old code")
                check("generation" not in old and "not_generated" not in old["counts"],
                      f"{folder.name}: legacy response shape")
                body["regenerate"] = True
                result, status = server.api_run_programs({}, body)
                equal(int(status), 200, f"{folder.name}: regenerating run succeeds")
                check("Screened EDITED" in log.read_text(encoding="utf-8"),
                      f"{folder.name}: run uses the new row label")
                key = "generated" if folder == generated else "updated"
                equal(result.get("generation", {}).get("counts", {}).get(key), 1,
                      f"{folder.name}: run response includes generation counts")
                log.unlink()

                report["tab_datasets"] = []
                metadata.write_text(json.dumps(document), encoding="utf-8")
                failure, status = server.api_run_programs({}, body)
                equal(int(status), 200, f"{folder.name}: invalid report has a per-program result")
                equal(failure["files"][0]["status"], "not_generated", f"{folder.name}: invalid report is not run")
                equal(failure["counts"].get("not_generated"), 1, f"{folder.name}: reports failed regeneration")
                check("At least one input dataset" in failure["files"][0].get("error", ""),
                      f"{folder.name}: returns the validation error")
                check(not log.exists(), f"{folder.name}: failed regeneration produces no new log")


def test_first_run_seeds_no_user_state():
    print("\nFirst run copies no one's identity or state")
    import tlf_paths as P

    with temp_dir() as temp:
        install, work = Path(temp) / "install", Path(temp) / "work"
        (install / "data").mkdir(parents=True)
        (install / "generated").mkdir()
        (install / "data" / "versions").mkdir()
        personal = {
            "user-name.txt": "Jane Example <jane@example.com>\n",
            "protocol.txt": "DEMO-PRIVATE-001\n",
            "data/program_folder.json": '{"folder": "/somewhere/private"}',
            "data/current_selections.json": "{}",
            "data/tlf_change_log.json": "[]",
            "data/studies.json": "{}",
            "data/git_usage.json": "{}",
            "data/versions/v1.json": "{}",
            "generated/t_private.sas": "* private;",
        }
        for rel, text in personal.items():
            (install / rel).write_text(text, encoding="utf-8")
        for name in P.SEED_DATA_FILES:
            (install / "data" / name).write_text("{}", encoding="utf-8")

        messages = []
        equal(P.migrate_legacy_state(install, work, log=messages.append), [],
              "no migration without a legacy marker or TLF_STUDIO_MIGRATE=1")
        check(messages and "would have copied" in messages[0],
              "skipped migration is logged with what it would have copied")
        P.ensure_seeded(install, work)
        for rel in personal:
            check(not (work / rel).exists(), f"{rel} is not copied to a new work folder")
        for name in P.SEED_DATA_FILES:
            check((work / "data" / name).is_file(), f"shared seed {name} is copied")

        (install / "tests").mkdir()
        (install / P.LEGACY_INSTALL_MARKER).write_text("", encoding="utf-8")
        equal(P.migrate_legacy_state(install, Path(temp) / "work2"), [],
              "a source checkout never migrates, even with the marker")


def test_program_names_are_sas_files():
    print("\nSample study program names")
    metadata = json.loads((ROOT / "data" / "tlf_metadata.json").read_text(encoding="utf-8"))
    pattern = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*\.sas$")
    bad = [r.get("tab_program_name") for r in metadata.get("reports", [])
           if not pattern.match(str(r.get("tab_program_name") or ""))]
    equal(bad, [], "every tab_program_name is a valid SAS file name")


def test_static_manual_allow_list():
    print("\nStatic files under user_manual/")
    import os
    from types import SimpleNamespace
    from unittest import mock

    with temp_dir() as temp, mock.patch.dict(os.environ, {"TLF_STUDIO_HOME":
                                             os.environ.get("TLF_STUDIO_HOME") or temp}):
        import tlf_server as server
    allowed = server.Handler._static_allowed
    for path in ("/user_manual/index.html", "/user_manual/manual.css",
                 "/user_manual/img/tabs.png"):
        check(allowed(SimpleNamespace(path=path)), f"{path} is served")
    for path in ("/user_manual/README.md", "/user_manual/source/build.py",
                 "/user_manual/source/body.html", "/user_manual/data/x.json",
                 "/user_manual/user-name.txt", "/user_manual/logs/a.log"):
        check(not allowed(SimpleNamespace(path=path)), f"{path} is not served")


def main():
    test_first_run_seeds_no_user_state()
    test_program_names_are_sas_files()
    test_static_manual_allow_list()
    test_run_progress_estimates()
    test_run_rtf_only_when_fresh()
    test_save_macros()
    test_state_without_git()
    test_run_folder_fallback()
    test_run_programs_regenerates()
    if not _failures:
        print("Run Programs progress and Save SAS Macros tests passed.")
    return int(bool(_failures))


if __name__ == "__main__":
    sys.exit(main())

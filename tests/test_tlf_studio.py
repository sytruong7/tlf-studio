# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""Focused regression tests for Run Programs progress."""

from pathlib import Path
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


def test_run_progress_estimates():
    print("\nRun Programs progress estimates")
    import tlf_run as RUN

    with tempfile.TemporaryDirectory() as folder:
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

    with tempfile.TemporaryDirectory() as server_home, mock.patch.dict(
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
                   'id="macroHint"', 'm_*.sas macro programs only',
                   'id="macroBrowse"', 'id="macroSave">Save Macros'):
        check(marker in page, f"macro dialog contains {marker}")
    check("'save-macros'" in (ROOT / "js/tlf-studio.js").read_text(encoding="utf-8"),
          "menu dispatches the macro action")
    check("api.saveMacros" in (ROOT / "js/tlf-api.js").read_text(encoding="utf-8"),
          "client exposes the macro save API")

    with tempfile.TemporaryDirectory() as temp:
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
                ("", "Choose a macro folder before saving SAS macros."),
                ("relative", "The macro folder must be an absolute path."),
                (root / "missing", "The macro folder does not exist."),
                (r"\\server\share", "The macro folder uses a network UNC path."),
                (source, "outside the app's SAS macro folder"),
                (source / "archive", "outside the app's SAS macro folder"),
            ):
                result, status = server.api_save_macros({}, {"folder": str(folder)})
                equal(int(status), 400, f"refuse invalid destination {folder}")
                check(message in result["error"], f"macro destination error for {folder}")
            with mock.patch.object(server.tempfile, "NamedTemporaryFile", side_effect=PermissionError("denied")):
                result, status = server.api_save_macros({}, body)
                equal(int(status), 400, "refuse unwritable macro destination")
                equal(result["error"], "The macro folder is not writable: denied", "macro write error")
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

    with tempfile.TemporaryDirectory() as temp:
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

    with tempfile.TemporaryDirectory() as temp:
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


def main():
    test_run_progress_estimates()
    test_save_macros()
    test_state_without_git()
    test_run_folder_fallback()
    if not _failures:
        print("Run Programs progress and Save SAS Macros tests passed.")
    return int(bool(_failures))


if __name__ == "__main__":
    sys.exit(main())

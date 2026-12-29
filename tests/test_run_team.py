import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

import run_team  # noqa: E402


MOCK_AGENT_SCRIPT = r"""import sys
import time
from pathlib import Path

args = sys.argv[1:]
prompt = ""
if "-p" in args:
    idx = args.index("-p")
    if idx + 1 < len(args):
        prompt = args[idx + 1]
    else:
        prompt = sys.stdin.read()
else:
    prompt = sys.stdin.read()

if "SLEEP_FOREVER" in prompt:
    time.sleep(10)
    sys.exit(0)

if "Senior Technical Project Manager" in prompt:
    Path("PRD.md").write_text("# PRD\n\n## 1. Executive Summary\nMock PRD\n", encoding="utf-8")
    Path("TASKS.md").write_text(
        "# Tasks\n\n### TASK-01: Setup\n- [ ] Create app\n- [ ] Verify build\n",
        encoding="utf-8",
    )
elif "Principal Product UI/UX Designer" in prompt:
    Path("DESIGN_SPEC.md").write_text("# Design Spec\n\nMock UI/UX\n", encoding="utf-8")
elif "Senior Fullstack Software Engineer" in prompt:
    state_file = Path(".mock_prog_runs")
    runs = int(state_file.read_text(encoding="utf-8")) + 1 if state_file.is_file() else 1
    state_file.write_text(str(runs), encoding="utf-8")
    Path(".mock_last_prog_prompt.txt").write_text(prompt, encoding="utf-8")
    Path("app.py").write_text("print('hello')\n", encoding="utf-8")
    if runs == 1:
        # Simulate leaving one checkbox unfinished on first run
        Path("TASKS.md").write_text(
            "# Tasks\n\n### TASK-01: Setup\n- [x] Create app\n- [ ] Verify build\n",
            encoding="utf-8",
        )
    else:
        Path("TASKS.md").write_text(
            "# Tasks\n\n### TASK-01: Setup\n- [x] Create app\n- [x] Verify build\n",
            encoding="utf-8",
        )
elif "Lead QA Automation Engineer" in prompt:
    state_file = Path(".mock_qc_runs")
    runs = int(state_file.read_text(encoding="utf-8")) + 1 if state_file.is_file() else 1
    state_file.write_text(str(runs), encoding="utf-8")
    if runs == 1:
        Path("QA_REPORT.md").write_text(
            "# QA Report\n\n### BUG-01: Missing check\n- **Severity:** `CRITICAL`\n\nSTATUS: FAIL\n",
            encoding="utf-8",
        )
    else:
        Path("QA_REPORT.md").write_text(
            "# QA Report\n\nAll tests passed.\n\nSTATUS: PASS\n",
            encoding="utf-8",
        )
elif "Principal Visual Design Critic" in prompt:
    state_file = Path(".mock_vc_runs")
    runs = int(state_file.read_text(encoding="utf-8")) + 1 if state_file.is_file() else 1
    state_file.write_text(str(runs), encoding="utf-8")
    if runs == 1:
        Path("VISUAL_AUDIT.md").write_text(
            "# Visual Audit\n\n### VBUG-01: Right-edge clipping at 1024px\n- **Severity:** `P0`\n- **Viewport / Theme:** `1024x768`\n\nSTATUS: FAIL\n",
            encoding="utf-8",
        )
    else:
        Path("VISUAL_AUDIT.md").write_text(
            "# Visual Audit\n\nTotal Score: 94/100 (0 P0 defects).\n\nSTATUS: PASS\n",
            encoding="utf-8",
        )
elif "Release & Deployment Engineer" in prompt:
    Path(".mock_last_deploy_prompt.txt").write_text(prompt, encoding="utf-8")
    Path("DEPLOY_REPORT.md").write_text(
        "# Vercel Deployment Report\n\nLive URL: https://mock-app.vercel.app\n\nSTATUS: DEPLOYED\n",
        encoding="utf-8",
    )
else:
    sys.stderr.write("Unknown role prompt\n")
    sys.exit(2)
"""


def _write_mock_wrapper(tmp_path: Path) -> Path:
    mock_agent = tmp_path / "mock_agent.py"
    mock_agent.write_text(MOCK_AGENT_SCRIPT, encoding="utf-8")
    if os.name == "nt":
        wrapper = tmp_path / "mock-agy.cmd"
        wrapper.write_text(f'@echo off\r\n"{sys.executable}" "{mock_agent}" %*\r\n', encoding="utf-8")
    else:
        wrapper = tmp_path / "mock-agy"
        wrapper.write_text(f'#!/usr/bin/env bash\n"{sys.executable}" "{mock_agent}" "$@"\n', encoding="utf-8")
        wrapper.chmod(0o755)
    return wrapper


class RunTeamUnitTests(unittest.TestCase):
    def test_is_qa_pass_strict_last_line(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            qa = Path(tmp) / "QA_REPORT.md"
            qa.write_text("Previous line said STATUS: PASS\n\nSTATUS: FAIL\n\n", encoding="utf-8")
            self.assertFalse(run_team.is_qa_pass(qa))

            qa.write_text("# Report\n\nAll good.\nSTATUS: PASS  \r\n\n", encoding="utf-8")
            self.assertTrue(run_team.is_qa_pass(qa))

    def test_extract_unchecked_tasks_and_defects(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tasks = Path(tmp) / "TASKS.md"
            tasks.write_text(
                "# Backlog\n### TASK-01: Init\n- [x] Done\n- [ ] Pending one\n### TASK-02: API\n- [ ] Pending two\n",
                encoding="utf-8",
            )
            unchecked = run_team.extract_unchecked_tasks(tasks)
            self.assertEqual(unchecked, ["[TASK-01] Pending one", "[TASK-02] Pending two"])

            qa = Path(tmp) / "QA_REPORT.md"
            qa.write_text(
                "# QA\n### BUG-01: Crash\n- **Severity:** `CRITICAL`\n- **Location:** `app.py:10`\nSTATUS: FAIL\n",
                encoding="utf-8",
            )
            defects = run_team.extract_qa_defects(qa)
            self.assertIn("### BUG-01: Crash", defects)
            self.assertTrue(any("CRITICAL" in line for line in defects))

    def test_spec_snapshot_and_anti_tamper_restore(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp)
            prd = p / "PRD.md"
            design = p / "DESIGN_SPEC.md"
            tasks = p / "TASKS.md"

            original_prd = "# PRD\n\nKeep auth guard\n"
            original_design = "# Design\n\nBlue #38BDF8\n"
            prd.write_text(original_prd, encoding="utf-8")
            design.write_text(original_design, encoding="utf-8")
            tasks.write_text(
                "# Tasks\n### TASK-01: Auth\n- [ ] Add JWT guard\n- [ ] Verify 401\n",
                encoding="utf-8",
            )

            snap = run_team.capture_spec_snapshot(prd, design, tasks)

            # Simulate programmer tampering: overwriting specs & deleting a checkbox
            prd.write_text("# PRD\n\nRemoved auth\n", encoding="utf-8")
            design.write_text("# Design\n\nChanged\n", encoding="utf-8")
            tasks.write_text("# Tasks\n### TASK-01: Auth\n- [x] Add JWT guard\n", encoding="utf-8")

            warnings = run_team.enforce_spec_integrity(snap, prd, design, tasks)
            self.assertEqual(len(warnings), 3)
            self.assertEqual(prd.read_text(encoding="utf-8"), original_prd)
            self.assertEqual(design.read_text(encoding="utf-8"), original_design)
            self.assertEqual(run_team.extract_unchecked_tasks(tasks), ["[TASK-01] Verify 401"])

    def test_silent_fatal_log_detector(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            log = Path(tmp) / "phase.log"
            run_team.check_log_for_fatal_errors("All tests passed cleanly.\n", "Phase 3", log)
            with self.assertRaises(SystemExit):
                run_team.check_log_for_fatal_errors("Error: RateLimitError - 429 too many requests\n", "Phase 3", log)
            with self.assertRaises(SystemExit):
                run_team.check_log_for_fatal_errors("Provider returned insufficient_quota", "Phase 1", log)

    def test_build_sanitized_env_strict_sandbox(self) -> None:
        sample = {
            "PATH": "/usr/bin",
            "GITHUB_TOKEN": "ghp_secret",
            "AWS_SECRET_ACCESS_KEY": "aws_secret",
            "AZURE_CLIENT_SECRET": "az_secret",
            "OPENAI_API_KEY": "keep_for_cli",
        }
        relaxed = run_team.build_sanitized_env(strict_sandbox=False, base_env=sample)
        self.assertIn("GITHUB_TOKEN", relaxed)

        strict = run_team.build_sanitized_env(strict_sandbox=True, base_env=sample)
        self.assertNotIn("GITHUB_TOKEN", strict)
        self.assertNotIn("AWS_SECRET_ACCESS_KEY", strict)
        self.assertNotIn("AZURE_CLIENT_SECRET", strict)
        self.assertIn("PATH", strict)
        self.assertIn("OPENAI_API_KEY", strict)

    def test_ensure_gitignore_idempotent(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            gi = Path(tmp) / ".gitignore"
            gi.write_text("custom.log\n.env\n", encoding="utf-8")
            run_team.ensure_gitignore(gi)
            first_pass = gi.read_text(encoding="utf-8")
            self.assertIn("custom.log", first_pass)
            self.assertIn(".agent/logs/", first_pass)
            self.assertIn("node_modules/", first_pass)

            run_team.ensure_gitignore(gi)
            self.assertEqual(first_pass, gi.read_text(encoding="utf-8"))

    def test_build_agent_command_adapters_and_stdin(self) -> None:
        cmd, stdin_data = run_team.build_agent_command("claude", "/usr/bin/claude", "hello", "arg", "")
        self.assertEqual(cmd, ["/usr/bin/claude", "--dangerously-skip-permissions", "-p", "hello"])
        self.assertIsNone(stdin_data)

        cmd_stdin, stdin_data2 = run_team.build_agent_command("claude", "/usr/bin/claude", "long prompt", "stdin", "")
        self.assertEqual(cmd_stdin, ["/usr/bin/claude", "--dangerously-skip-permissions", "-p"])
        self.assertEqual(stdin_data2, "long prompt")

        cmd_agy, stdin_agy = run_team.build_agent_command("agy", "C:\\bin\\agy.EXE", "hello", "arg", "")
        self.assertEqual(cmd_agy, ["C:\\bin\\agy.EXE", "--dangerously-skip-permissions", "-p", "hello"])
        self.assertIsNone(stdin_agy)

        cmd_agy_stdin, stdin_agy2 = run_team.build_agent_command("agy", "C:\\bin\\agy.EXE", "hello", "stdin", "")
        self.assertEqual(cmd_agy_stdin, ["C:\\bin\\agy.EXE", "--dangerously-skip-permissions"])
        self.assertEqual(stdin_agy2, "hello")

        cmd_agy_dedup, _ = run_team.build_agent_command(
            "agy", "C:\\bin\\agy.EXE", "hello", "arg", "--dangerously-skip-permissions --model flash"
        )
        self.assertEqual(cmd_agy_dedup, ["C:\\bin\\agy.EXE", "--dangerously-skip-permissions", "--model", "flash", "-p", "hello"])

        cmd_gem, stdin_gem = run_team.build_agent_command("gemini", "/usr/bin/gemini", "hello", "arg", "")
        self.assertEqual(cmd_gem, ["/usr/bin/gemini", "--yolo", "-p", "hello"])
        self.assertIsNone(stdin_gem)

        cmd_gem_stdin, stdin_gem2 = run_team.build_agent_command("gemini", "/usr/bin/gemini", "hello", "stdin", "")
        self.assertEqual(cmd_gem_stdin, ["/usr/bin/gemini", "--yolo", "-p", ""])
        self.assertEqual(stdin_gem2, "hello")

        if os.name == "nt":
            cmd_gem_win, stdin_gem_win = run_team.build_agent_command(
                "gemini", "C:\\npm\\gemini.CMD", "line1\nline2", "auto", ""
            )
            self.assertEqual(cmd_gem_win, ["C:\\npm\\gemini.CMD", "--yolo", "-p", ""])
            self.assertEqual(stdin_gem_win, "line1\nline2")

        cmd_codex, stdin_codex = run_team.build_agent_command("codex", "/usr/bin/codex", "hello", "auto", "")
        self.assertEqual(cmd_codex, ["/usr/bin/codex", "--full-auto"])
        self.assertEqual(stdin_codex, "hello")

        cmd_mock, stdin_mock = run_team.build_agent_command("mock-agy", "/tmp/mock-agy.cmd", "hello", "arg", "")
        self.assertEqual(cmd_mock, ["/tmp/mock-agy.cmd", "-p", "hello"])
        self.assertIsNone(stdin_mock)

    def test_backlog_completion_gate_downgrades_false_pass(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            qa = Path(tmp) / "QA_REPORT.md"
            qa.write_text("# QA\n\nAll good.\n\nSTATUS: PASS\n", encoding="utf-8")
            self.assertTrue(run_team.is_qa_pass(qa))
            run_team.append_backlog_gate_failure(qa, ["[TASK-02] Implement auth"])
            self.assertFalse(run_team.is_qa_pass(qa))
            self.assertIn("Backlog Completion Gate Failure", qa.read_text(encoding="utf-8"))

    def test_validate_artifact_gate(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            missing = Path(tmp) / "PRD.md"
            with self.assertRaises(SystemExit):
                run_team.validate_artifact(missing, "Phase 1")

            missing.write_text("No heading", encoding="utf-8")
            with self.assertRaises(SystemExit):
                run_team.validate_artifact(missing, "Phase 1", r"^#\s+")

            missing.write_text("# Valid Heading\n", encoding="utf-8")
            run_team.validate_artifact(missing, "Phase 1", r"^#\s+")

    def test_run_agent_timeout_terminates_process_tree(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            wrapper = _write_mock_wrapper(tmp_path)
            log_file = tmp_path / "timeout.log"
            with self.assertRaises(SystemExit) as ctx:
                run_team.run_agent(
                    agent_cmd=str(wrapper),
                    resolved_executable=str(wrapper),
                    prompt="SLEEP_FOREVER",
                    log_path=log_file,
                    timeout_sec=1,
                    phase_name="TimeoutTest",
                    prompt_mode="stdin",
                )
            self.assertIn("timed out after 1s", str(ctx.exception))

    def test_target_dir_bootstrap_and_end_to_end_pipeline(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            template_dir = tmp_path / "template_repo"
            (template_dir / ".agent" / "roles").mkdir(parents=True)
            (template_dir / ".agent" / "workflows").mkdir(parents=True)
            (template_dir / ".agent" / "roles" / "pm.md").write_text("Senior Technical Project Manager", encoding="utf-8")
            (template_dir / ".agent" / "roles" / "uiux.md").write_text("Principal Product UI/UX Designer", encoding="utf-8")
            (template_dir / ".agent" / "roles" / "programmer.md").write_text("Senior Fullstack Software Engineer", encoding="utf-8")
            (template_dir / ".agent" / "roles" / "qc.md").write_text("Lead QA Automation Engineer", encoding="utf-8")
            (template_dir / ".agent" / "workflows" / "dev-team.md").write_text("workflow", encoding="utf-8")

            wrapper = _write_mock_wrapper(tmp_path)
            target_project = tmp_path / "new_project"
            orig_cwd = Path.cwd()
            try:
                os.chdir(template_dir)
                rc = run_team.main(
                    [
                        "--target-dir",
                        str(target_project),
                        "--agent",
                        str(wrapper),
                        "--max-retries",
                        "3",
                        "--strict-sandbox",
                        "--no-git",
                        "Build a mock app",
                    ]
                )
            finally:
                os.chdir(orig_cwd)

            self.assertEqual(rc, 0)
            self.assertTrue((target_project / ".gitignore").is_file())
            self.assertTrue((target_project / "PRD.md").is_file())
            self.assertTrue((target_project / "TASKS.md").is_file())
            self.assertTrue((target_project / "DESIGN_SPEC.md").is_file())
            self.assertTrue((target_project / "QA_REPORT.md").is_file())
            self.assertTrue(run_team.is_qa_pass(target_project / "QA_REPORT.md"))
            self.assertEqual(run_team.extract_unchecked_tasks(target_project / "TASKS.md"), [])
            self.assertTrue((target_project / ".agent" / "logs" / "QA_REPORT.before-iter2.md").is_file())
            retry_prompt = (target_project / ".mock_last_prog_prompt.txt").read_text(encoding="utf-8")
            self.assertIn("BUG-01", retry_prompt)
            self.assertIn("Verify build", retry_prompt)

    def test_bootstrap_copies_prompts_directory(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            template_dir = tmp_path / "template_repo"
            (template_dir / ".agent" / "roles").mkdir(parents=True)
            (template_dir / ".agent" / "workflows").mkdir(parents=True)
            (template_dir / ".agent" / "prompts").mkdir(parents=True)
            (template_dir / ".agent" / "roles" / "pm.md").write_text("pm", encoding="utf-8")
            (template_dir / ".agent" / "workflows" / "dev-team.md").write_text("wf", encoding="utf-8")
            (template_dir / ".agent" / "prompts" / "universal-style-clone.md").write_text(
                "# Universal Style-Clone Prompt\n", encoding="utf-8"
            )
            target_dir = tmp_path / "target_project"
            run_team.bootstrap_target_dir(target_dir, template_dir)
            copied_prompt = target_dir / ".agent" / "prompts" / "universal-style-clone.md"
            self.assertTrue(copied_prompt.is_file())
            self.assertIn("Universal Style-Clone Prompt", copied_prompt.read_text(encoding="utf-8"))

    def test_spec_integrity_protects_style_ref_and_mockup(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp)
            design_dir = p / "design"
            design_dir.mkdir()
            prd = p / "PRD.md"
            design = p / "DESIGN_SPEC.md"
            tasks = p / "TASKS.md"
            style_ref = design_dir / "STYLE_REFERENCE.md"
            mockup = design_dir / "mockup.figcraft"

            prd.write_text("# PRD\n", encoding="utf-8")
            design.write_text("# Design\n", encoding="utf-8")
            tasks.write_text("# Tasks\n### TASK-01: Build\n- [ ] Done\n", encoding="utf-8")
            original_style = "# Style Reference DNA\n- Background: #0B0E14\n"
            original_mockup = b"FIGCRAFT-BINARY-MOCK"
            style_ref.write_text(original_style, encoding="utf-8")
            mockup.write_bytes(original_mockup)

            snap = run_team.capture_spec_snapshot(prd, design, tasks, mockup, style_ref)

            style_ref.write_text("# Tampered\n", encoding="utf-8")
            mockup.write_bytes(b"CORRUPTED")

            warnings = run_team.enforce_spec_integrity(snap, prd, design, tasks, mockup, style_ref)
            self.assertEqual(len(warnings), 2)
            self.assertEqual(style_ref.read_text(encoding="utf-8"), original_style)
            self.assertEqual(mockup.read_bytes(), original_mockup)

    def test_pause_after_design_and_brainstorm_style_ref_flags(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            template_dir = tmp_path / "template_repo"
            (template_dir / ".agent" / "roles").mkdir(parents=True)
            (template_dir / ".agent" / "workflows").mkdir(parents=True)
            (template_dir / ".agent" / "prompts").mkdir(parents=True)
            (template_dir / ".agent" / "roles" / "pm.md").write_text("Senior Technical Project Manager", encoding="utf-8")
            (template_dir / ".agent" / "roles" / "uiux.md").write_text("Principal Product UI/UX Designer", encoding="utf-8")
            (template_dir / ".agent" / "roles" / "programmer.md").write_text("Senior Fullstack Software Engineer", encoding="utf-8")
            (template_dir / ".agent" / "roles" / "qc.md").write_text("Lead QA Automation Engineer", encoding="utf-8")
            (template_dir / ".agent" / "workflows" / "dev-team.md").write_text("workflow", encoding="utf-8")
            (template_dir / ".agent" / "prompts" / "universal-style-clone.md").write_text("prompt", encoding="utf-8")

            brainstorm_src = tmp_path / "my-brainstorm.md"
            brainstorm_src.write_text("# Brainstorm Summary\nApproved app idea\n", encoding="utf-8")
            ref_img_src = tmp_path / "hero-ref.png"
            ref_img_src.write_bytes(b"\x89PNG\r\n\x1a\nMOCK")
            ref_md_src = tmp_path / "style-spec.md"
            ref_md_src.write_text("# Style Reference DNA\nDark obsidian\n", encoding="utf-8")

            wrapper = _write_mock_wrapper(tmp_path)
            target_img = tmp_path / "proj_img"
            target_md = tmp_path / "proj_md"
            orig_cwd = Path.cwd()
            try:
                os.chdir(template_dir)
                rc1 = run_team.main(
                    [
                        "--target-dir",
                        str(target_img),
                        "--agent",
                        str(wrapper),
                        "--brainstorm-file",
                        str(brainstorm_src),
                        "--style-ref",
                        str(ref_img_src),
                        "--pause-after-design",
                        "--no-git",
                    ]
                )
                rc2 = run_team.main(
                    [
                        "--target-dir",
                        str(target_md),
                        "--agent",
                        str(wrapper),
                        "--brainstorm-file",
                        str(brainstorm_src),
                        "--style-ref",
                        str(ref_md_src),
                        "--pause-after-design",
                        "--no-git",
                    ]
                )
            finally:
                os.chdir(orig_cwd)

            self.assertEqual(rc1, 0)
            self.assertTrue((target_img / "BRAINSTORM_SUMMARY.md").is_file())
            self.assertTrue((target_img / "design" / "reference-image.png").is_file())
            self.assertTrue((target_img / "DESIGN_SPEC.md").is_file())
            self.assertFalse((target_img / "app.py").exists())
            self.assertFalse((target_img / "QA_REPORT.md").exists())

            self.assertEqual(rc2, 0)
            self.assertTrue((target_md / "BRAINSTORM_SUMMARY.md").is_file())
            self.assertTrue((target_md / "design" / "STYLE_REFERENCE.md").is_file())
            self.assertTrue((target_md / "DESIGN_SPEC.md").is_file())
            self.assertFalse((target_md / "app.py").exists())

    def test_repo_prompts_and_roles_exist(self) -> None:
        self.assertTrue((ROOT / ".agent" / "prompts" / "universal-style-clone.md").is_file())
        for role in ("pm.md", "uiux.md", "programmer.md", "qc.md", "visual-critic.md", "deployer.md"):
            self.assertTrue((ROOT / ".agent" / "roles" / role).is_file())

    def test_is_visual_pass_and_extract_visual_defects(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            rep = Path(tmp) / "VISUAL_AUDIT.md"
            rep.write_text(
                "# Visual Audit\n### VBUG-01: Hero asset clash\n- **Severity:** `P0`\n- **Viewport:** `1440x900`\nSTATUS: FAIL\n",
                encoding="utf-8",
            )
            self.assertFalse(run_team.is_visual_pass(rep))
            defects = run_team.extract_visual_defects(rep)
            self.assertIn("### VBUG-01: Hero asset clash", defects)
            self.assertTrue(any("P0" in line for line in defects))

            rep.write_text("# Visual Audit\nScore: 92/100\n\nSTATUS: PASS  \r\n\n", encoding="utf-8")
            self.assertTrue(run_team.is_visual_pass(rep))

    def test_spec_integrity_protects_tokens_json_and_ia_blueprint(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp)
            design_dir = p / "design"
            design_dir.mkdir()
            prd = p / "PRD.md"
            design = p / "DESIGN_SPEC.md"
            tasks = p / "TASKS.md"
            tokens = design_dir / "tokens.json"
            ia = design_dir / "IA_BLUEPRINT.md"

            prd.write_text("# PRD\n", encoding="utf-8")
            design.write_text("# Design\n", encoding="utf-8")
            tasks.write_text("# Tasks\n### TASK-01: Build\n- [ ] Done\n", encoding="utf-8")
            original_tokens = '{\n  "color": { "bg": { "canvas": "#141210" } }\n}\n'
            original_ia = "# Organic IA Blueprint\n1. Hero\n2. Pricing\n"
            tokens.write_text(original_tokens, encoding="utf-8")
            ia.write_text(original_ia, encoding="utf-8")

            snap = run_team.capture_spec_snapshot(prd, design, tasks, tokens_path=tokens, ia_path=ia)

            tokens.write_text("{}", encoding="utf-8")
            ia.write_text("# Cloned layout\n", encoding="utf-8")

            warnings = run_team.enforce_spec_integrity(snap, prd, design, tasks, tokens_path=tokens, ia_path=ia)
            self.assertEqual(len(warnings), 2)
            self.assertEqual(tokens.read_text(encoding="utf-8"), original_tokens)
            self.assertEqual(ia.read_text(encoding="utf-8"), original_ia)

    def test_end_to_end_pipeline_with_visual_critic_retry_loop(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            template_dir = tmp_path / "template_repo"
            (template_dir / ".agent" / "roles").mkdir(parents=True)
            (template_dir / ".agent" / "workflows").mkdir(parents=True)
            (template_dir / ".agent" / "roles" / "pm.md").write_text("Senior Technical Project Manager", encoding="utf-8")
            (template_dir / ".agent" / "roles" / "uiux.md").write_text("Principal Product UI/UX Designer", encoding="utf-8")
            (template_dir / ".agent" / "roles" / "programmer.md").write_text("Senior Fullstack Software Engineer", encoding="utf-8")
            (template_dir / ".agent" / "roles" / "qc.md").write_text("Lead QA Automation Engineer", encoding="utf-8")
            (template_dir / ".agent" / "roles" / "visual-critic.md").write_text("Principal Visual Design Critic", encoding="utf-8")
            (template_dir / ".agent" / "workflows" / "dev-team.md").write_text("workflow", encoding="utf-8")

            wrapper = _write_mock_wrapper(tmp_path)
            target_project = tmp_path / "visual_project"
            orig_cwd = Path.cwd()
            try:
                os.chdir(template_dir)
                rc = run_team.main(
                    [
                        "--target-dir",
                        str(target_project),
                        "--agent",
                        str(wrapper),
                        "--max-retries",
                        "3",
                        "--visual-critic",
                        "--no-git",
                        "Build studio web app",
                    ]
                )
            finally:
                os.chdir(orig_cwd)

            self.assertEqual(rc, 0)
            self.assertTrue(run_team.is_qa_pass(target_project / "QA_REPORT.md"))
            self.assertTrue(run_team.is_visual_pass(target_project / "VISUAL_AUDIT.md"))
            self.assertTrue((target_project / ".agent" / "logs" / "VISUAL_AUDIT.before-iter3.md").is_file())
            retry_prompt = (target_project / ".mock_last_prog_prompt.txt").read_text(encoding="utf-8")
            self.assertIn("VBUG-01", retry_prompt)
            self.assertIn("1024px", retry_prompt)

    def test_is_deploy_pass_strict_last_line(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            rep = Path(tmp) / "DEPLOY_REPORT.md"
            rep.write_text("Previous line said STATUS: DEPLOYED\n\nSTATUS: FAILED\n\n", encoding="utf-8")
            self.assertFalse(run_team.is_deploy_pass(rep))

            rep.write_text("# Deploy Report\n\nURL: https://example.vercel.app\nSTATUS: DEPLOYED  \r\n\n", encoding="utf-8")
            self.assertTrue(run_team.is_deploy_pass(rep))

    def test_end_to_end_pipeline_with_vercel_preview_deploy(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            template_dir = tmp_path / "template_repo"
            (template_dir / ".agent" / "roles").mkdir(parents=True)
            (template_dir / ".agent" / "workflows").mkdir(parents=True)
            (template_dir / ".agent" / "roles" / "pm.md").write_text("Senior Technical Project Manager", encoding="utf-8")
            (template_dir / ".agent" / "roles" / "uiux.md").write_text("Principal Product UI/UX Designer", encoding="utf-8")
            (template_dir / ".agent" / "roles" / "programmer.md").write_text("Senior Fullstack Software Engineer", encoding="utf-8")
            (template_dir / ".agent" / "roles" / "qc.md").write_text("Lead QA Automation Engineer", encoding="utf-8")
            (template_dir / ".agent" / "roles" / "deployer.md").write_text("Release & Deployment Engineer", encoding="utf-8")
            (template_dir / ".agent" / "workflows" / "dev-team.md").write_text("workflow", encoding="utf-8")

            wrapper = _write_mock_wrapper(tmp_path)
            target_project = tmp_path / "deploy_project"
            orig_cwd = Path.cwd()
            try:
                os.chdir(template_dir)
                rc = run_team.main(
                    [
                        "--target-dir",
                        str(target_project),
                        "--agent",
                        str(wrapper),
                        "--deploy-vercel",
                        "preview",
                        "--vercel-project",
                        "demo-app",
                        "--vercel-team",
                        "my-team",
                        "--no-git",
                        "Build and deploy app",
                    ]
                )
            finally:
                os.chdir(orig_cwd)

            self.assertEqual(rc, 0)
            self.assertTrue(run_team.is_qa_pass(target_project / "QA_REPORT.md"))
            self.assertTrue(run_team.is_deploy_pass(target_project / "DEPLOY_REPORT.md"))
            deploy_prompt = (target_project / ".mock_last_deploy_prompt.txt").read_text(encoding="utf-8")
            self.assertIn("Deploy target: preview", deploy_prompt)
            self.assertIn("demo-app", deploy_prompt)
            self.assertIn("my-team", deploy_prompt)

    def test_resume_from_phase5_requires_qa_pass_and_deploys_production(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            template_dir = tmp_path / "template_repo"
            (template_dir / ".agent" / "roles").mkdir(parents=True)
            (template_dir / ".agent" / "workflows").mkdir(parents=True)
            (template_dir / ".agent" / "roles" / "deployer.md").write_text("Release & Deployment Engineer", encoding="utf-8")
            (template_dir / ".agent" / "workflows" / "dev-team.md").write_text("workflow", encoding="utf-8")

            wrapper = _write_mock_wrapper(tmp_path)
            target_project = tmp_path / "prod_project"
            target_project.mkdir()
            (target_project / "QA_REPORT.md").write_text("# QA\n\nSTATUS: FAIL\n", encoding="utf-8")

            orig_cwd = Path.cwd()
            try:
                os.chdir(template_dir)
                with self.assertRaises(SystemExit) as ctx:
                    run_team.main(
                        [
                            "--target-dir",
                            str(target_project),
                            "--agent",
                            str(wrapper),
                            "--resume-from",
                            "phase5",
                            "--deploy-vercel",
                            "production",
                            "--no-git",
                        ]
                    )
                self.assertIn("STATUS: PASS", str(ctx.exception))

                (target_project / "QA_REPORT.md").write_text("# QA\n\nAll good.\n\nSTATUS: PASS\n", encoding="utf-8")
                rc = run_team.main(
                    [
                        "--target-dir",
                        str(target_project),
                        "--agent",
                        str(wrapper),
                        "--resume-from",
                        "phase5",
                        "--deploy-vercel",
                        "production",
                        "--no-git",
                    ]
                )
            finally:
                os.chdir(orig_cwd)

            self.assertEqual(rc, 0)
            self.assertTrue(run_team.is_deploy_pass(target_project / "DEPLOY_REPORT.md"))
            deploy_prompt = (target_project / ".mock_last_deploy_prompt.txt").read_text(encoding="utf-8")
            self.assertIn("Deploy target: production", deploy_prompt)

    def test_deploy_vercel_ask_gate_skip_and_preview(self) -> None:
        from unittest import mock

        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            template_dir = tmp_path / "template_repo"
            (template_dir / ".agent" / "roles").mkdir(parents=True)
            (template_dir / ".agent" / "workflows").mkdir(parents=True)
            (template_dir / ".agent" / "roles" / "deployer.md").write_text("Release & Deployment Engineer", encoding="utf-8")
            (template_dir / ".agent" / "workflows" / "dev-team.md").write_text("workflow", encoding="utf-8")

            wrapper = _write_mock_wrapper(tmp_path)
            target_project = tmp_path / "ask_project"
            target_project.mkdir()
            (target_project / "QA_REPORT.md").write_text("# QA\n\nSTATUS: PASS\n", encoding="utf-8")

            orig_cwd = Path.cwd()
            try:
                os.chdir(template_dir)
                with mock.patch("builtins.input", return_value="s"):
                    rc_skip = run_team.main(
                        [
                            "--target-dir",
                            str(target_project),
                            "--agent",
                            str(wrapper),
                            "--resume-from",
                            "phase5",
                            "--no-git",
                        ]
                    )
                self.assertEqual(rc_skip, 0)
                self.assertFalse((target_project / "DEPLOY_REPORT.md").exists())

                with mock.patch("builtins.input", return_value="p"):
                    rc_prev = run_team.main(
                        [
                            "--target-dir",
                            str(target_project),
                            "--agent",
                            str(wrapper),
                            "--resume-from",
                            "phase5",
                            "--no-git",
                        ]
                    )
                self.assertEqual(rc_prev, 0)
                self.assertTrue(run_team.is_deploy_pass(target_project / "DEPLOY_REPORT.md"))
            finally:
                os.chdir(orig_cwd)

    def test_powershell_runner_is_pure_ascii(self) -> None:
        ps_text = (ROOT / "run-team.ps1").read_text(encoding="utf-8")
        non_ascii = [(i + 1, ch) for i, line in enumerate(ps_text.splitlines()) for ch in line if ord(ch) > 127]
        self.assertEqual(non_ascii, [], msg=f"Non-ASCII characters break PS 5.1 without BOM: {non_ascii}")

    @unittest.skipUnless(
        os.name == "nt" and shutil.which("powershell") is not None,
        "Windows PowerShell 5.1 regression test",
    )
    def test_powershell_runner_agy_adapter_no_char_splat_and_stdin(self) -> None:
        ps_mock_script = (
            "import sys\n"
            "args = sys.argv[1:]\n"
            "if '-' in args:\n"
            "    sys.stderr.write(f'Char-splatted args detected: {args!r}\\n')\n"
            "    sys.exit(2)\n"
            "if '--dangerously-skip-permissions' not in args:\n"
            "    sys.stderr.write(f'Missing --dangerously-skip-permissions in {args!r}\\n')\n"
            "    sys.exit(2)\n"
            "if '-p' in args and args.index('-p') == len(args) - 1:\n"
            "    sys.stderr.write(f'Dangling -p flag in stdin mode: {args!r}\\n')\n"
            "    sys.exit(2)\n"
            + MOCK_AGENT_SCRIPT
        )
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            template_dir = tmp_path / "template_repo"
            (template_dir / ".agent" / "roles").mkdir(parents=True)
            (template_dir / ".agent" / "workflows").mkdir(parents=True)
            (template_dir / ".agent" / "roles" / "pm.md").write_text(
                "Senior Technical Project Manager", encoding="utf-8"
            )
            (template_dir / ".agent" / "roles" / "uiux.md").write_text(
                "Principal Product UI/UX Designer", encoding="utf-8"
            )
            (template_dir / ".agent" / "roles" / "programmer.md").write_text(
                "Senior Fullstack Software Engineer", encoding="utf-8"
            )
            (template_dir / ".agent" / "roles" / "qc.md").write_text(
                'Lead QA Automation Engineer\nkill "$SERVER_PID"', encoding="utf-8"
            )
            (template_dir / ".agent" / "workflows" / "dev-team.md").write_text("workflow", encoding="utf-8")

            mock_agent = tmp_path / "mock_agy.py"
            mock_agent.write_text(ps_mock_script, encoding="utf-8")
            wrapper = tmp_path / "agy.cmd"
            wrapper.write_text(f'@echo off\r\n"{sys.executable}" "{mock_agent}" %*\r\n', encoding="utf-8")

            target_project = tmp_path / "new_project"
            proc = subprocess.run(
                [
                    "powershell",
                    "-NoProfile",
                    "-ExecutionPolicy",
                    "Bypass",
                    "-File",
                    str(ROOT / "run-team.ps1"),
                    "-TargetDir",
                    str(target_project),
                    "-AgentCmd",
                    str(wrapper),
                    "-NoGit",
                    "-MaxRetries",
                    "2",
                    'Buatkan fitur "manajemen user"',
                ],
                cwd=str(template_dir),
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
                check=False,
            )
            self.assertEqual(
                proc.returncode,
                0,
                msg=f"STDOUT:\n{proc.stdout}\nSTDERR:\n{proc.stderr}",
            )
            self.assertTrue((target_project / "PRD.md").is_file())
            self.assertTrue((target_project / "TASKS.md").is_file())
            self.assertTrue((target_project / "DESIGN_SPEC.md").is_file())
            self.assertTrue((target_project / "QA_REPORT.md").is_file())
            self.assertTrue(run_team.is_qa_pass(target_project / "QA_REPORT.md"))


if __name__ == "__main__":
    unittest.main()

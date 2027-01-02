"""Unit tests for tooling/check_docs_hygiene.py.

Run either:
    python3 -m unittest tooling/test_check_docs_hygiene.py
    python3 -m unittest discover -s tooling -p 'test_*.py'
"""

from __future__ import annotations

import contextlib
import io
from pathlib import Path
import sys
import tempfile
import unittest

TOOLING_DIR = Path(__file__).resolve().parent
REPO_ROOT = TOOLING_DIR.parent
if str(TOOLING_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLING_DIR))

import check_docs_hygiene as hygiene  # noqa: E402


class _TempRepoMixin:
    def make_repo(self) -> Path:
        td = tempfile.TemporaryDirectory()
        self.addCleanup(td.cleanup)
        root = Path(td.name)
        self.write(root, "AGENTS.md", (
            "# AGENTS.md\n\n"
            "See [arch](docs/architecture.md) and [review](.agents/skills/review/SKILL.md).\n"
            "Run `python3 tooling/check_docs_hygiene.py` and keep `app/build/` untracked.\n"
        ))
        self.write(root, "CONTRIBUTING.md", "# Contributing\n\nSee [AGENTS](AGENTS.md).\n")
        self.write(root, "docs/architecture.md", (
            "# Architecture\n\n"
            "- [Bridge](design/bridge-contract.md)\n"
            "- [OHOS](design/harmonyos/README.md)\n"
        ))
        self.write(root, "docs/design/bridge-contract.md", "# Bridge\n")
        self.write(root, "docs/design/harmonyos/README.md", (
            "# OHOS\n\n- [Runtime](runtime-architecture.md)\n"
        ))
        self.write(root, "docs/design/harmonyos/runtime-architecture.md", "# Runtime\n")
        self.write(root, "docs/maintenance/dsh022-saved-preset-migration.md", "# Migration\n")
        self.write(root, "docs/maintenance/provider-quirks.md", "# Quirks\n")
        self.write(root, "docs/maintenance/runtime-invariants.md", "# Invariants\n")
        self.write(root, "tooling/check_docs_hygiene.py", "# stub\n")
        self.write(root, ".agents/skills/review/SKILL.md", (
            "---\nname: review\ndescription: Review changes\n---\n\n"
            "Read [AGENTS](../../../AGENTS.md).\n"
        ))
        return root

    @staticmethod
    def write(root: Path, rel: str, content: str) -> Path:
        p = root / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(content, encoding="utf-8")
        return p


class DocsHygieneTest(_TempRepoMixin, unittest.TestCase):
    def test_clean_repo_passes_cli(self):
        root = self.make_repo()
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            code = hygiene.main(["--repo-root", str(root)])
        self.assertEqual(code, 0)
        self.assertIn("OK", buf.getvalue())

    def test_entry_links_catches_broken_md_link_and_backtick_path(self):
        root = self.make_repo()
        self.write(root, "docs/architecture.md", (
            "# Architecture\n\n"
            "- [Bridge](design/bridge-contract.md)\n"
            "- [Missing](design/does-not-exist.md)\n"
            "- Bad path `runtime/runtime_state.dart` and `python3 tooling/missing.py`\n"
            "- Escape [out](../../outside.md)\n"
            "```sh\n"
            "# Inside code fence: [fake](nope.md) `runtime/nope.dart`\n"
            "```\n"
            "- Ignored: `app/build/out`, `app/android/key.properties`, `docs/_wip/`, "
            "`app/assets/skills/*`, `packages/<pkg>`, `[code](not-a-link.md)`\n"
            "- External: [site](https://example.com/x.md) and [anchor](#section)\n"
        ))
        vs = hygiene.check_entry_links(root)
        msgs = [v.message for v in vs]
        self.assertEqual(len(vs), 4, msgs)
        self.assertTrue(any("design/does-not-exist.md" in m for m in msgs))
        self.assertTrue(any("runtime/runtime_state.dart" in m for m in msgs))
        self.assertTrue(any("tooling/missing.py" in m for m in msgs))
        self.assertTrue(any("escapes repository root" in m for m in msgs))

    def test_source_doc_links_checks_comments_not_strings(self):
        root = self.make_repo()
        # Dart: valid ref, broken ref, string literal fake ref, raw string, upstream ref.
        self.write(root, "app/lib/sample.dart", (
            "// Valid: docs/design/bridge-contract.md\n"
            "/// Broken: docs/design/gone.md\n"
            "/* Block broken: docs/maintenance/old-contract.md */\n"
            "// Wire (upstream docs/device-pairing-v1.md\n"
            "// and docs/network.md)\n"
            "const msg = 'see docs/launch.md and // docs/fake.md';\n"
            "final re = r'\\\\' + 'docs/not-a-comment.md';\n"
            "const url = 'https://example.com/docs/remote.md';\n"
        ))
        # Python: module docstring broken ref + # comment broken ref + test string literal ignored.
        self.write(root, "tooling/sample.py", (
            '"""Module ref (docs/design/missing-py.md)."""\n'
            "# Comment broken: docs/design/missing-hash.md\n"
            "def f():\n"
            "    return 'docs/guide/zh/01-engine.md'\n"
        ))
        # Shell + XML broken refs.
        self.write(root, "tooling/sample.sh", (
            "#!/bin/sh\n"
            "echo 'docs/ignored.md'\n"
            "# see docs/design/missing-sh.md\n"
        ))
        self.write(root, "app/android/sample.xml", (
            "<!-- see docs/design/missing-xml.md -->\n"
            "<tag attr=\"docs/not-comment.md\"/>\n"
        ))
        # Subpackage-relative docs/ reference should resolve.
        self.write(root, "packages/dsh_tavern/pubspec.yaml", (
            "# Canvas contract (docs/SPRESET-HOST.md).\nname: dsh_tavern\n"
        ))
        self.write(root, "packages/dsh_tavern/docs/SPRESET-HOST.md", "# Host\n")
        # Generated/vendored paths skipped.
        self.write(root, "packages/dartssh2/lib/foo.dart", "// docs/design/vendored.md\n")

        vs = hygiene.check_source_doc_links(root)
        found = {(v.path, v.line, v.message) for v in vs}
        expected = {
            ("app/lib/sample.dart", 2, "broken doc reference `docs/design/gone.md` in comment"),
            ("app/lib/sample.dart", 3, "broken doc reference `docs/maintenance/old-contract.md` in comment"),
            ("tooling/sample.py", 1, "broken doc reference `docs/design/missing-py.md` in comment"),
            ("tooling/sample.py", 2, "broken doc reference `docs/design/missing-hash.md` in comment"),
            ("tooling/sample.sh", 3, "broken doc reference `docs/design/missing-sh.md` in comment"),
            ("app/android/sample.xml", 1, "broken doc reference `docs/design/missing-xml.md` in comment"),
        }
        self.assertEqual(found, expected)

    def test_anti_rot_dirs_blocks_wip_and_unapproved_maintenance(self):
        root = self.make_repo()
        self.write(root, "docs/_wip/draft.md", "# Draft\n")
        self.write(root, "docs/maintenance/new-patch-contract.md", "# Contract\n")

        vs = hygiene.check_anti_rot_dirs(root)
        paths = {v.path for v in vs}
        self.assertEqual(paths, {"docs/_wip/draft.md", "docs/maintenance/new-patch-contract.md"})

    def test_design_registry_enforces_exact_registration(self):
        root = self.make_repo()
        # Prefix trap: architecture.md mentions companion-social.md, NOT companion.md.
        self.write(root, "docs/architecture.md", (
            "# Architecture\n\n"
            "- docs/design/bridge-contract.md\n"
            "- docs/design/companion-social.md\n"
        ))
        self.write(root, "docs/design/companion-social.md", "# Social\n")
        self.write(root, "docs/design/companion.md", "# Companion\n")
        self.write(root, "docs/design/harmonyos/unindexed.md", "# Unindexed\n")

        vs = hygiene.check_design_registry(root)
        paths = {v.path for v in vs}
        self.assertEqual(paths, {
            "docs/design/companion.md",
            "docs/design/harmonyos/unindexed.md",
        })

    def test_private_residue_catches_leaks_and_skips_hash_locked_docs(self):
        root = self.make_repo()
        self.write(root, ".gitignore", "AGENTS.local.md\n")
        self.write(root, "docs/architecture.md", (
            "# Arch\n\n"
            "这台开发机是手机，见 `AGENTS.local.md`。\n"
            "See DEVICE_TEST_PROGRESS.md.\n"
        ))
        # Hash-locked file must be exempted.
        self.write(root, "docs/design/harmonyos/speech-pcm.md", "这台开发机是手机\n")

        vs = hygiene.check_private_residue(root)
        self.assertTrue(all(v.path == "docs/architecture.md" for v in vs))
        self.assertEqual(len(vs), 3)

    def test_skill_registry_validates_frontmatter_and_agents_registration(self):
        root = self.make_repo()
        self.write(root, ".agents/skills/unlisted/SKILL.md", (
            "---\nname: unlisted\ndescription: Missing from AGENTS.md\n---\n"
        ))
        self.write(root, ".agents/skills/broken/SKILL.md", "# Missing frontmatter\n")
        self.write(root, "AGENTS.md", (
            "# AGENTS.md\n"
            "[review](.agents/skills/review/SKILL.md)\n"
            "[broken](.agents/skills/broken/SKILL.md)\n"
        ))

        vs = hygiene.check_skill_registry(root)
        self.assertEqual(len(vs), 2)
        self.assertTrue(any("unlisted" in v.message for v in vs))
        self.assertTrue(any(v.path == ".agents/skills/broken/SKILL.md" for v in vs))

    def test_entry_links_checks_html_img_source_and_anchor_paths(self):
        root = self.make_repo()
        self.write(root, "docs/assets/hero.jpg", "jpg")
        self.write(root, "README.md", (
            '<p><a href="README.en.md">EN</a> · <a href="docs/missing-guide.md">Guide</a></p>\n'
            '<picture>\n'
            '  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/hero.jpg 1x, docs/assets/missing-dark.jpg 2x">\n'
            '  <img src="docs/assets/hero.jpg" alt="Hero">\n'
            '</picture>\n'
            '<img src="docs/assets/gone.png" alt="Gone">\n'
            '<a href="https://example.com/ok">External</a>\n'
        ))
        self.write(root, "README.en.md", '<a href="README.md">CN</a>\n')
        vs = hygiene.check_entry_links(root)
        msgs = [v.message for v in vs]
        self.assertEqual(len(vs), 3, msgs)
        self.assertTrue(any("docs/missing-guide.md" in m for m in msgs))
        self.assertTrue(any("docs/assets/missing-dark.jpg" in m for m in msgs))
        self.assertTrue(any("docs/assets/gone.png" in m for m in msgs))

    def test_readme_parity_catches_drift_and_broken_bash_paths(self):
        root = self.make_repo()
        self.write(root, "docs/assets/hero.jpg", "jpg")
        self.write(root, "docs/assets/extra.png", "png")
        self.write(root, "app/test/edu/sample_test.dart", "// test\n")
        self.write(root, "README.md", (
            '<a href="README.en.md">EN</a>\n'
            '<img src="docs/assets/hero.jpg">\n'
            '<h1>Title</h1>\n'
            '## Quickstart\n'
            '<details><summary>More</summary></details>\n'
            '```bash\n'
            'node --test runtime/tests/dsh-*.mjs\n'
            'cd app\n'
            'flutter test test/edu/sample_test.dart\n'
            'flutter test test/edu/missing_test.dart\n'
            '```\n'
        ))
        self.write(root, "README.en.md", (
            '<img src="docs/assets/extra.png">\n'
            '<h1>Title</h1>\n'
            '## Quickstart\n'
            '### Extra Heading\n'
            '```sh\n'
            'python3 tooling/missing_script.py\n'
            '```\n'
        ))
        vs = hygiene.check_readme_parity(root)
        msgs = [v.message for v in vs]
        self.assertTrue(any("README.md" in m and "cross-link" in m for m in msgs), msgs)
        self.assertTrue(any("heading structure mismatch" in m for m in msgs), msgs)
        self.assertTrue(any("<details> block count mismatch" in m for m in msgs), msgs)
        self.assertTrue(any("fenced code block sequence mismatch" in m for m in msgs), msgs)
        self.assertTrue(any("local image set mismatch" in m for m in msgs), msgs)
        self.assertTrue(any("test/edu/missing_test.dart" in m for m in msgs), msgs)
        self.assertTrue(any("tooling/missing_script.py" in m for m in msgs), msgs)

    def test_readme_commands_resolve_from_current_directory_per_block(self):
        root = self.make_repo()
        self.write(root, "app/test/ok.dart", "")
        md = self.write(root, "README.md", (
            "~~~bash\n"
            "flutter test test/ok.dart\n"
            "cd app # test/ignored.dart\n"
            "flutter test test/ok.dart # test/absent.dart\n"
            "python3 tooling/check_docs_hygiene.py\n"
            "cd .. && python3 tooling/check_docs_hygiene.py\n"
            "cd ./app && flutter test 'test/ok.dart'\n"
            "~~~\n"
            "~~~sh\n"
            "flutter test \\\n"
            "  test/ok.dart\n"
            "~~~\n"
        ))
        errors = hygiene._check_readme_bash_paths(root, md)
        self.assertEqual([v.line for v in errors], [2, 5, 11], errors)
        self.assertIn("app/tooling/check_docs_hygiene.py", errors[1].message)

    def test_readme_srcset_after_src_checks_every_nonempty_candidate(self):
        root = self.make_repo()
        self.write(root, "docs/assets/hero.jpg", "")
        self.write(root, "README.md", (
            '[English](./README.en.md)\n'
            '<img src="docs/assets/hero.jpg" srcset="docs/assets/hero.jpg 1x, docs/assets/large.jpg 2x, ">\n'
        ))
        self.write(root, "README.en.md", (
            '<a href="./README.md#intro">中文</a>\n'
            '<source srcset="docs/assets/hero.jpg 1x, ">\n'
        ))
        errors = hygiene.check_entry_links(root)
        self.assertEqual(len(errors), 1, errors)
        self.assertIn("docs/assets/large.jpg", errors[0].message)
        parity = hygiene.check_readme_parity(root)
        self.assertEqual(len(parity), 1, parity)
        self.assertIn("local image set mismatch", parity[0].message)

    def test_readme_multiline_html_preserves_image_paths_and_links(self):
        root = self.make_repo()
        self.write(root, "docs/assets/hero.jpg", "")
        self.write(root, "README.md", (
            '<a\n  href="README.en.md">English</a>\n'
            '<img src="docs/assets/missing.jpg"\n  alt="sample">\n'
        ))
        self.write(root, "README.en.md", (
            '[中文](README.md)\n'
            '<source\n  srcset="docs/assets/hero.jpg 1x, ">\n'
        ))
        errors = hygiene.check_entry_links(root)
        self.assertEqual(len(errors), 1, errors)
        self.assertIn("missing.jpg", errors[0].message)
        parity = hygiene.check_readme_parity(root)
        self.assertEqual(len(parity), 1, parity)
        self.assertIn("local image set mismatch", parity[0].message)

    def test_readme_cross_links_require_links_to_the_local_peer(self):
        root = self.make_repo()
        self.write(root, "README.md", (
            '[English](https://example.org/README.en.md)\n'
            'README.en.md and `[English](README.en.md)`\n'
            '![English](README.en.md)\n'
        ))
        self.write(root, "README.en.md", (
            '<a href="https://example.org/README.md">中文</a>\n'
            '![English](README.en.md)\n'
        ))
        errors = hygiene.check_readme_parity(root)
        self.assertEqual([v.path for v in errors], ["README.md", "README.en.md"], errors)
        self.assertTrue(all("missing cross-link" in v.message for v in errors))
        self.write(root, "README.md", '<a href="README.en.md">English</a>\n')
        self.write(root, "README.en.md", '[中文](./README.md#intro)\n')
        self.assertEqual(hygiene.check_readme_parity(root), [])

    def test_live_changelog_uses_release_locale_headings(self):
        # releaseNotesFor in app/lib/update/release.dart splits on these exact labels.
        changelog = (REPO_ROOT / "docs/changelog.md").read_text(encoding="utf-8")
        releases = changelog.split("\n## ")[1:]
        self.assertTrue(releases)
        for release in releases:
            title, *lines = release.splitlines()
            headings = [line for line in lines if line.startswith("### ")]
            with self.subTest(release=title):
                self.assertIn("### 中文", headings)
                self.assertIn("### English", headings)

    def test_live_agents_and_skills_pass_registry_and_entry_checks(self):
        # Verify the real repository's AGENTS.md, READMEs, and .agents/skills/ stay healthy.
        self.assertEqual(hygiene.check_skill_registry(REPO_ROOT), [])
        self.assertEqual(hygiene.check_readme_parity(REPO_ROOT), [])
        for rel in ("AGENTS.md", "README.md", "README.en.md"):
            entry_vs = hygiene._check_entry_file(REPO_ROOT, REPO_ROOT / rel)
            self.assertEqual(entry_vs, [], [v.format() for v in entry_vs])
        for skill_md in sorted((REPO_ROOT / ".agents" / "skills").rglob("*.md")):
            sv = hygiene._check_entry_file(REPO_ROOT, skill_md)
            self.assertEqual(sv, [], [v.format() for v in sv])


if __name__ == "__main__":
    unittest.main()

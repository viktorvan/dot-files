"""Apply only to a temporary home. Never source the interactive configuration."""
import os
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import tomllib
import unittest

ROOT = Path(__file__).resolve().parents[1]
CHEZMOI = os.environ.get("CHEZMOI") or shutil.which("chezmoi")


class SourceTests(unittest.TestCase):
    def test_no_application_state_or_install_hooks(self):
        source = ROOT / "home"
        forbidden_names = {"auth.json", "account.json", "hosts.yml", "service.json", ".DS_Store"}
        for path in source.rglob("*"):
            relative = path.relative_to(source)
            self.assertFalse(path.is_symlink(), str(relative))
            name = path.name
            while name.startswith(("private_", "readonly_", "executable_", "literal_")):
                name = name.split("_", 1)[1]
            self.assertNotIn(name.removesuffix(".tmpl"), forbidden_names)
            self.assertFalse(path.name.startswith(("run_", "run_once_", "run_onchange_")), str(relative))
            self.assertNotIn("node_modules", relative.parts)
            self.assertFalse(any(part.startswith("dot_ssh") for part in relative.parts))
            self.assertNotIn(path.suffix, {".db", ".sqlite", ".pfx", ".pem", ".zwc", ".pdf"})

    @unittest.skipUnless(CHEZMOI, "Set CHEZMOI to a chezmoi executable to render templates")
    def test_personal_config_is_parseable(self):
        template = (ROOT / "home/private_dot_config/opencode/opencode.json.tmpl").read_text()
        with tempfile.TemporaryDirectory() as home:
            bin_dir = Path(home) / ".local/bin"
            bin_dir.mkdir(parents=True)
            (bin_dir / "browse").write_text("")
            result = subprocess.run([str(CHEZMOI), "--source", str(ROOT), "execute-template",
                                     "--override-data", json.dumps({"chezmoi": {"homeDir": home}})],
                                    input=template, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        config = json.loads(result.stdout)
        self.assertEqual(config["mcp"]["servers"]["browse"]["command"][0], str(bin_dir / "browse"))
        self.assertEqual(config["$schema"], "https://opencode.ai/config.json")
        self.assertEqual(config["default_agent"], "build")
        servers = config["mcp"]["servers"]
        self.assertEqual(servers["context7"]["headers"]["CONTEXT7_API_KEY"], "{env:CONTEXT7_API_KEY}")
        self.assertIn("ES_API_KEY", servers["elastic"]["command"])
        result = subprocess.run([str(CHEZMOI), "--source", str(ROOT), "execute-template"],
                                input=(ROOT / "home/private_dot_config/opencode/private_cli.json.tmpl").read_text(),
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        cli = json.loads(result.stdout)
        self.assertEqual(cli["$schema"], "https://opencode.ai/v2/cli.json")

    def test_zsh_syntax(self):
        if not shutil.which("zsh"):
            self.skipTest("zsh not installed")
        for name in ("dot_zshrc", "dot_zshenv", "dot_zimrc"):
            result = subprocess.run(["zsh", "-n", str(ROOT / "home" / name)], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)

    @unittest.skipUnless(CHEZMOI, "Set CHEZMOI to a chezmoi executable for isolated apply tests")
    def test_platform_templates_and_retired_plugins(self):
        for platform, arch, profile in (("darwin", "arm64", "work"), ("darwin", "arm64", "personal"),
                                        ("linux", "amd64", None)):
            with self.subTest(platform=platform, profile=profile), \
                    tempfile.TemporaryDirectory(dir="/tmp/opencode") as temporary:
                root = Path(temporary)
                home = root / "home"
                retired = home / ".config/nvim/lua/plugins/scratch.lua"
                retired.parent.mkdir(parents=True)
                retired.write_text("return {}\n")
                (home / ".tmux.conf").write_text("# retired fixture\n")
                command = [str(CHEZMOI), "--source", str(ROOT), "--destination", str(home),
                           "--persistent-state", str(root / "state.boltdb"),
                           "--cache", str(root / "cache"), "--config", str(root / "config.toml"),
                           "--override-data", json.dumps({"chezmoi": {"os": platform, "arch": arch,
                                                                     "homeDir": str(home)},
                                                          **({"profile": profile} if profile else {})}),
                           "--no-tty", "--exclude=externals", "apply"]
                result = subprocess.run(command, capture_output=True, text=True)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertFalse(retired.exists())
                self.assertEqual((home / ".config").stat().st_mode & 0o777, 0o700)
                self.assertEqual((home / ".config/gh").stat().st_mode & 0o777, 0o700)
                options = (home / ".config/nvim/lua/config/options.lua").read_text()
                herdr = tomllib.loads((home / ".config/herdr/config.toml").read_text())
                agents = home / ".config/opencode/agents"
                self.assertEqual({path.stem for path in agents.glob("*.md")}, {"captain", "pilot", "xo"})
                self.assertFalse((home / ".config/opencode/tui.json").exists())
                self.assertTrue((home / ".config/opencode/commands/quick-fix.md").is_file())
                for skill in ("plot-trajectory", "schedule-burn", "test-audit"):
                    self.assertTrue((home / ".config/opencode/skills" / skill / "SKILL.md").is_file())
                self.assertTrue(os.access(home / ".config/herdr/navigate.sh", os.X_OK))
                self.assertFalse((home / ".tmux.conf").exists())
                self.assertFalse((home / ".config/nvim/lua/plugins/vim-tmux-navigator.lua").exists())
                self.assertFalse((home / ".config/nvim/lua/config/herdr_navigation.lua").exists())
                self.assertTrue((home / ".config/nvim/lua/plugins/smart-splits.lua").is_file())
                desktop = (".aerospace.toml", ".Brewfile", ".skhdrc", ".config/ghostty/config",
                           ".config/karabiner/karabiner.json", ".config/sketchybar/sketchybarrc",
                           "developer/utils/hex-toggle-model.sh", "developer/utils/check-mac-setup.sh")
                btop = (home / ".config/btop/btop.conf").read_text()
                self.assertIn('shown_boxes = "cpu mem proc"', btop)
                if platform == "darwin":
                    self.assertFalse((home / ".config/orbit").exists())
                    self.assertNotIn("osc52", options)
                    self.assertIn('vim.opt.clipboard = "unnamedplus"', options)
                    self.assertEqual(herdr["theme"]["name"], "catppuccin-latte")
                    self.assertEqual(len(herdr["keys"]["command"]), 9)
                    for path in desktop:
                        self.assertTrue((home / path).is_file(), path)
                    self.assertTrue(os.access(home / ".config/sketchybar/sketchybarrc", os.X_OK))
                    self.assertTrue(os.access(home / "developer/utils/hex-toggle-model.sh", os.X_OK))
                    skhd = (home / ".skhdrc").read_text()
                    self.assertIn(f'"{home}/developer/utils/hex-toggle-model.sh"', skhd)
                    self.assertNotIn("T3 Code", skhd)
                    macos = (home / ".config/zsh/macos.zsh").read_text()
                    kanata = home / ".config/kanata/config.kbd"
                    if profile == "work":
                        self.assertTrue(kanata.is_file())
                        self.assertIn("alias kan=", macos)
                    else:
                        self.assertFalse(kanata.exists())
                        self.assertNotIn("alias kan=", macos)
                    self.assertNotIn("tmux", macos)
                    self.assertIn("terminal_sync = True", btop)
                    lazygit = home / "Library/Application Support/lazygit/config.yml"
                    self.assertEqual((home / "Library").stat().st_mode & 0o777, 0o700)
                    self.assertEqual((home / "Library/Application Support").stat().st_mode & 0o777, 0o700)
                    self.assertFalse((home / ".config/lazygit/config.yml").exists())
                    self.assertIn("pbcopy", lazygit.read_text())
                else:
                    orbit = tomllib.loads((home / ".config/orbit/config.toml").read_text())
                    self.assertEqual(orbit["database"]["path"], str(home / ".local/share/orbit/orbit-v2.db"))
                    self.assertEqual(orbit["waypoints"]["sequence"],
                                     ["refinement", "spike", "implementation", "review"])
                    self.assertTrue(herdr["ui"]["confirm_close"])
                    pr_command = next(item["command"] for item in herdr["keys"]["command"]
                                      if item["key"] == "prefix+alt+p")
                    self.assertIn("gh pr list", pr_command)
                    self.assertIn('require("vim.ui.clipboard.osc52")', options)
                    self.assertNotIn("theme", herdr)
                    self.assertEqual(len(herdr["keys"]["command"]), 10)
                    for path in desktop + (".config/kanata/config.kbd",):
                        self.assertFalse((home / path).exists(), path)
                    self.assertNotIn("terminal_sync", btop)
                    lazygit = home / ".config/lazygit/config.yml"
                    self.assertFalse((home / "Library").exists())
                    self.assertNotIn("pbcopy", lazygit.read_text())
                self.assertIn("{{text}}", lazygit.read_text())
                self.assertNotIn("base64 -w", lazygit.read_text())
                lock = json.loads((home / ".config/nvim/lazy-lock.json").read_text())
                for plugin in ("codecompanion.nvim", "scratch.nvim", "zen-mode.nvim", "op.nvim", "supermaven-nvim",
                               "vim-tmux-navigator"):
                    self.assertNotIn(plugin, lock)

    @unittest.skipUnless(CHEZMOI, "Set CHEZMOI to a chezmoi executable for isolated apply tests")
    def test_externals_are_pinned_and_macos_only(self):
        template = (ROOT / "home/.chezmoiexternal.toml.tmpl").read_text()
        for platform in ("darwin", "linux"):
            with self.subTest(platform=platform), tempfile.TemporaryDirectory(dir="/tmp/opencode") as temporary:
                command = [str(CHEZMOI), "--source", str(ROOT), "--config", str(Path(temporary) / "config.toml"),
                           "--override-data", json.dumps({"chezmoi": {"os": platform}}), "execute-template"]
                result = subprocess.run(command, input=template, capture_output=True, text=True)
                self.assertEqual(result.returncode, 0, result.stderr)
                externals = tomllib.loads(result.stdout)
                if platform == "darwin":
                    self.assertEqual(set(externals), {".zim/zimfw.zsh", "tools/fzf-tab"})
                    for external in externals.values():
                        self.assertRegex(external["checksum"]["sha256"], "^[0-9a-f]{64}$")
                else:
                    self.assertEqual(externals, {})

    @unittest.skipUnless(CHEZMOI, "Set CHEZMOI to a chezmoi executable for isolated apply tests")
    def test_isolated_apply_is_idempotent_and_preserves_unmanaged_files(self):
        with tempfile.TemporaryDirectory(dir="/tmp/opencode") as temporary:
            root = Path(temporary)
            home = root / "home"
            home.mkdir()
            (home / ".config/gh").mkdir(parents=True)
            unmanaged = home / ".config/gh/hosts.yml"
            unmanaged.write_text("test fixture, not a credential\n")
            (home / ".config/opencode/agents").mkdir(parents=True)
            unmanaged_agent = home / ".config/opencode/agents/local-fixture.md"
            unmanaged_agent.write_text("Unmanaged local agent fixture\n")
            service = home / ".config/opencode/service.json"
            service.write_text('{"password": "test-fixture-not-a-credential"}\n')
            (home / ".codex").mkdir()
            codex_auth = home / ".codex/auth.json"
            codex_auth.write_text('{"fixture": true}\n')
            codex_config = home / ".codex/config.toml"
            codex_config.write_text('model = "local-fixture"\n')
            codex_hooks = home / ".codex/hooks.json"
            codex_hooks.write_text('{"hooks": {}}\n')
            environment = dict(os.environ, HOME=str(home), XDG_CONFIG_HOME=str(root / "config"),
                               XDG_CACHE_HOME=str(root / "cache"), XDG_DATA_HOME=str(root / "data"))
            command = [str(CHEZMOI), "--source", str(ROOT), "--destination", str(home),
                       "--persistent-state", str(root / "chezmoi-state.boltdb"),
                       "--cache", str(root / "chezmoi-cache"), "--config", str(root / "chezmoi.toml"),
                       "--no-tty", "--exclude=externals"]
            result = subprocess.run(command + ["--dry-run", "apply"], capture_output=True, text=True, env=environment)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertFalse((home / ".zshrc").exists())
            for _ in range(2):
                result = subprocess.run(command + ["apply"], capture_output=True, text=True, env=environment)
                self.assertEqual(result.returncode, 0, result.stderr)
            result = subprocess.run(command + ["verify"], capture_output=True, text=True, env=environment)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(unmanaged.read_text(), "test fixture, not a credential\n")
            self.assertEqual(unmanaged_agent.read_text(), "Unmanaged local agent fixture\n")
            self.assertEqual(service.read_text(), '{"password": "test-fixture-not-a-credential"}\n')
            self.assertEqual(codex_auth.read_text(), '{"fixture": true}\n')
            self.assertEqual(codex_config.read_text(), 'model = "local-fixture"\n')
            self.assertEqual(codex_hooks.read_text(), '{"hooks": {}}\n')
            self.assertTrue(os.access(home / "developer/utils/list-opencode-processes.sh", os.X_OK))
            self.assertFalse((home / "developer/utils/start_backend.sh").exists())
            self.assertTrue((home / "developer/utils/remove_scratch_file.sh").is_file())
            self.assertTrue((home / ".config/opencode/skills/medoma-platform/SKILL.md").is_file())
            self.assertTrue((home / ".config/opencode/skills/schedule-burn/SKILL.md").is_file())
            self.assertFalse((home / ".config/opencode/package-lock.json").exists())
            self.assertTrue((home / ".config/nvim/lazy-lock.json").is_file())
            self.assertFalse((home / ".tmux.conf").exists())
            self.assertFalse((home / "README.md").exists())
            self.assertFalse((home / "tests").exists())


if __name__ == "__main__":
    unittest.main()

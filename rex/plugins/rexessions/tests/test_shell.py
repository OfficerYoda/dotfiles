import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]

# Mock only Rex and the interactive chooser; use real Bash, jq, and preview code.
FAKE_REX = r'''#!/usr/bin/env python3
import json, os, sys
args = sys.argv[1:]
with open(os.environ["TEST_LOG"], "a") as f:
    f.write(json.dumps(args) + "\n")
server = ""
while args and args[0].startswith("-"):
    if args[0] in ("-S", "-C"):
        if args[0] == "-S":
            server = args[1]
        args = args[2:]
    else:
        args = args[1:]
case = os.environ.get("TEST_CASE", "")
endpoints = {"https://mac.example": "", "https://remote.example": "Remote",
             "https://empty.example": "Empty", "https://down.example": "Down"}
remote = "" if server.startswith("unix://") else endpoints.get(server, server)
if remote == "Down":
    sys.exit("host could not be reached")
sessions = [
    {"session_id": "session:source", "label": "Source"},
    {"session_id": "session:target", "label": "Same name"},
    {"session_id": "session:duplicate", "label": "Same name"},
    {"session_id": "session:odd", "label": "O'Brien $(touch SHOULD_NOT_EXIST) 雪\tline\nend\x1b[31m"},
]
if args[0] == "whoami":
    print(json.dumps({"endpoint": "unix:///tmp/test%20rex.sock"}))
elif args[:3] == ["api", "call", "hosts.list"]:
    print(json.dumps({"hosts": [{"label": h, "endpoints": ["https://%s.example" % h.lower()]}
                                for h in ("Remote", "Empty", "Down")]}))
elif args[0] == "hosts":
    # Like rex hosts, the hosts of the machine it runs on, whatever -S says.
    hosts = [] if os.environ.get("REXESSIONS_HOME_SERVER") else ("Remote", "Empty", "Down")
    print(json.dumps({"hosts": [{"host": {"label": h}} for h in hosts]}))
elif args[0] == "ls" and remote == "Remote":
    print(json.dumps({"sessions": [{"session_id": "session:remote", "label": "Far"}]}))
elif args[0] == "ls" and remote == "Empty":
    print(json.dumps({"sessions": []}))
elif args[0] == "ls":
    print(json.dumps({"sessions": sessions}))
elif args[:2] == ["client", "ls"]:
    if remote:
        clients = [{"client_id": "client:other", "info": {"kind": "app", "label": "phone"}},
                   {"client_id": "client:" + remote, "info": {"kind": "app", "label": "mac"},
                    "connection_state": "connected"}]
    else:
        clients = [{"client_id": "client:original", "info": {"kind": "app", "label": "mac"}}]
    print(json.dumps({"clients": clients}))
elif args[:2] == ["session", "rename"]:
    pass
elif args[0] == "kill":
    pass
elif args[0] == "new":
    print(json.dumps({"session_id": "session:created"}))
elif args[:2] == ["session", "inspect"]:
    sid = args[2]
    if case == "stale" and sid == "session:target":
        sys.exit("session no longer exists")
    if not any(s["session_id"] == sid for s in sessions):
        sys.exit("session not found")
    source = sid == "session:source"
    blocks = [
        {"block_id": "block:source" if source else "block:target", "creator_name": "com.superlogical.terminal"},
        {"block_id": "block:popup", "creator_name": "com.superlogical.terminal"},
    ]
    if case == "nonterminal":
        blocks = [{"block_id": "block:document", "creator_name": "other"}]
    focused = "block:popup" if source else ("block:document" if case == "fallback" else "block:target")
    print(json.dumps({
        "session_id": sid, "label": next(s["label"] for s in sessions if s["session_id"] == sid),
        "active_window_id": "window:active",
        "windows": [
            {"window_id": "window:inactive", "focused_block_id": "block:wrong", "layers": []},
            {"window_id": "window:active", "focused_block_id": focused, "layers": [{"blocks": blocks}]},
        ],
    }))
elif args[0] == "capture":
    if case == "capture-error":
        sys.exit("terminal closed")
    print("\n".join("history-line-%03d" % n for n in range(500)))
elif args[0] == "focus":
    pass
elif args[:2] == ["do", "session.select"]:
    if case == "denied":
        sys.exit("Turn on Remote Control")
else:
    sys.exit("unexpected rex call: " + repr(args))
'''

FAKE_FZF = r'''#!/usr/bin/env python3
import json, os, shlex, subprocess, sys
if "--bind=enter:print-query" in sys.argv:
    # The rename prompt: TEST_RENAME is what the user types, unset is Esc.
    query = next(a.split("=", 1)[1] for a in sys.argv if a.startswith("--query="))
    header = next(a.split("=", 1)[1] for a in sys.argv if a.startswith("--header="))
    with open(os.environ["TEST_LOG"], "a") as f:
        f.write(json.dumps(["fzf-rename", query, header]) + "\n")
    if "TEST_RENAME" not in os.environ:
        sys.exit(130)
    print(os.environ["TEST_RENAME"])
    sys.exit(0)
rows = sys.stdin.read().splitlines()
with open(os.environ["TEST_FZF"], "w") as f:
    json.dump({"rows": rows, "args": sys.argv[1:],
               "defaults": os.environ.get("FZF_DEFAULT_OPTS"),
               "file": os.environ.get("FZF_DEFAULT_OPTS_FILE")}, f)
case = os.environ.get("TEST_CASE", "")
if case == "cancel": sys.exit(130)
if case == "nomatch": sys.exit(1)
if case == "fzf-error": sys.exit(2)
if case == "invalid":
    print("\tsession:forged\tForged")
    sys.exit(0)
wanted = os.environ.get("TEST_CHOICE", "session:target")
row = next(row for row in rows if row.split("\t")[1] == wanted
           and row.split("\t")[0] == os.environ.get("TEST_HOST", ""))
# Exercise the quoted preview command through the same shell fzf uses.
command = next((a.split("=", 1)[1] for a in sys.argv[1:] if a.startswith("--preview=")), None)
if command:
    command = command.replace("{1}", shlex.quote(row.split("\t")[0])).replace("{2}", shlex.quote(wanted))
    result = subprocess.run(["/bin/bash", "-c", command], capture_output=True, text=True)
    with open(os.environ["TEST_PREVIEW"], "w") as f:
        f.write(result.stdout + result.stderr)
print(row)
'''


# ssh to "remote" runs the script locally with that machine's home; others are down.
FAKE_SSH = r'''#!/usr/bin/env python3
import json, os, subprocess, sys
with open(os.environ["TEST_LOG"], "a") as f:
    f.write(json.dumps(["ssh", sys.argv[-3]]) + "\n")
if sys.argv[-3] != "remote":
    sys.exit(255)
env = dict(os.environ, HOME=os.environ["TEST_REMOTE_HOME"])
sys.exit(subprocess.run(["sh", "-s"], env=env).returncode)
'''

PROJECTS = "\n".join([
    "paths\t*\t1\t1\t1\t~/.config",
    "paths\t*\t0\t1\t2\t~/dev",
    "paths\tRemote\t1\t0\t0\t~",
    "paths\tRemote\t1\t1\t1\t/REMOTE_SERVICES",
])


class ShellTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix="rexessions 'test ")
        self.dir = Path(self.tmp.name)
        self.bin = self.dir / "bin"
        self.bin.mkdir()
        for name, content in (("rex", FAKE_REX), ("fzf", FAKE_FZF), ("ssh", FAKE_SSH)):
            path = self.bin / name
            path.write_text(content)
            path.chmod(0o755)
        shutil.copytree(ROOT / "scripts", self.dir / "scripts")
        self.env = dict(os.environ, PATH=str(self.bin) + os.pathsep + os.environ["PATH"],
                        REX_BIN_DIR=str(self.bin), REX_BLOCK="block:popup",
                        REX_SERVER="unwanted-remote", REX_CLIENT="unwanted-client",
                        FZF_DEFAULT_OPTS="--tmux --multi --print-query",
                        FZF_DEFAULT_OPTS_FILE="/does/not/exist",
                        TEST_LOG=str(self.dir / "calls"), TEST_FZF=str(self.dir / "fzf.json"),
                        TEST_PREVIEW=str(self.dir / "preview"))
        self.addCleanup(self.tmp.cleanup)

    def run_picker(self, case="", choice="session:target", host="", local_rows=None, env=None):
        self.env.update(TEST_CASE=case, TEST_CHOICE=choice, TEST_HOST=host)
        extra = [] if local_rows is None else [local_rows]
        return subprocess.run(
            ["/bin/bash", str(self.dir / "scripts/picker.sh"),
             "client:original", "session:source", "block:source", "55"] + extra,
            env=dict(self.env, **(env or {})), stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=10)

    def make_projects(self):
        home, remote = self.dir / "home", self.dir / "remote home"
        for path in ("dev/app/src", "dev/.hidden", "dev/Source", ".config/fish", "Music"):
            (home / path).mkdir(parents=True)
        (remote / "notes").mkdir(parents=True)
        services = self.dir / "services"
        for path in ("caddy/conf", "My Service"):
            (services / path).mkdir(parents=True)
        self.env.update(HOME=str(home), TEST_REMOTE_HOME=str(remote))
        return home, remote, PROJECTS.replace("/REMOTE_SERVICES", str(services)), services

    def run_projects(self, spec, choice, host=""):
        self.env.update(TEST_CASE="", TEST_CHOICE=choice, TEST_HOST=host)
        return subprocess.run(
            ["/bin/bash", str(self.dir / "scripts/projects.sh"),
             "client:original", "session:source", "block:source", spec],
            env=self.env, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=10)

    def test_project_rows(self):
        home, remote, spec, services = self.make_projects()
        result = self.run_projects(spec, str(home / "dev/app"))
        self.assertEqual(result.returncode, 0, result.stderr)
        rows = json.loads((self.dir / "fzf.json").read_text())["rows"]
        self.assertIn("\t%s\tconfig\t~/.config" % (home / ".config"), rows)
        self.assertIn("\t%s\tsrc\t~/dev/app/src" % (home / "dev/app/src"), rows)
        self.assertIn("\t%s\tfish\t~/.config/fish" % (home / ".config/fish"), rows)
        self.assertFalse(any(".hidden" in row or "Music" in row for row in rows))
        self.assertIn("Remote\t%s\thome\t~ (Remote)" % remote, rows)
        self.assertIn("Remote\t%s\tMy-Service\t%s (Remote)" % (services / "My Service", services / "My Service"), rows)
        self.assertFalse(any(row.startswith("Remote\t") and "conf" in row.split("\t")[1] for row in rows))
        self.assertFalse(any(row.startswith(("Empty\t", "Down\t")) for row in rows))

    def test_project_opens_named_session_here(self):
        home, _, spec, _ = self.make_projects()
        self.assertEqual(self.run_projects(spec, str(home / "dev/app")).returncode, 0)
        new = next(c for c in self.calls() if "new" in c)
        self.assertEqual(new[new.index("-S") + 1], "unix:///tmp/test%20rex.sock")
        self.assertEqual(new[new.index("new") + 1:], ["app", "-c", str(home / "dev/app"), "--json"])
        self.assertIn("session_id=session:created", self.switched()[0])
        self.assertIn("client:original", self.switched()[0])

    def test_project_with_taken_name_gets_random_name(self):
        home, _, spec, _ = self.make_projects()
        self.assertEqual(self.run_projects(spec, str(home / "dev/Source")).returncode, 0)
        new = next(c for c in self.calls() if "new" in c)
        self.assertEqual(new[new.index("new") + 1:], ["-c", str(home / "dev/Source"), "--json"])

    def test_project_on_remote_host(self):
        _, remote, spec, _ = self.make_projects()
        result = self.run_projects(spec, str(remote), host="Remote")
        self.assertEqual(result.returncode, 0, result.stderr)
        new = next(c for c in self.calls() if "new" in c)
        self.assertEqual(new[new.index("-S") + 1], "Remote")
        self.assertEqual(new[new.index("new") + 1:], ["home", "-c", str(remote), "--json"])
        switch = self.switched()[0]
        self.assertEqual(switch[switch.index("-C") + 1], "client:Remote")

    def calls(self):
        return [json.loads(line) for line in (self.dir / "calls").read_text().splitlines()]

    def switched(self):
        return [a for a in self.calls() if "session.select" in a]

    def test_switch_and_preview(self):
        result = self.run_picker()
        self.assertEqual(result.returncode, 0, result.stderr)
        switch = self.switched()[0]
        self.assertIn("client:original", switch)
        self.assertIn("session_id=session:target", switch)
        self.assertIn("unix:///tmp/test%20rex.sock", switch)
        self.assertEqual(self.calls()[-1][-4:], ["focus", "-s", "session:source", "block:source"])
        captures = [c for c in self.calls() if "capture" in c]
        self.assertIn("block:target", captures[0])
        preview = (self.dir / "preview").read_text()
        self.assertNotIn("history-line-299", preview)
        self.assertIn("history-line-499", preview)
        fzf = json.loads((self.dir / "fzf.json").read_text())
        self.assertEqual(fzf["defaults"], "")
        self.assertEqual(fzf["file"], "")
        self.assertEqual(len(fzf["rows"]), 6)
        self.assertIn("\tsession:source\tSource", fzf["rows"])
        self.assertIn("Remote\tsession:remote\tFar (Remote)", fzf["rows"])
        self.assertIn("Empty\tnew\tNew Session (Empty)", fzf["rows"])
        self.assertFalse(any(row.startswith("Down\t") for row in fzf["rows"]))

    def test_switch_to_remote_session_uses_its_client(self):
        result = self.run_picker(choice="session:remote", host="Remote")
        self.assertEqual(result.returncode, 0, result.stderr)
        switch = self.switched()[0]
        self.assertEqual(switch[switch.index("-S") + 1], "Remote")
        self.assertEqual(switch[switch.index("-C") + 1], "client:Remote")
        self.assertIn("session_id=session:remote", switch)

    def test_new_session_on_empty_host(self):
        result = self.run_picker(choice="new", host="Empty")
        self.assertEqual(result.returncode, 0, result.stderr)
        new = next(c for c in self.calls() if "new" in c)
        self.assertEqual(new[new.index("-S") + 1], "Empty")
        self.assertEqual(new[-2:], ["home", "--json"])
        self.assertIn("session_id=session:created", self.switched()[0])
        self.assertIn("home", (self.dir / "preview").read_text())

    def test_delete_ends_sessions_on_the_right_server(self):
        env = dict(self.env, REXESSIONS_REX=str(self.bin / "rex"), REXESSIONS_SERVER="unix:///tmp/local.sock")
        for host, session in (("", "session:target"), ("Remote", "session:remote"), ("Empty", "new")):
            subprocess.run(["/bin/bash", str(self.dir / "scripts/delete.sh"), host, session],
                           env=env, check=True, timeout=10)
        kills = [c for c in self.calls() if "kill" in c]
        self.assertEqual(len(kills), 2)
        self.assertEqual(kills[0][kills[0].index("-S") + 1], "unix:///tmp/local.sock")
        self.assertEqual(kills[0][-1], "session:target")
        self.assertEqual(kills[1][kills[1].index("-S") + 1], "Remote")

    def test_rename_asks_for_the_name_and_renames_on_the_right_server(self):
        env = dict(self.env, REXESSIONS_REX=str(self.bin / "rex"), REXESSIONS_SERVER="unix:///tmp/local.sock")
        for host, session, display, answer in (("", "session:target", "Same name", "new name"),
                                               ("Remote", "session:remote", "Far (Remote)", "far 2"),
                                               ("", "session:target", "Same name", None),
                                               ("", "session:target", "Same name", "  "),
                                               ("", "session:target", "Same name", "Same name"),
                                               ("Empty", "new", "New Session (Empty)", "x")):
            run_env = dict(env)
            run_env.pop("TEST_RENAME", None)
            if answer is not None:
                run_env["TEST_RENAME"] = answer
            result = subprocess.run(["/bin/bash", str(self.dir / "scripts/rename.sh"), host, session, display],
                                    env=run_env, capture_output=True, text=True, timeout=10)
            self.assertEqual(result.returncode, 0, result.stderr)
        prompts = [c for c in self.calls() if c[0] == "fzf-rename"]
        self.assertEqual(len(prompts), 5)
        self.assertEqual(prompts[1][1], "Far")
        self.assertIn('Rename "Far" on Remote', prompts[1][2])
        renames = [c for c in self.calls() if "rename" in c]
        self.assertEqual(len(renames), 2)
        self.assertEqual(renames[0][renames[0].index("-S") + 1], "unix:///tmp/local.sock")
        self.assertEqual(renames[0][-2:], ["session:target", "new name"])
        self.assertEqual(renames[1][renames[1].index("-S") + 1], "Remote")
        self.assertEqual(renames[1][-2:], ["session:remote", "far 2"])

    def test_picker_shows_rows_from_init_lua_without_asking_the_local_server(self):
        local = "\tsession:target\tFrom Lua\n\tsession:source\tSource"
        result = self.run_picker(local_rows=local, env={"REX_SERVER": "unix:///tmp/popup.sock"})
        self.assertEqual(result.returncode, 0, result.stderr)
        rows = json.loads((self.dir / "fzf.json").read_text())["rows"]
        self.assertEqual(rows[:2], local.split("\n"))
        self.assertIn("Remote\tsession:remote\tFar (Remote)", rows)
        self.assertEqual(sum(row.startswith("\t") for row in rows), 2)
        calls = self.calls()
        self.assertFalse(any("whoami" in c for c in calls))
        self.assertFalse(any("ls" in c and "unix:///tmp/popup.sock" in c for c in calls))
        self.assertIn("session_id=session:target", self.switched()[0])

    def test_picker_hides_named_sessions_everywhere(self):
        result = self.run_picker(local_rows="\tsession:target\tFrom Lua")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Remote\tsession:remote\tFar (Remote)", json.loads((self.dir / "fzf.json").read_text())["rows"])
        self.env["TEST_CASE"] = ""
        extra = ["\tsession:target\tFrom Lua", "Far\nnothing"]
        subprocess.run(["/bin/bash", str(self.dir / "scripts/picker.sh"), "client:original", "session:source",
                        "block:source", "55"] + extra, env=self.env, stdin=subprocess.DEVNULL,
                       capture_output=True, text=True, timeout=10)
        rows = json.loads((self.dir / "fzf.json").read_text())["rows"]
        self.assertFalse(any("Far" in row for row in rows))
        env = dict(self.env, REXESSIONS_REX=str(self.bin / "rex"), REXESSIONS_SERVER="unix:///x",
                   REXESSIONS_HIDE="Same name")
        out = subprocess.run(["/bin/bash", str(self.dir / "scripts/rows.sh")], env=env,
                             capture_output=True, text=True, timeout=10).stdout
        self.assertNotIn("Same name", out)
        self.assertIn("Far (Remote)", out)

    def test_picker_binds_ctrl_r_to_rename(self):
        self.assertEqual(self.run_picker().returncode, 0)
        args = json.loads((self.dir / "fzf.json").read_text())["args"]
        bind = next(a for a in args if a.startswith("--bind=ctrl-r:"))
        self.assertIn("rename.sh", bind)
        self.assertIn("{3}", bind)
        self.assertIn("reload(", bind)

    def test_picker_binds_ctrl_d_to_delete(self):
        self.assertEqual(self.run_picker().returncode, 0)
        args = json.loads((self.dir / "fzf.json").read_text())["args"]
        bind = next(a for a in args if a.startswith("--bind=ctrl-d:"))
        self.assertIn("delete.sh", bind)
        self.assertIn("reload(", bind)

    def test_duplicate_names_switch_by_id(self):
        self.assertEqual(self.run_picker(choice="session:duplicate").returncode, 0)
        self.assertIn("session_id=session:duplicate", self.switched()[0])

    def test_labels_are_data_and_paths_are_quoted(self):
        result = self.run_picker(choice="session:odd")
        self.assertEqual(result.returncode, 0, result.stderr)
        rows = json.loads((self.dir / "fzf.json").read_text())["rows"]
        self.assertIn("O'Brien $(touch SHOULD_NOT_EXIST) 雪 line end [31m", "\n".join(rows))
        self.assertFalse((ROOT / "SHOULD_NOT_EXIST").exists())
        self.assertIn("session_id=session:odd", self.switched()[0])

    def test_current_session_previews_original_not_picker(self):
        self.assertEqual(self.run_picker(choice="session:source").returncode, 0)
        capture = next(c for c in self.calls() if "capture" in c)
        self.assertIn("block:source", capture)
        self.assertNotIn("block:popup", capture)

    def test_nonterminal_has_explanation(self):
        self.assertEqual(self.run_picker(case="nonterminal").returncode, 0)
        self.assertIn("No terminal", (self.dir / "preview").read_text())
        self.assertFalse(any("capture" in c for c in self.calls()))

    def test_nonterminal_focus_falls_back_to_a_terminal(self):
        self.assertEqual(self.run_picker(case="fallback").returncode, 0)
        capture = next(c for c in self.calls() if "capture" in c)
        self.assertIn("block:target", capture)

    def test_capture_failure_stays_in_preview(self):
        self.assertEqual(self.run_picker(case="capture-error").returncode, 0)
        self.assertIn("Preview unavailable", (self.dir / "preview").read_text())

    def test_cancel_and_no_match_never_switch(self):
        for case in ("cancel", "nomatch"):
            with self.subTest(case=case):
                result = self.run_picker(case=case)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(self.switched(), [])
                self.assertIn("focus", self.calls()[-1])

    def test_failures_are_visible_and_restore_focus(self):
        for case, message in (("stale", "no longer exists"),
                              ("fzf-error", "fzf exited"),
                              ("invalid", "not found"),
                              ("denied", "Remote Control")):
            with self.subTest(case=case):
                (self.dir / "calls").write_text("")
                result = self.run_picker(case=case)
                self.assertEqual(result.returncode, 1)
                self.assertIn(message, result.stderr)
                self.assertIn("focus", self.calls()[-1])
                self.assertEqual(len(self.switched()), 1 if case == "denied" else 0)

    def away(self):
        # A popup on another host: init.lua passes the Mac's address, and Rex
        # gives the popup that host's own socket.
        return {"REXESSIONS_HOME_SERVER": "https://mac.example", "REX_SERVER": "unix:///tmp/host.sock"}

    def server_of(self, call):
        return call[call.index("-S") + 1]

    def test_picker_on_another_host_reaches_hosts_through_the_macs_endpoints(self):
        result = self.run_picker(choice="session:remote", host="Remote", env=self.away())
        self.assertEqual(result.returncode, 0, result.stderr)
        calls = self.calls()
        self.assertFalse(any("whoami" in c for c in calls))
        self.assertEqual(self.server_of(next(c for c in calls if "hosts.list" in c)), "https://mac.example")
        self.assertFalse(any(c[-2:] == ["hosts", "--json"] for c in calls))
        rows = json.loads((self.dir / "fzf.json").read_text())["rows"]
        self.assertIn("\tsession:source\tSource", rows)
        self.assertIn("Remote\tsession:remote\tFar (Remote)", rows)
        self.assertIn("Empty\tnew\tNew Session (Empty)", rows)
        remote_ls = [c for c in calls if "ls" in c and "client" not in c and self.server_of(c) != "https://mac.example"]
        self.assertEqual(sorted(self.server_of(c) for c in remote_ls),
                         ["https://down.example", "https://empty.example", "https://remote.example"])
        self.assertIn("https://remote.example", next(c for c in calls if "inspect" in c and "session:remote" in c))
        switch = self.switched()[0]
        self.assertEqual(self.server_of(switch), "https://remote.example")
        self.assertEqual(switch[switch.index("-C") + 1], "client:Remote")
        self.assertEqual(self.server_of(calls[-1]), "unix:///tmp/host.sock")
        self.assertEqual(calls[-1][-4:], ["focus", "-s", "session:source", "block:source"])

    def test_picker_on_another_host_switches_to_a_mac_session_through_the_mac(self):
        result = self.run_picker(env=self.away())
        self.assertEqual(result.returncode, 0, result.stderr)
        switch = self.switched()[0]
        self.assertEqual(self.server_of(switch), "https://mac.example")
        self.assertEqual(switch[switch.index("-C") + 1], "client:original")

    def test_picker_on_another_host_says_when_the_mac_is_unreachable(self):
        env = dict(self.away(), REXESSIONS_HOME_SERVER="https://down.example")
        result = self.run_picker(env=env)
        self.assertEqual(result.returncode, 1)
        self.assertIn("could not reach the Mac at https://down.example", result.stderr)
        self.assertFalse((self.dir / "fzf.json").exists())

    def run_projects_away(self, spec, choice, host=""):
        self.env.update(TEST_CASE="", TEST_CHOICE=choice, TEST_HOST=host)
        mac_rows = "\t/mac/dev/app\tapp\t~/dev/app"
        return subprocess.run(
            ["/bin/bash", str(self.dir / "scripts/projects.sh"),
             "client:original", "session:source", "block:source", spec, mac_rows, "Remote"],
            env=dict(self.env, **self.away()), stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=10)

    def test_project_picker_on_another_host(self):
        home, remote, spec, services = self.make_projects()
        result = self.run_projects_away(spec, "/mac/dev/app")
        self.assertEqual(result.returncode, 0, result.stderr)
        rows = json.loads((self.dir / "fzf.json").read_text())["rows"]
        # The Mac's rows come from init.lua; the folders where the popup runs are the host's.
        self.assertEqual(rows[0], "\t/mac/dev/app\tapp\t~/dev/app")
        self.assertFalse(any(row.startswith("\t") and str(home) in row for row in rows))
        self.assertIn("Remote\t%s\tMy-Service\t%s (Remote)" % (services / "My Service", services / "My Service"), rows)
        ssh_targets = [c[1] for c in self.calls() if c[0] == "ssh"]
        self.assertNotIn("remote", ssh_targets)
        self.assertIn("empty", ssh_targets)
        new = next(c for c in self.calls() if "new" in c)
        self.assertEqual(self.server_of(new), "https://mac.example")
        self.assertEqual(new[new.index("new") + 1:], ["app", "-c", "/mac/dev/app", "--json"])
        switch = self.switched()[0]
        self.assertEqual(self.server_of(switch), "https://mac.example")
        self.assertEqual(switch[switch.index("-C") + 1], "client:original")

    def test_project_picker_on_another_host_opens_there(self):
        _, _, spec, services = self.make_projects()
        result = self.run_projects_away(spec, str(services / "caddy"), host="Remote")
        self.assertEqual(result.returncode, 0, result.stderr)
        new = next(c for c in self.calls() if "new" in c)
        self.assertEqual(self.server_of(new), "https://remote.example")
        switch = self.switched()[0]
        self.assertEqual(self.server_of(switch), "https://remote.example")

    def test_delete_and_rename_use_the_macs_endpoints_away_from_it(self):
        env = dict(self.env, REXESSIONS_REX=str(self.bin / "rex"), REXESSIONS_SERVER="https://mac.example",
                   REXESSIONS_HOSTS="Empty\t\nRemote\thttps://remote.example", TEST_RENAME="far 2")
        for script, extra in (("delete.sh", []), ("rename.sh", ["Far (Remote)"])):
            subprocess.run(["/bin/bash", str(self.dir / "scripts" / script), "Remote", "session:remote"] + extra,
                           env=env, check=True, capture_output=True, timeout=10)
        subprocess.run(["/bin/bash", str(self.dir / "scripts/delete.sh"), "Empty", "session:x"],
                       env=env, check=True, timeout=10)
        kills = [c for c in self.calls() if "kill" in c]
        self.assertEqual([self.server_of(c) for c in kills], ["https://remote.example", "Empty"])
        rename = next(c for c in self.calls() if "rename" in c)
        self.assertEqual(self.server_of(rename), "https://remote.example")


if __name__ == "__main__":
    unittest.main()

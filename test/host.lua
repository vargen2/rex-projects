-- Runs the script's git and folder code inside Rex's own Lua (gopher-lua), which
-- differs from LuaJIT in ways that matter: a gsub call inside a ".." expression
-- followed by :gmatch once panicked it. Run with:  rex do test/host.lua
-- It needs git. It makes and removes a repository in a temporary folder.
local dir = (os.getenv("TMPDIR") or "/tmp") .. "/rex-projects-host-" .. os.time()
local function run(...)
  local r = rex.exec({ ... })
  assert(r and r.ok, "failed: " .. table.concat({ ... }, " "))
  return r
end
run("mkdir", "-p", dir .. "/repo")
run("git", "-C", dir .. "/repo", "init", "-q", "-b", "main")
run("git", "-C", dir .. "/repo", "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "--allow-empty", "-m", "i")
local here = debug and debug.getinfo and debug.getinfo(1, "S").source:match("^@(.*)/test/[^/]+$") or "."
local P = dofile(here .. "/projects.lua").setup{ state_file = dir .. "/state.json", worktrees = dir .. "/wt" }
local I = P._internal

local trees = I.worktrees(dir .. "/repo")
assert(#trees == 1 and trees[1].branch == "main", "one checkout on main")
local wt = I.add_worktree(dir .. "/repo", "feat/x", "main")
assert(wt == dir .. "/wt/repo/feat-x", "worktree folder: " .. tostring(wt))
assert(#I.worktrees(dir .. "/repo") == 2)
local rows = I.checkout_rows(dir .. "/repo")
assert(rows[1].title == "Current checkout" and #rows == 3, "rows: " .. #rows)
assert(#I.subfolders(dir) >= 2)
assert(I.base_rows(dir .. "/repo")[1].id == "main")
I.load_state().projects[1] = dir .. "/repo"; I.save_state(); I.reset()
assert(I.load_state().projects[1] == dir .. "/repo", "state round trip")
local agents = I.agent_rows()
assert(agents[1].id == "claude" and agents[2].id == "shell", "default agents, Claude first")
P.setup{ agents = { { id = "agy", title = "Antigravity", command = "agy" }, { id = "shell", title = "Terminal" } } }
assert(I.agent_rows()[1].id == "agy" and I.find_agent("agy").command == "agy", "agents from setup")
assert(I.find_agent("nope") == nil)
-- The worktree-script helpers, whose gsubs are the kind that once panicked here.
assert(I.shell_quote("it's") == "'it'\\''s'", "shell_quote: " .. I.shell_quote("it's"))
assert(I.script_dir("/p", { dir = ".claude/worktrees/{name}" }, "login") == "/p/.claude/worktrees/login")
assert(I.valid_script_name("login-2") and not I.valid_script_name("feat/login"))
run("mkdir", "-p", dir .. "/repo/scripts")
run("sh", "-c", "printf '#!/bin/sh\\n' > '" .. dir .. "/repo/scripts/up.sh' && chmod +x '" .. dir .. "/repo/scripts/up.sh'")
P.setup{ worktree_scripts = { { script = "scripts/up.sh", dir = "t/{name}" } } }
assert(I.worktree_script(dir .. "/repo").script == "scripts/up.sh", "script found")
P.setup{ worktree_scripts = {} }
run("rm", "-rf", dir)
return "host ok"

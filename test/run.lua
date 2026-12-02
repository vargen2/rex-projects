-- Tests for projects.lua against a stand-in for the rex table and real git.
-- Run: luajit test/run.lua   (any Lua 5.1 works; needs git on PATH)

local function sh(s) return "'" .. s:gsub("'", "'\\''") .. "'" end
local function capture(cmd)
  local p = io.popen(cmd .. " 2>/tmp/rex-projects-stderr; echo \"::$?\"")
  local out = p:read("*a"); p:close()
  local body, code = out:match("^(.*)::(%d+)\n$")
  local ef = io.open("/tmp/rex-projects-stderr"); local err = ef:read("*a"); ef:close()
  return body, tonumber(code), err
end

-- A JSON codec just big enough for { projects = {...}, last = {k = v} }.
local json = {}
function json.encode(v)
  local t = type(v)
  if t == "string" then return '"' .. v:gsub('[\\"]', "\\%0") .. '"' end
  if t ~= "table" then return tostring(v) end
  if #v > 0 or next(v) == nil then
    local parts = {}
    for _, x in ipairs(v) do parts[#parts + 1] = json.encode(x) end
    return "[" .. table.concat(parts, ",") .. "]"
  end
  local parts = {}
  for k, x in pairs(v) do parts[#parts + 1] = json.encode(k) .. ":" .. json.encode(x) end
  return "{" .. table.concat(parts, ",") .. "}"
end
function json.decode(s)
  local pos = 1
  local function ws() pos = s:find("%S", pos) or #s + 1 end
  local value
  function value()
    ws()
    local c = s:sub(pos, pos)
    if c == '"' then
      local out = {}
      pos = pos + 1
      while s:sub(pos, pos) ~= '"' do
        if s:sub(pos, pos) == "\\" then pos = pos + 1 end
        out[#out + 1] = s:sub(pos, pos); pos = pos + 1
      end
      pos = pos + 1
      return table.concat(out)
    elseif c == "[" then
      local list = {}; pos = pos + 1; ws()
      if s:sub(pos, pos) == "]" then pos = pos + 1 return list end
      while true do
        list[#list + 1] = value(); ws()
        local d = s:sub(pos, pos); pos = pos + 1
        if d == "]" then return list end
      end
    elseif c:match("[%-%d]") then
      local num = s:match("^-?%d+%.?%d*[eE]?[-+]?%d*", pos)
      pos = pos + #num
      return tonumber(num)
    elseif c == "{" then
      local obj = {}; pos = pos + 1; ws()
      if s:sub(pos, pos) == "}" then pos = pos + 1 return obj end
      while true do
        local k = value(); ws(); pos = pos + 1
        obj[k] = value(); ws()
        local d = s:sub(pos, pos); pos = pos + 1
        if d == "}" then return obj end
      end
    end
    error("bad json at " .. pos)
  end
  return value()
end

-- The scripted answers rex.ui gives, in order, and what it was asked.
local answers, asked, actions, binds, calls, queued = {}, {}, {}, {}, {}, {}
local function answer(x) answers[#answers + 1] = x end
-- The sessions session.list reports as open.
local live = {}

rex = {
  json = json,
  log = function(level, msg) io.stderr:write("[" .. level .. "] " .. msg .. "\n") end,
  exec = function(argv)
    local parts = {}
    for _, a in ipairs(argv) do parts[#parts + 1] = sh(a) end
    local out, code, err = capture(table.concat(parts, " "))
    return { ok = code == 0, code = code, stdout = out, stderr = err }
  end,
  action = function(spec) actions[spec.name] = spec end,
  bind = function(key, name) binds[key] = name end,
  unbind = function(key) binds[key] = nil end,
  ui = {
    pick = function(spec)
      asked[#asked + 1] = spec
      local a = table.remove(answers, 1)
      if a == nil then return nil, "cancelled" end
      if type(a) == "table" then return a end -- typed text, as allow_other gives
      -- A string answer is matched against a row's title, "#n" by index.
      for _, row in ipairs(spec.items) do
        if row.title == a or row.id == a then return row.id end
      end
      error("no row " .. tostring(a) .. " in " .. spec.title)
    end,
    input = function(spec)
      asked[#asked + 1] = spec
      local a = table.remove(answers, 1)
      if a == nil then return nil, "cancelled" end
      return a
    end,
  },
  layout = { block = function(t) return t end },
  -- session.list answers from live and is not recorded, so calls holds
  -- only what the script made.
  call = function(method, args)
    if method == "session.list" then return { sessions = live } end
    calls[#calls + 1] = { method, args }
    if method == "session.new_window" then return { window_id = "w2" } end
    return { session_id = "s1" }
  end,
  client = { queue = function(m, a) queued[#queued + 1] = { m, a } end },
}

local tmp = os.tmpname(); os.remove(tmp); os.execute("mkdir -p " .. sh(tmp))
local function git(dir, ...)
  local a = { "git", "-C", dir, ... }
  for i, v in ipairs(a) do a[i] = sh(v) end
  local _, code = capture(table.concat(a, " "))
  assert(code == 0, "git failed: " .. table.concat(a, " "))
end
local repo = tmp .. "/code/my-app"
os.execute("mkdir -p " .. sh(repo))
git(repo, "init", "-q", "-b", "main")
git(repo, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "--allow-empty", "-m", "init")
git(repo, "branch", "feature-x")
os.execute("mkdir -p " .. sh(tmp .. "/plain"))

package.loaded.projects = nil
local P = dofile("projects.lua").setup{
  worktrees = tmp .. "/wt",
  state_file = tmp .. "/state/projects.json",
  roots = {},
}
local I = P._internal
assert(binds["alt+cmd+n"] == "new_project_session", "default key bound")
P.setup{ key = "ctrl+alt+p" }
assert(binds["alt+cmd+n"] == nil and binds["ctrl+alt+p"] == "new_project_session", "key moves")

local n = 0
local function test(name, fn)
  n = n + 1
  asked, calls, queued, live = {}, {}, {}, {}
  local ok, err = pcall(fn)
  print((ok and "ok   " or "FAIL ") .. name .. (ok and "" or ("\n     " .. tostring(err))))
  if not ok then os.exit(1) end
end

test("path helpers", function()
  assert(I.expand("  ~/x  ") == I.slashes(os.getenv("HOME") or os.getenv("USERPROFILE")) .. "/x")
  assert(I.expand('"/a/b"') == "/a/b")
  assert(I.expand("C:\\Users\\me") == "C:/Users/me")
  assert(I.basename("/a/b/") == "b")
end)

test("add a project, then it is listed and persisted", function()
  answers = { "Add project…", { text = repo }, "Current checkout", "Claude Code" }
  I.run({})
  assert(#calls == 1, "session created")
  assert(calls[1][2].initial_windows[1].layout.options.cwd == repo, "cwd is the repo")
  assert(calls[1][2].label == "my-app")
  local f = io.open(tmp .. "/state/projects.json"); local text = f:read("*a"); f:close()
  assert(text:find("my-app", 1, true), "state file written: " .. text)
  I.reset()
  local rows = I.project_rows()
  assert(rows[1].title == "my-app" and rows[#rows].title == "Add project…")
end)

test("a folder that is not a repository still starts a session", function()
  answers = { "Add project…", { text = tmp .. "/plain" }, "Add plain", "Current folder", "Claude Code" }
  I.run({})
  assert(calls[1][2].initial_windows[1].layout.options.cwd == tmp .. "/plain")
end)

test("a path that is not a folder is refused without a session", function()
  answers = { "Add project…", { text = tmp .. "/missing" } }
  I.run({})
  assert(#calls == 0)
end)

test("the browser lists folders alike, and Return on one adds it", function()
  answers = { "Add project…", { text = tmp .. "/code" } }
  I.run({})
  local page = asked[3]
  assert(page.allow_other, "typing a path is allowed")
  assert(page.items[1].title == "Add code", "first row adds the folder: " .. page.items[1].title)
  assert(page.items[2].title == "..", "second row goes up")
  local row
  for _, r in ipairs(page.items) do if r.title == "my-app" then row = r end end
  assert(row and row.icon == "folder" and row.detail == nil, "every folder looks alike")
  -- Choose the repository: it is added and the flow moves on to the checkout.
  answers = { "Add project…", { text = tmp .. "/code" }, "my-app", "Current checkout", "Claude Code" }
  asked, calls = {}, {}
  I.run({})
  assert(calls[1][2].initial_windows[1].layout.options.cwd == repo)
end)

test("Return on a plain folder opens it and .. goes back up", function()
  answers = { "Add project…", { text = tmp }, "code", ".." , { text = tmp .. "/missing" } }
  I.run({})
  assert(#calls == 0)
  -- Page 3 lists tmp, page 4 lists code, page 5 is tmp again after "..".
  assert(asked[4].placeholder:find("code", 1, true))
  assert(asked[5].items[1].title == "Add " .. I.basename(tmp))
end)

test("new worktree from a base creates branch, folder and session", function()
  answers = { "my-app", "New worktree…", "feat/login", "main", "Claude Code" }
  I.run({})
  local want = tmp .. "/wt/my-app/feat-login"
  assert(calls[1][2].initial_windows[1].layout.options.cwd == want, tostring(calls[1][2].initial_windows[1].layout.options.cwd))
  assert(calls[1][2].label == "my-app · feat/login")
  assert(queued[1][1] == "session.select")
  local trees = I.worktrees(repo)
  assert(#trees == 2 and trees[2].branch == "feat/login")
end)

test("an existing branch needs no base prompt", function()
  answers = { "my-app", "New worktree…", "feature-x", "Claude Code" }
  I.run({})
  assert(#asked == 4, "project, checkout, name, agent only; got " .. #asked)
  assert(#calls == 1)
end)

test("existing worktrees are listed and the last choice comes first", function()
  local rows = I.checkout_rows(repo)
  assert(rows[1].title == "feature-x", "last used first: " .. rows[1].title)
  answers = { "my-app", "feat/login", "Claude Code" }
  I.run({})
  assert(calls[1][2].label == "my-app · feat/login")
end)

test("the agent step offers Claude first and types its command", function()
  answers = { "my-app", "Current checkout", "Claude Code" }
  I.run({})
  local agent_step = asked[#asked]
  assert(agent_step.placeholder == "Open with")
  assert(agent_step.items[1].id == "claude", "Claude is the default")
  local w = calls[1][2].initial_windows[1]
  assert(w.layout.options.initial_input == "claude\n", tostring(w.layout.options.initial_input))
  assert(w.window_label == "claude")
end)

test("Terminal opens a plain shell", function()
  answers = { "my-app", "Current checkout", "Terminal" }
  I.run({})
  local w = calls[1][2].initial_windows[1]
  assert(w.layout.options.initial_input == nil and w.window_label == "shell")
end)

test("agents come from setup, and ask_agent = false opens the first", function()
  P.setup{ agents = {
    { id = "agy", title = "Antigravity", command = "agy" },
    { id = "shell", title = "Terminal" },
  } }
  answers = { "my-app", "Current checkout", "Antigravity" }
  I.run({})
  assert(calls[1][2].initial_windows[1].layout.options.initial_input == "agy\n")
  P.setup{ ask_agent = false }
  asked, calls = {}, {}
  answers = { "my-app", "Current checkout" }
  I.run({})
  assert(#asked == 2, "no agent step")
  assert(calls[1][2].initial_windows[1].layout.options.initial_input == "agy\n")
  P.setup{ ask_agent = true, agents = {
    { id = "claude", title = "Claude Code", command = "claude" },
    { id = "shell", title = "Terminal" },
  } }
end)

test("cancelling the agent step creates nothing", function()
  answers = { "my-app", "Current checkout" }
  I.run({})
  assert(#calls == 0)
end)

test("projects opened more often and more lately are listed first", function()
  local other = tmp .. "/code/aaa-other"
  os.execute("mkdir -p " .. sh(other))
  git(other, "init", "-q", "-b", "main")
  I.load_state().projects[#I.load_state().projects + 1] = other
  -- my-app has sessions from the tests above; aaa-other sorts first by name
  -- but has none, so my-app leads.
  local rows = I.project_rows()
  assert(rows[1].title == "my-app", "used first: " .. rows[1].title)
  -- Opening aaa-other more often than my-app moves it up.
  local uses = I.load_state().uses
  uses[repo] = { count = 2, at = os.time() - 2 * 86400 }      -- 2 x 1
  uses[other] = { count = 1, at = os.time() }                  -- 1 x 4
  rows = I.project_rows()
  assert(rows[1].title == "aaa-other", "frecent first: " .. rows[1].title)
  -- An old habit fades: 8 uses a month ago (8 x 1/4 = 2) lose to 1 today.
  uses[repo] = { count = 8, at = os.time() - 30 * 86400 }
  assert(I.frecency(repo) < I.frecency(other))
  -- Uses survive a save and load.
  I.save_state(); I.reset()
  assert(I.load_state().uses[other].count == 1, "uses persisted")
end)

test("opening a session records a use", function()
  local before = (I.load_state().uses[repo] or { count = 0 }).count
  answers = { "my-app", "Current checkout", "Terminal" }
  I.run({})
  assert(I.load_state().uses[repo].count == before + 1)
  -- Cancelling records nothing.
  answers = { "my-app", "Current checkout" }
  I.run({})
  assert(I.load_state().uses[repo].count == before + 1)
end)

test("a folder whose session is still open gets a new tab there", function()
  answers = { "my-app", "Current checkout", "Claude Code" }
  I.run({})
  assert(calls[1][1] == "session.create" and I.load_state().sessions[repo] == "s1")
  calls, queued = {}, {}
  live = { { session_id = "s1", label = "renamed" } }
  answers = { "my-app", "Current checkout", "Terminal" }
  I.run({})
  assert(#calls == 1 and calls[1][1] == "session.new_window", "tab added: " .. tostring(calls[1] and calls[1][1]))
  assert(calls[1][2].session_id == "s1" and calls[1][2].layout.options.cwd == repo)
  assert(queued[1][2].session_id == "s1" and queued[1][2].window_id == "w2", "tab shown")
  -- Once the session is closed, the folder gets a new one.
  calls, live = {}, {}
  answers = { "my-app", "Current checkout", "Claude Code" }
  I.run({})
  assert(calls[1][1] == "session.create")
  I.reset()
  assert(I.load_state().sessions[repo] == "s1", "session persisted")
end)

test("a project's worktree script makes the worktree in the session", function()
  os.execute("mkdir -p " .. sh(repo .. "/scripts"))
  local f = io.open(repo .. "/scripts/wt-up.sh", "w"); f:write("#!/bin/sh\n"); f:close()
  os.execute("chmod +x " .. sh(repo .. "/scripts/wt-up.sh"))
  P.setup{ worktree_scripts = {
    { script = "scripts/missing.sh", dir = "nowhere/{name}" },
    { script = "scripts/wt-up.sh", dir = ".trees/{name}" },
  } }
  local trees_before = #I.worktrees(repo)
  -- The script's default base: no base argument.
  answers ={ "my-app", "New worktree…", "login", "Script default", "Claude Code" }
  I.run({})
  local tree = repo .. "/.trees/login"
  local w = calls[1][2].initial_windows[1]
  assert(w.layout.options.cwd == repo, "runs in the project: " .. tostring(w.layout.options.cwd))
  assert(w.layout.options.initial_input == "./scripts/wt-up.sh 'login' && cd '" .. tree .. "' && claude\n",
    tostring(w.layout.options.initial_input))
  assert(calls[1][2].label == "my-app · login")
  assert(asked[3].placeholder:find("scripts/wt-up.sh", 1, true), "the name prompt names the script")
  assert(I.load_state().last[repo] == tree and I.load_state().sessions[tree] == "s1", "remembered as the tree")
  assert(#I.worktrees(repo) == trees_before, "git worktree add was not run")

  -- A chosen base is passed on; a plain shell gets no agent command.
  asked, calls = {}, {}
  answers = { "my-app", "New worktree…", "other", "main", "Terminal" }
  I.run({})
  assert(calls[1][2].initial_windows[1].layout.options.initial_input ==
    "./scripts/wt-up.sh 'other' 'main' && cd '" .. repo .. "/.trees/other'\n")

  -- A name the script could not take is refused before anything is made.
  asked, calls = {}, {}
  answers = { "my-app", "New worktree…", "feat/login" }
  I.run({})
  assert(#calls == 0)

  -- A worktree that is already there skips the base prompt.
  os.execute("mkdir -p " .. sh(repo .. "/.trees/there"))
  asked, calls = {}, {}
  answers = { "my-app", "New worktree…", "there", "Claude Code" }
  I.run({})
  assert(#asked == 4, "project, checkout, name, agent only; got " .. #asked)

  P.setup{ worktree_scripts = {} }
  os.execute("rm -rf " .. sh(repo .. "/scripts") .. " " .. sh(repo .. "/.trees"))
end)

test("base rows lead with the current branch and skip duplicates", function()
  local rows = I.base_rows(repo)
  assert(rows[1].id == "main")
  local seen = {}
  for _, r in ipairs(rows) do assert(not seen[r.id]); seen[r.id] = true end
end)

test("an invalid branch name is refused before anything is made", function()
  answers = { "my-app", "New worktree…", "bad..name" }
  I.run({})
  assert(#calls == 0)
end)

test("cancelling at any step creates nothing", function()
  answers = { "my-app" }
  I.run({})
  assert(#calls == 0)
end)

test("a session on another host is refused", function()
  local ok = pcall(I.run, { server = "studio" })
  assert(not ok)
end)

test("a corrupt state file is an empty list", function()
  local f = io.open(tmp .. "/state/projects.json", "w"); f:write("{not json"); f:close()
  I.reset()
  assert(#I.load_state().projects == 0)
end)

os.execute("rm -rf " .. sh(tmp))
print(n .. " passed")

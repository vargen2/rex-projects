# rex-projects

> Fork of [almonk/rex-projects](https://github.com/almonk/rex-projects) that adds an "open with" step: start Claude Code, a terminal, or another agent in the chosen checkout.

A [Rex](https://www.superlogical.com/rex) Lua script that adds **New Session in Project…** (`⌥⌘N`).

1. **Pick a project** from a list you keep, or choose **Add project…**. That opens a folder browser: Return on a repository adds it, Return on any other folder opens it, the first row adds the folder you're in, and typing a path jumps straight there.
2. **Pick where to work:** the current checkout, a worktree the project already has, or **New worktree…**. The choice you made last for a project is listed first next time.
3. For a new worktree, **name the branch**, then **pick what it starts from** (the current branch, the remote's default branch, or any local branch). An existing branch skips that last prompt.

4. **Pick what to open there**: Claude Code, a plain terminal, or another agent. The first in your list is the default, so Return picks it.

Rex then opens a session in that folder. If the session it opened there last time is still open, it adds a tab to that session instead, so each checkout keeps one session however often you open it. **Remove Project from List…** forgets a project without touching its folder.

## Install

Save `projects.lua` next to your `init.lua` (`~/.config/rex/` on macOS and Linux) and add this line to `init.lua`:

```lua
require("projects")
```

Servers older than control API revision 17 have no `rex.ui`; the script then does nothing.

## Configure

All settings are optional.

```lua
require("projects").setup{
  key       = "alt+cmd+n",        -- false binds no key
  worktrees = "~/.rex/worktrees", -- new worktrees go in <dir>/<project>/<branch>
  roots     = { "~/Code" },       -- folders whose repositories are listed without adding them
  agents    = {                   -- what step 4 offers, default first
    { id = "claude", title = "Claude Code", command = "claude" },
    { id = "shell",  title = "Terminal" }, -- no command: a plain shell
    { id = "agy",    title = "Antigravity", command = "agy" },
  },
  ask_agent = true,               -- false skips step 4 and opens the first agent
  worktree_scripts = {            -- repositories that make their own worktrees
    { script = "scripts/worktree-up.sh", dir = ".claude/worktrees/{name}" },
  },
}
```

**Worktree scripts.** When a project has a runnable file at one of the `worktree_scripts` paths, **New worktree…** asks for a name instead of a branch (letters, digits, `.`, `_`, `-`). It then offers **Script default** above the usual bases. The new session opens in the project and types `<script> <name> [<base>] && cd <dir> && <agent>`. The script makes the worktree, names its branch and installs whatever it installs, in plain sight in the terminal. The agent starts in `dir` (`{name}` is the name, relative to the project) only once the script succeeds. A `dir` that already exists skips the base prompt, and the script is run again on it. Projects without such a file keep the plain `git worktree add`.

`REX_WORKTREES` and `REX_PROJECTS` set the worktree folder and one scan root when `setup` doesn't.

The project list, each project's last choice and the session opened for each folder are kept in `projects.json` under your config folder (`$XDG_CONFIG_HOME/rex`, `~/.config/rex`, or `%APPDATA%\rex` on Windows).

## What it needs

- Git 2.x on the server's `PATH`. A folder that is not a repository still works, as a plain folder.
- The projects live on the machine that runs the Rex server. A session on another host is refused.
- Everything runs through `rex.exec` with argument lists, never a shell, so paths with spaces or quotes are safe.

Tested on macOS with Git 2.54. Windows and Linux code paths (`cmd`, `dir`, `%APPDATA%`) follow the same logic but have not been run.

An agent's `command` is typed into the new session's shell, so your shell's `PATH` and setup apply, and the shell stays open when the agent exits. An agent's `icon` can be any `rex.ui.pick` icon name; it defaults to `code` for agents and `terminal` for a plain shell.

Tests: `luajit test/run.lua` (stand-in `rex`, real git) and `rex do test/host.lua` (Rex's own Lua).

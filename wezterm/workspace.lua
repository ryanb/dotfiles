local wezterm = require 'wezterm'
local act = wezterm.action

local M = {}

local last_used = {}

wezterm.on('update-status', function(window, _pane)
  local name = window:active_workspace()
  last_used[name] = os.time()
end)

M.switcher = wezterm.action_callback(function(window, pane)
  local current = window:active_workspace()
  local workspaces = wezterm.mux.get_workspace_names()

  table.sort(workspaces, function(a, b)
    local ta = last_used[a] or 0
    local tb = last_used[b] or 0
    return ta > tb
  end)

  local choices = {}
  for _, name in ipairs(workspaces) do
    if name ~= current then
      table.insert(choices, { label = name })
    end
  end

  window:perform_action(
    act.InputSelector {
      title = 'Switch Workspace',
      fuzzy = true,
      choices = choices,
      action = wezterm.action_callback(function(inner_window, inner_pane, _id, label)
        if label then
          inner_window:perform_action(act.SwitchToWorkspace { name = label }, inner_pane)
        end
      end),
    },
    pane
  )
end)

local function has_claude(workspace)
  for _, mux_win in ipairs(wezterm.mux.all_windows()) do
    if mux_win:get_workspace() == workspace then
      local info = mux_win:active_tab():active_pane():get_foreground_process_info()
      -- The native install's executable is named after its version, so match argv instead.
      if info and info.argv[1] and info.argv[1]:match('claude$') then
        return true
      end
    end
  end
  return false
end

local function pick(current, better, include)
  local best_name = nil
  local best_time = nil
  for _, name in ipairs(wezterm.mux.get_workspace_names()) do
    local t = last_used[name] or 0
    if name ~= current and (best_time == nil or better(t, best_time)) and (not include or include(name)) then
      best_name = name
      best_time = t
    end
  end
  return best_name
end

local function newer(a, b) return a > b end

local function switch_by(better, include)
  return wezterm.action_callback(function(window, pane)
    local name = pick(window:active_workspace(), better, include)
    if name then
      window:perform_action(act.SwitchToWorkspace { name = name }, pane)
    end
  end)
end

M.previous = switch_by(newer)

M.oldest_claude = switch_by(function(a, b) return a < b end, has_claude)

M.create = wezterm.action_callback(function(window, pane)
  local cwd = pane:get_current_working_dir()
  local dir = cwd.file_path:gsub('/$', '')
  local name = dir:match('([^/]+)$')

  window:perform_action(
    act.SwitchToWorkspace {
      name = name,
      spawn = { cwd = dir },
    },
    pane
  )
end)

M.rename = wezterm.action_callback(function(window, pane)
  local current = window:active_workspace()
  window:perform_action(
    act.PromptInputLine {
      description = 'Rename workspace (' .. current .. '):',
      action = wezterm.action_callback(function(inner_window, inner_pane, line)
        if line and #line > 0 then
          wezterm.mux.rename_workspace(current, line)
        end
      end),
    },
    pane
  )
end)

local shells = { zsh = true, bash = true, sh = true, fish = true }

local function needs_confirm(mux_win)
  for _, tab in ipairs(mux_win:tabs()) do
    for _, p in ipairs(tab:panes()) do
      local name = (p:get_foreground_process_name() or ''):match('([^/]+)$')
      if not shells[name] then
        return true
      end
    end
  end
  return false
end

local function confirm(window, pane, title, on_yes)
  window:perform_action(
    act.InputSelector {
      title = title,
      choices = { { label = 'Yes' }, { label = 'No' } },
      action = wezterm.action_callback(function(_w, _p, _id, label)
        if label == 'Yes' then on_yes() end
      end),
    },
    pane
  )
end

-- Switch away before killing panes, otherwise WezTerm shows an arbitrary workspace.
local function close_workspace(window, pane, ask)
  local mux_win = window:mux_window()
  local target = pick(window:active_workspace(), newer)

  local pane_ids = {}
  for _, tab in ipairs(mux_win:tabs()) do
    for _, p in ipairs(tab:panes()) do
      table.insert(pane_ids, tostring(p:pane_id()))
    end
  end

  local function run()
    if target then
      window:perform_action(act.SwitchToWorkspace { name = target }, pane)
    end
    for _, id in ipairs(pane_ids) do
      wezterm.background_child_process {
        wezterm.executable_dir .. '/wezterm', 'cli', 'kill-pane', '--pane-id', id,
      }
    end
  end

  if ask and needs_confirm(mux_win) then
    confirm(window, pane, 'Close workspace with running programs?', run)
  else
    run()
  end
end

M.close = wezterm.action_callback(function(window, pane)
  close_workspace(window, pane, false)
end)

M.close_tab = wezterm.action_callback(function(window, pane)
  if #window:mux_window():tabs() > 1 then
    window:perform_action(act.CloseCurrentTab { confirm = true }, pane)
  else
    close_workspace(window, pane, true)
  end
end)

return M

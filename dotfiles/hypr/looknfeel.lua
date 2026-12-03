-- Change the default Omarchy look'n'feel.

-- https://wiki.hypr.land/Configuring/Basics/Variables/#general
-- hl.config({
--   general = {
--     -- No gaps between windows or borders.
--     gaps_in = 0,
--     gaps_out = 0,
--     border_size = 0,
--
--     -- Change to niri-like side-scrolling layout.
--     layout = "scrolling",
--   },
-- })

-- https://wiki.hypr.land/Configuring/Basics/Variables/#decoration
-- hl.config({
--   decoration = {
--     -- Use round window corners.
--     rounding = 8,
--
--     -- Dim unfocused windows (0.0 = no dim, 1.0 = fully dimmed).
--     dim_inactive = true,
--     dim_strength = 0.15,
--   },
-- })

-- https://wiki.hypr.land/Configuring/Basics/Variables/#animations
-- hl.config({
--   animations = {
--     -- Disable all animations.
--     enabled = false,
--   },
-- })

-- https://wiki.hypr.land/Configuring/Basics/Variables/#layout
-- hl.config({
--   layout = {
--     -- Avoid overly wide single-window layouts on wide screens.
--     single_window_aspect_ratio = { 1, 1 },
--   },
-- })

-- https://wiki.hypr.land/Configuring/Layouts/Scrolling-Layout/
-- hl.config({
--   scrolling = {
--     -- See only one column per screen instead of two.
--     column_width = 0.97,
--   },
-- })

-- Opt another application in to Omarchy's standard transparency.
-- Find its class with: hyprctl clients
-- o.transparent_window("my-app")
-- o.transparent_window("my-app", "0.9 0.85") -- Custom active/inactive opacity.

-- Bigger Quake console (SUPER + grave).
-- Omarchy sizes the console at half the usable screen height, in a centered
-- panel at most twice as wide as it is tall. Change these two numbers to taste:
-- share is the portion of the usable height, box is the width limit as a
-- multiple of that height.
local console_share = 0.85
local console_box = 2.5

local CONSOLE = "special:qconsole"

local function console_gaps(monitor)
  if not monitor or not monitor.scale or monitor.scale <= 0 then
    return nil
  end

  -- Width and height are physical pixels, so a rotated monitor reports them
  -- the way the panel is built; gaps are logical, hence the scale first.
  local width, height = monitor.width, monitor.height
  if monitor.transform % 2 == 1 then
    width, height = height, width
  end

  local reserved = monitor.reserved
  height = height / monitor.scale - reserved.top - reserved.bottom
  width = width / monitor.scale - reserved.left - reserved.right

  -- A single tiled window keeps the centered panel; a second app gets the
  -- whole width back, the same way Omarchy's own console sizing behaves.
  local tiled = 0
  for _, window in ipairs(hl.get_workspace_windows(CONSOLE)) do
    if not window.floating then
      tiled = tiled + 1
    end
  end

  local tall = math.floor(height * console_share)
  local wide = width
  if tiled <= 1 then
    wide = math.min(width, tall * console_box)
  end

  local side = math.floor((width - wide) / 2)

  return { top = 0, right = side, bottom = math.floor(height - tall), left = side }
end

local function console_monitor()
  local ws = hl.get_workspace(CONSOLE)
  local mon = ws and ws.visible and ws.monitor

  if mon and mon.scale and mon.scale > 0 then
    return mon
  end

  return hl.get_active_monitor()
end

local last = nil

local function size_console(monitor)
  local gaps = console_gaps(monitor or console_monitor())
  if not gaps then
    return
  end

  local key = table.concat({ gaps.top, gaps.right, gaps.bottom, gaps.left }, ":")
  if key == last then
    return
  end
  last = key

  hl.workspace_rule({
    workspace = CONSOLE,
    gaps_in = 0,
    gaps_out = gaps,
    no_border = true,
  })

  -- Land the new gaps right away instead of a frame later.
  hl.exec_scheduled_prop_refresh_immediately()
end

-- Runs after Omarchy's own qconsole handlers (user files load last), so these
-- gaps win over the shipped ones.
size_console()

hl.on("workspace.special_active", function(ws, mon)
  if ws and ws.name == CONSOLE then
    size_console(mon)
  end
end)

hl.on("workspace.move_to_monitor", function(ws, mon)
  if ws and ws.name == CONSOLE then
    size_console(mon)
  end
end)

hl.on("monitor.layout_changed", function()
  size_console()
end)

hl.on("monitor.focused", function()
  size_console()
end)

local function recount_console()
  local ws = hl.get_workspace(CONSOLE)
  if ws and ws.visible then
    size_console()
  end
end

hl.on("window.open", recount_console)
hl.on("window.destroy", recount_console)
hl.on("window.move_to_workspace", recount_console)
hl.on("window.update_rules", recount_console)


-- BEGIN difference-of-opinionated
hl.config({
  decoration = {
    inactive_opacity = 0.98,
  },
})
-- END difference-of-opinionated

---@module 'lsp.core.filetype_switch'
---@brief An on/off switch with a global default and per-filetype overrides.
---@description
--- What `lsp.core.inlay_hints`, `lsp.core.lightbulb`, `lsp.core.implement` and
--- `lsp.core.winbar` share: who is on, how that is changed, and what is said
--- about it. Each of them makes its own switch and keeps what is its own --
--- what a change does to the buffers on screen (`apply`).
---
--- Two levels, and the second wins: an absent filetype inherits the global
--- default, `false` is an override like `true`. Absent is not the same as
--- `false`, which is why the overrides are a map and not a list.

local M = {}

---@class LspFiletypeSwitch.Spec
---@field label string            How messages call the feature ("inlay hints").
---@field notify table            Notifier of the module the switch belongs to.
---@field default boolean         The global default before any `reset()`.

---@class LspFiletypeSwitch
---@field apply fun(ft: string|nil): string|nil # Puts a changed state into effect, for one filetype or (nil) all of them. What it returns ends the message of `set`.
---@field refuse (fun(): boolean)|nil           # True when `set` must change nothing; it says why itself.
---@field enabled fun(ft: string|nil): boolean
---@field set fun(value: boolean, ft: string|nil): boolean
---@field toggle fun(ft: string|nil): boolean
---@field clear fun(ft: string)
---@field overridden fun(): string[]
---@field reset fun(enable: boolean, filetypes: any)
---@field wanted fun(): boolean
---@field append_overrides fun(lines: string[])

---@param value boolean
---@return "on"|"off"
local function on_off(value)
  return value and "on" or "off"
end

--- A new switch with its own state.
---@param spec LspFiletypeSwitch.Spec
---@return LspFiletypeSwitch
function M.new(spec)
  local label, notify = spec.label, spec.notify
  local global = spec.default
  ---@type table<string, boolean>
  local overrides = {}

  ---@type LspFiletypeSwitch
  local S = { apply = function() end }

  --- Start over from the configuration. Only a name with a boolean counts as
  --- an override. Applies nothing and says nothing.
  ---@param enable boolean
  ---@param filetypes any # The `filetypes` option as the user wrote it.
  ---@return nil
  function S.reset(enable, filetypes)
    global = enable
    overrides = {}
    if type(filetypes) == "table" then
      for ft, value in pairs(filetypes) do
        if type(ft) == "string" and type(value) == "boolean" then
          overrides[ft] = value
        end
      end
    end
  end

  --- Whether the feature is on for a filetype.
  ---@param ft string|nil # nil asks for the global default.
  ---@return boolean
  function S.enabled(ft)
    if ft ~= nil and overrides[ft] ~= nil then
      return overrides[ft]
    end
    return global
  end

  --- Whether any buffer can want the feature: on by default, or an override.
  ---@return boolean
  function S.wanted()
    return global or next(overrides) ~= nil
  end

  --- Set the global default, or one filetype's override.
  ---@param value boolean
  ---@param ft string|nil # nil sets the global default.
  ---@return boolean value # The state now in effect for that scope.
  function S.set(value, ft)
    value = value and true or false
    if S.refuse and S.refuse() then
      return value
    end

    if ft == nil then
      global = value
    else
      overrides[ft] = value
    end

    local tail = S.apply(ft) or ""
    notify.info(("%s %s%s%s"):format(label, on_off(value), ft and (" for " .. ft) or "", tail))
    return value
  end

  --- Flip the global default, or one filetype's effective state.
  ---
  --- Toggling a filetype writes an explicit override even when the result
  --- equals the global default -- otherwise a later change to the global would
  --- silently undo the toggle the user just made.
  ---@param ft string|nil
  ---@return boolean value
  function S.toggle(ft)
    return S.set(not S.enabled(ft), ft)
  end

  --- Drop a filetype's override so it follows the global default again.
  ---@param ft string
  ---@return nil
  function S.clear(ft)
    if overrides[ft] == nil then
      notify.info(("%s: %s had no override"):format(label, ft))
      return
    end
    overrides[ft] = nil
    S.apply(ft)
    notify.info(("%s: %s follows the global default (%s)"):format(label, ft, on_off(global)))
  end

  --- Filetypes that carry an explicit override, sorted.
  ---@return string[]
  function S.overridden()
    ---@type string[]
    local fts = vim.tbl_keys(overrides)
    table.sort(fts)
    return fts
  end

  --- Append the overrides to the lines of a `status()`, after an empty line.
  ---@param lines string[]
  ---@return nil
  function S.append_overrides(lines)
    local fts = S.overridden()
    lines[#lines + 1] = ""
    if #fts == 0 then
      lines[#lines + 1] = "per-filetype overrides: (none)"
      return
    end
    lines[#lines + 1] = "per-filetype overrides"
    for _, ft in ipairs(fts) do
      lines[#lines + 1] = ("  %-16s %s"):format(ft, on_off(overrides[ft]))
    end
  end

  return S
end

return M

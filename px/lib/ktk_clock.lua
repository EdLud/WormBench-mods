-- KTK clock: Kill the King's attack time, for the scheme rules that read it.

local M = {}

local source

-- Kill the King sets the clock's reader at install.
function M.set(fn) source = fn end

-- The least attack time left, in ms, of the colours still attacking; nil when no King plays.
function M.left()
  return source and source() or nil
end

return M

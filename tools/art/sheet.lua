-- Source registration is shared by the catalogue and export. Offset selects
-- the artist's paint in a saved sheet. Never modify a slice or cel on disk.
local sheet = {}

function sheet.bounds(slice, family)
  local b = slice.bounds
  local offset = family.source_offset
  if not offset then return b end
  return Rectangle(b.x + offset[1], b.y + offset[2], b.width, b.height)
end

-- Called only on the remaining margins after every slice has been copied.
-- All other paint outside a registered slice remains an export error.
function sheet.checkMargins(rest, family)
  for _,p in ipairs(family.margin_marks or {}) do
    rest:clear(Rectangle(p[1],p[2],1,1))
  end
  return rest:isEmpty()
end

return sheet

-- Export the visible paint inside registered Aseprite slices, in native pixels.
-- A document may be rearranged freely. The slice ID binds it to its game PNG.
local registration = dofile("tools/art/sheet.lua")
local root, temp = app.params.root, app.params.temp
local file = assert(io.open(temp .. "/request.json", "r"))
local request = json.decode(file:read("*a"))
file:close()

local function flatten(sprite, frame)
  local pixels = Image(sprite.width, sprite.height, ColorMode.RGB)
  pixels:drawSprite(sprite, frame)
  return pixels
end

local function read_png(path)
  local name = root .. "/" .. path
  if not app.fs.isFile(name) then return nil end
  local sprite = assert(app.open(name), "Cannot read " .. path)
  local image = flatten(sprite, 1)
  sprite:close()
  return image
end

local pages = {}
local function page(path, w, h)
  if not pages[path] then
    local original = read_png(path)
    if original then
      assert(original.width == w and original.height == h, "Wrong canvas for " .. path)
    end
    -- A few sheets contain unrelated tiles or data channels. Replace only
    -- the registered rectangles, including the pixels an artist erased.
    pages[path] = {before=original, after=original and original:clone() or Image(w,h,ColorMode.RGB)}
  end
  return pages[path].after
end

local changes = {}
local function flush(path)
  local item = pages[path]
  local changed = not item.before or not item.before:isEqual(item.after)
  if changed then
    item.after:saveAs(temp .. "/" .. path)
    table.insert(changes, path)
  end
  if path:match("/art%.png$") and (changed or request.masks[path]) then
    local raw = assert(io.open(temp .. "/" .. path .. ".rgba", "wb"))
    raw:write(item.after.bytes)
    raw:close()
  end
  pages[path] = nil
end

local function place(spec, tile, frame)
  local path = spec.png
  local w,h = tile.width, tile.height
  if not spec.at then
    page(path, w, h)
    pages[path].after = tile
    flush(path)
    return
  end
  local x,y = spec.at[1], spec.at[2]
  local n = frame - 1
  if spec.stride then
    x,y = x + n * spec.stride[1], y + n * spec.stride[2]
  else
    y = y + n * h
  end
  local size = request.atlases[path]
  local atlas = page(path, size[1], size[2])
  atlas:drawImage(tile, Point(x,y), 255, BlendMode.SRC)
end

local function export(family)
  local key = family.key
  local sprite = assert(app.open(root .. "/art/" .. key .. ".aseprite"), key)
  local function require_ok(ok, message) assert(ok, key .. ": " .. message) end
  require_ok(#sprite.frames == family.frames, "Unexpected number of frames")
  local grid = sprite.gridBounds
  require_ok(grid.width == 16 and grid.height == 16, "Keep the 16 x 16 reference grid")
  for _,layer in ipairs(sprite.layers) do
    if layer.name == "Guides - 16 px cell + pivot" then layer.isVisible = false end
  end
  local regions = {}
  for _,slice in ipairs(sprite.slices) do
    local id = slice.name
    local spec = family.slices[id]
    require_ok(spec, "Unknown slice " .. id)
    require_ok(not regions[id], "Duplicate slice " .. id)
    local r = registration.bounds(slice, family)
    require_ok(r.width == spec.size[1] and r.height == spec.size[2], id .. ": changed native size")
    require_ok(r.x >= 0 and r.y >= 0 and r.x+r.width <= sprite.width and r.y+r.height <= sprite.height,
               id .. ": outside the canvas")
    local p = slice.pivot
    require_ok(p and p.x == spec.pivot[1] and p.y == spec.pivot[2], id .. ": missing or moved pivot")
    for other,b in pairs(regions) do
      require_ok(not r:intersects(b), id .. " overlaps " .. other)
    end
    regions[id] = r
  end
  for id in pairs(family.slices) do require_ok(regions[id], "Missing slice " .. id) end
  for frame = 1,#sprite.frames do
    local sheet = flatten(sprite,frame)
    for id,spec in pairs(family.slices) do
      local r = regions[id]
      local tile = Image(sheet,r)
      require_ok(not tile:isEmpty(), id .. ": empty drawing on frame " .. frame)
      place(spec, tile, frame)
      sheet:clear(r)
    end
    require_ok(registration.checkMargins(sheet, family), "Paint outside slices on frame " .. frame)
  end
  sprite:close()
end

for _,family in ipairs(request.families) do export(family) end
for path in pairs(pages) do flush(path) end
local result = assert(io.open(temp .. "/result.json","w"))
result:write(json.encode(changes))
result:close()

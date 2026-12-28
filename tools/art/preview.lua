-- Read-only catalogue preview. Keep the entire saved sheet, even when a brush
-- stroke extends beyond a slice and the game export would reject it.
local registration = dofile("tools/art/sheet.lua")
local family = json.decode(app.params.registration or "{}")
local temp = app.params.temp
local sprite = assert(app.open(app.params.source))
for _,layer in ipairs(sprite.layers) do
  if layer.name == "Guides - 16 px cell + pivot" then layer.isVisible = false end
end
local info = {slices={}, stride=sprite.height, frames=#sprite.frames, outside=0}
for _,slice in ipairs(sprite.slices) do
  local b,p = registration.bounds(slice, family),slice.pivot
  assert(not info.slices[slice.name], "Duplicate slice "..slice.name)
  info.slices[slice.name] = {b.x,b.y,b.width,b.height,p and p.x or 0,p and p.y or 0}
end
local sheet = Image(sprite.width, sprite.height * #sprite.frames, ColorMode.RGB)
for frame = 1,#sprite.frames do
  local pixels = Image(sprite.width, sprite.height, ColorMode.RGB)
  pixels:drawSprite(sprite,frame)
  sheet:drawImage(pixels,Point(0,(frame-1)*sprite.height))
  for _,slice in ipairs(sprite.slices) do pixels:clear(registration.bounds(slice, family)) end
  if not registration.checkMargins(pixels, family) then
    for pixel in pixels:pixels() do
      if app.pixelColor.rgbaA(pixel()) > 0 then info.outside = info.outside + 1 end
    end
  end
end
sheet:saveAs(temp.."/sheet.png")
local file = assert(io.open(temp.."/sheet.json","w"))
file:write(json.encode(info))
file:close()
sprite:close()

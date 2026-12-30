-- Keep a 512-colour reference beside an RGB or indexed canvas.
-- The document only needs slots for the swatches it actually uses.
local path = app.fs.joinPath(app.fs.userConfigPath, "palettes", "aurora-512.gpl")
local colours = Palette{fromFile=path}
assert(colours and #colours == 512, "Install aurora-512.gpl in Aseprite's palettes folder.")

local function pick(sprite, colour)
  if not sprite then return nil, "Open a sprite first" end
  if sprite.colorMode == ColorMode.RGB then return colour end
  if sprite.colorMode ~= ColorMode.INDEXED then return nil, "Use RGB or indexed mode" end
  if #sprite.palettes ~= 1 then return nil, "Multiple frame palettes" end
  local palette = sprite.palettes[1]
  for i = 0, #palette-1 do
    if i ~= sprite.transparentColor and palette:getColor(i).rgbaPixel == colour.rgbaPixel then
      return Color{index=i}
    end
  end
  local index = #palette
  if index >= 256 then return nil, "All 256 slots are full" end
  local nextPalette = Palette(palette)
  nextPalette:resize(index+1)
  nextPalette:setColor(index, colour)
  app.transaction("Add Aurora 512 swatch", function() sprite:setPalette(nextPalette) end)
  return Color{index=index}
end

if not app.isUIAvailable then return pick end

local panel = Dialog{title="Aurora 512"}
local side, gap = 7, 5
local size = 16*side
local function swatch(x,y)
  if y < 0 or y >= size or x < 0 or x >= 2*size+gap then return end
  local offset = 0
  if x >= size then
    if x < size+gap then return end
    offset = 256
    x = x-size-gap
  end
  return offset + (y//side)*16 + x//side
end

local function status(text) panel:modify{id="status", text=text} end
panel:canvas{
  id="swatches", width=2*size+gap, height=size, hexpand=false, vexpand=false,
  onpaint=function(ev)
    local gc = ev.context
    for i=0,511 do
      local origin = i < 256 and 0 or size+gap
      gc.color = colours:getColor(i)
      gc:fillRect(Rectangle(origin + (i%16)*side, ((i%256)//16)*side, side, side))
    end
  end,
  onmousemove=function(ev)
    local i = swatch(ev.x,ev.y)
    if not i then return end
    local c = colours:getColor(i)
    status(("%s  %03d    #%02X%02X%02X"):format(i < 256 and "Aurora" or "Trees", i, c.red, c.green, c.blue))
  end,
  onmousedown=function(ev)
    local i = swatch(ev.x,ev.y)
    if not i or (ev.button ~= MouseButton.LEFT and ev.button ~= MouseButton.RIGHT) then return end
    local ink, err = pick(app.sprite, colours:getColor(i))
    if err then status(err)
    elseif ev.button == MouseButton.RIGHT then app.bgColor = ink
    else app.fgColor = ink end
  end
}
panel:newrow():label{id="status", text="Aurora 0–255     |     Trees 256–511"}
panel:show{wait=false}

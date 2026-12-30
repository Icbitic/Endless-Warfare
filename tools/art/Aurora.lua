-- Modeless colour picker for the game's indexed Aseprite families.
local colours = Palette{fromFile=app.fs.joinPath(app.fs.userConfigPath, "palettes", "Aurora.gpl")}
assert(colours and #colours == 256, "Install Aurora.gpl in Aseprite's palettes folder.")

local function pick(sprite, colour)
  if not sprite then return nil, "Open a sprite first" end
  if sprite.colorMode == ColorMode.RGB then return colour end
  if sprite.colorMode ~= ColorMode.INDEXED then return nil, "Use RGB or indexed mode" end
  if #sprite.palettes ~= 1 then return nil, "Multiple frame palettes" end

  local palette = sprite.palettes[1]
  for i = 0, #palette - 1 do
    if i ~= sprite.transparentColor and palette:getColor(i).rgbaPixel == colour.rgbaPixel then
      return Color{index=i}
    end
  end
  local index = #palette
  if index >= 256 then return nil, "Palette full" end
  -- Append in one undo step. Never reorder the existing colour indices.
  local nextPalette = Palette(palette)
  nextPalette:resize(index + 1)
  nextPalette:setColor(index, colour)
  app.transaction("Add Aurora swatch", function() sprite:setPalette(nextPalette) end)
  return Color{index=index}
end

if not app.isUIAvailable then return pick end

local side = 6
local size = 16 * side
local panel = Dialog{title="Aurora"}
local function swatch(ev)
  if ev.x >= 0 and ev.x < size and ev.y >= 0 and ev.y < size then
    return colours:getColor((ev.y // side) * 16 + ev.x // side)
  end
end

local function status(text) panel:modify{id="status", text=text} end
panel:canvas{
  id="swatches", width=size, height=size, hexpand=false, vexpand=false,
  onpaint=function(ev)
    local gc = ev.context
    for i = 0, 255 do
      gc.color = colours:getColor(i)
      gc:fillRect(Rectangle((i % 16) * side, (i // 16) * side, side, side))
    end
  end,
  onmousemove=function(ev)
    local c = swatch(ev)
    if c then status(("#%02X%02X%02X"):format(c.red, c.green, c.blue)) end
  end,
  onmousedown=function(ev)
    local c = swatch(ev)
    if not c or (ev.button ~= MouseButton.LEFT and ev.button ~= MouseButton.RIGHT) then return end
    local ink, err = pick(app.sprite, c)
    if err then status(err)
    elseif ev.button == MouseButton.RIGHT then app.bgColor = ink
    else app.fgColor = ink end
  end
}
panel:newrow():label{id="status", text="Left FG    Right BG"}
local b = panel.bounds
b.x = math.max(0, app.window.width - b.width - 24)
b.y = math.min(42, math.max(0, app.window.height - b.height))
panel:show{wait=false, bounds=b}
panel:repaint()

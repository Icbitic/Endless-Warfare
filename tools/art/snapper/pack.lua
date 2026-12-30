-- One RGB draft, laid out in the same order as the source sheet.
local function read(path)
  local f = assert(io.open(path, "rb"))
  local value = json.decode(f:read("*a"))
  f:close()
  return value
end

local recipe, grid = read("recipe.json"), read("grid.json")
local evenWidth = recipe.even_width ~= false
local pc = app.pixelColor
local layers = {"Snapped", "Ink joins", "Polish"}
local sprites, palette, seen = {}, {}, {}
local left, right, height = 0, 0, 0

local function remember(c)
  local a = pc.rgbaA(c)
  assert(a == 0 or a == 255, "partial alpha")
  if a == 255 and not seen[c] then
    seen[c] = true
    table.insert(palette, c)
  end
end

-- Estimate ground contact from the last two rows. When even widths are
-- requested, put the transparent column on the shorter side.
for i, id in ipairs(recipe.ids) do
  local base = assert(Image{fromFile="parts/"..i.."-snap.png"})
  local ink = assert(Image{fromFile="parts/"..i.."-ink.png"})
  assert(base.colorMode == ColorMode.RGB and ink.colorMode == ColorMode.RGB)
  local w, h = base.width, base.height
  assert(w == grid[i].native[1] and h == grid[i].native[2])
  assert(w == ink.width and h == ink.height)
  local combined = Image(base)
  combined:drawImage(ink, Point(0,0))
  local lo, hi, count, joins = w, -1, 0, 0
  for p in combined:pixels() do
    remember(base:getPixel(p.x, p.y))
    local line = ink:getPixel(p.x, p.y)
    remember(line)
    if pc.rgbaA(line) > 0 then joins = joins + 1 end
    if pc.rgbaA(p()) > 0 then
      count = count + 1
      if p.y >= h-2 then
        lo = math.min(lo, p.x)
        hi = math.max(hi, p.x)
      end
    end
  end
  assert(hi >= lo, id.." has no foot in its bottom rows")
  local foot = (lo+hi+1)//2
  local extra = evenWidth and w%2 or 0
  local pad = foot*2 < w and extra or 0
  foot = foot + pad
  w = w + extra
  sprites[i] = {id=id, size={w,h}, pivot={foot,h}, pad_left=pad,
                painted=count, ink=joins, pitch=grid[i].pitch}
  left, right, height = math.max(left,foot), math.max(right,w-foot), math.max(height,h)
end
assert(#sprites == #grid)
local function ceil16(n) return math.ceil(n / 16) * 16 end
local anchor = ceil16(left+5-8)+8
local stride, step = ceil16(anchor+right+5), ceil16(height+8)
local width, rows = stride*recipe.columns, #sprites//recipe.columns
local doc = Sprite(width, rows*step+8, ColorMode.RGB)
local bounds = Rectangle(0,0,16,16)
doc.gridBounds = bounds
local colors = Palette(#palette+1)
colors:setColor(0,Color{r=0,g=0,b=0,a=0})
table.sort(palette,function(a,b)
  local function light(c) return pc.rgbaR(c)+2*pc.rgbaG(c)+pc.rgbaB(c) end
  if light(a) == light(b) then return a < b end
  return light(a) < light(b)
end)
for i, c in ipairs(palette) do
  colors:setColor(i,Color{r=pc.rgbaR(c),g=pc.rgbaG(c),b=pc.rgbaB(c),a=255})
end
doc:setPalette(colors)
colors:saveAs("colors.gpl")
local saved_palette = assert(Palette{fromFile="colors.gpl"})
assert(#saved_palette == #colors)
for i,c in ipairs(palette) do assert(saved_palette:getColor(i).rgbaPixel == c) end
local sheets = {Image(doc.spec), Image(doc.spec)}
for i, s in ipairs(sprites) do
  local x = (i-1)%recipe.columns*stride + anchor - s.pivot[1]
  local y = ((i-1)//recipe.columns+1)*step - s.pivot[2]
  s.origin = {x,y}
  local rect = Rectangle(x,y,s.size[1],s.size[2])
  local slice = doc:newSlice(rect)
  slice.name = s.id
  slice.pivot = Point(s.pivot[1],s.pivot[2])
  for k, suffix in ipairs({"snap","ink"}) do
    local part = Image{fromFile="parts/"..i.."-"..suffix..".png"}
    sheets[k]:drawImage(part, Point(x+s.pad_left,y))
  end
end
doc.layers[1].name = layers[1]
doc.layers[1]:cel(1).image = sheets[1]
local outline = doc:newLayer()
outline.name = layers[2]
doc:newCel(outline,doc.frames[1],sheets[2],Point(0,0))
local polish = doc:newLayer()
polish.name = layers[3]
app.activeLayer = polish
doc:saveAs("sheet.aseprite")
doc:close()

-- Verify both layers independently so flattened edges cannot hide a change.
local check = assert(app.open("sheet.aseprite"))
assert(check.gridBounds == bounds and check.colorMode == ColorMode.RGB)
assert(#check.slices == #sprites and #check.layers == 3)
assert(#check.palettes[1] == #palette+1)
for i,c in ipairs(palette) do assert(check.palettes[1]:getColor(i).rgbaPixel == c) end
for i, name in ipairs(layers) do
  local l = check.layers[i]
  assert(l.name == name and l.isEditable and l.isVisible)
end
assert(check.layers[3]:cel(1) == nil)
local by_name = {}
for _,s in ipairs(check.slices) do by_name[s.name] = s end
for _,s in ipairs(sprites) do
  local sl = assert(by_name[s.id], s.id)
  local x,y,w,h = s.origin[1],s.origin[2],s.size[1],s.size[2]
  assert(sl.bounds == Rectangle(x,y,w,h) and (not evenWidth or w%2 == 0))
  assert(sl.pivot == Point(s.pivot[1],s.pivot[2]))
  assert((sl.pivot.x+x)%16 == 8 and (sl.pivot.y+y)%16 == 0)
end
local visible = Image(check.spec)
visible:drawSprite(check,1)
local expected = Image(sheets[1])
expected:drawImage(sheets[2],Point(0,0))
assert(visible:isEqual(expected))
for k, sheet in ipairs(sheets) do
  check.layers[1].isVisible = k == 1
  check.layers[2].isVisible = k == 2
  local rendered = Image(check.spec)
  rendered:drawSprite(check,1)
  assert(rendered:isEqual(sheet), "round trip changed "..layers[k])
end
check:close()
assert(visible:saveAs("sheet.png"))
local preview = Image(visible)
preview:clear(pc.rgba(223,231,196,255))
preview:drawImage(visible,Point(0,0))
preview:resize(visible.width*4, visible.height*4)
assert(preview:saveAs("preview.png"))
-- Aseprite can exit successfully on script failure. Write the receipt last.
local out = assert(io.open("slices.json","w"))
out:write(json.encode({size={visible.width,visible.height},grid=16,
                       colors=#palette,slices=sprites}))
out:close()

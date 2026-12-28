# Object lighting

The supported renderer is Godot Forward+. Pigment textures use `source_color`
when every channel carries colour. Packed textures decode only the pigment
channels. Lighting and accumulation use linear RGB. There is no
Compatibility transfer compensation or alternate renderer colour path.

## Shared world light

`world_lighting.gdshaderinc` defines `world_ambient_strength`,
`world_ambient_tint`, daylight elevation gain and shared sky fill. Terrain,
water, raised grass and object cards follow the same sun tint and energy.
Planar reflections contain already-lit colour and are composited once.

`ObjectSurfaceAtlas` independently packs native source art into albedo,
normals, material indices and directional ramps. Object-bound texels can differ
from the source PNG because the shader reconstructs their material response;
unbound terrain texels retain their original bytes. Tests must compare the
rendered material or the appropriate packed channel, rather than treating the
entire runtime albedo atlas as an unchanged source image.

## Daylight and weather

Press **L** on a geographic island to preview a season, local time and
weather. The native view and overview share `WorldClimateController.illumination`.
Solar elevation determines the direct light. Sky fill follows solar elevation,
latitude, moisture, season and hemisphere. `WorldWeather` adjusts this fill for
cloud, rain, fog and reflected snow light. The horizon warms just before
sunset, and the indirect blue light persists after the sun has set.

One directional light supplies both the sun and stylized moonlight. Its
azimuth changes between them while its direct energy is zero. The night
strength follows a 12-day cycle. This cycle is an artistic approximation.

## Village lamps and hearths

Light reaches a corner by two paths. The direct term uses clear lines of sight,
distance and the painted surface normal. `core/rendering/room_bounce.gd` also
connects floor cells for `TerrainKernel.room_bounce`. Four directional samples carry
some light forward, scatter some and absorb some at each step. Walls and
closed doors reflect light into the room. Open edges lose energy. A hole
in the ceiling lets 40% of each scattered contribution escape upward
while the direct beam still crosses the gap. The island and the map use
the same shelter flag as the rain ambience.
Lamps and hearths travel in separate colour bands. This is a bounded approximation of
diffuse light. Furniture blocks part of the direct beam. Six short samples
toward the flame test the relief already used for the furniture's daylight
shading. The two-cell border of the slope texture carries each piece's atlas
index in alpha, keeping shadows continuous across adjoining chunks.

Raised objects receive the indirect component according to their painted
normals. Upward faces see a brighter ceiling while vertical faces also
receive the dimmer, warmer return from the floor. The existing contact
field darkens the floor close to a fitting without a new shadow pass.

Chunk jobs solve the field in a 16-cell halo. Fourteen steps leave room for
wall faces and shared corners. Each floor cell has four corner values, and
each wall has four independent faces. The two bands use the spare end of
the ground texture in both compact and full chunks. Animating a flame or
changing the sky does not rerun this calculation. At map scale, the same
solver feeds the green channel of the roof mask only where lights are present.
Red retains the original shelter coverage.

Only working lamps, stoves, forges, ovens and lanterns emit light. The
exterior threshold picks up a thin line when direct light reaches a closed
door from inside. With the source removed the threshold goes dark. Outdoor
fixtures can tint wet paving and falling rain. Each flame and its pool of
light share a phase derived from the source cell. Flicker adjusts intensity
after quantization on the native 16×16 grid. The shape of the pool and the
indirect light stay steady. Only raised wicks and embers glow. Exposed
floor between pieces of a fixture receives ordinary room lighting.

## Windows and interior daylight

A small, intact rectangular room can have one two-pane window on each
outside wall away from the doorway. The worker checks the actual roof,
floor and perimeter before placing a window. It prefers a clear inside
sill and excludes shared walls. A window is a detail in the wall paint.
It leaves collision, saved tiles and the door layout unchanged.

The full ground texture has space for one more RGBA texel per cell in its
coarse strip. The channels face north, west, east and south. Zero means
closed and 255 marks the wall opening. Each other byte encodes distance to
the wall and signed offset to the opening. The 13-cell interior limit
keeps the room and its outside neighbours in the 16-cell halo.

The interior receives both diffuse sky light and a moving sunbeam. Each
floor or furniture pixel sees a share of the sky through the openings. The
projected pane area falls off with distance. A window facing away from the
sun still lights the boards beneath it. The light shares the colour and
strength of the outdoor sky and fades to a trace of cool light at night.

In daylight each sun-facing pane also contributes a broader patch of
reflected light. Projecting from the middle of the pane puts it near
the sunbeam. The projection stops four cells inside, as a low beam
would reach furniture or a wall. The angle of each window sets its
share of the fill. This approximation uses the existing opening bytes
and tapers off at dusk. Lamps and the moon keep their own falloff.

For direct light the shader traces from that same pixel toward the sun
or moon. The sill, lintel and centre bar shape the beam. Distance softens
it and furniture absorbs it. At night the pane facing the moon catches
a cool glint. Both the pane and its patch of light follow the outdoor
light's colour and strength, including lunar phase and cloud cover. Rain
and snow further dim the pair. Lamps also warm the glass from inside.
This approximation covers the native island view.

The first two rows outside a warm window can receive light. Each eligible
yard cell stores the direction, depth and lateral offset to one window in R
with its high bit set. G carries the strength of reflected light at the
inside face. These channels are free outside. B and A still describe door
thresholds and outdoor fixtures. The two panes light a small patch of ground
with a short shadow from the centre bar. An intervening wall or floor stops
the spill. The footprint stays on the 16-pixel grid as the flame flickers.
In rain, a window facing the camera can also reflect both panes in the
wet earth. The marks borrow the same interior light and ripple offset as
the glass and puddle. Sheltered cells stay dry. An unlit room contributes
no warm glints.

## Trees and foliage props

Each conifer uses one losslessly imported drawing. Its painted leaf clusters
supply the self-shading at every sun angle. The shader splits paint into a skylit
base and a direct daylight contribution. Sun energy, tint and external visibility
modulate those terms in linear light. The meadow, canopy and cast-shadow swatches
are defined in `daylight_palette.gdshaderinc`.

Fitted crown and trunk volumes cast moving shadows. Neighbouring roots contribute
external shade through the receiver field. Changing direction can refresh that
field while every instance continues sampling the same art texture.

## Verification

`settlement_test` checks source removal, closed doors, arches and the point
where four chunks meet. `settlement_render_test` checks the wick against
the surrounding boards, a dark exterior, a lit corner and a stool casting a
shadow across a chunk boundary. It also compares sun from opposite sides,
sky fill in sun and rain, lit and unlit windows, moonlight on opposite
panes and floorboards, and light across a chunk boundary over the flame cycle. `overview_architecture_test` checks
both map densities. `sky_menu_test` exercises travel into a local village,
cancellation, restoring the camera and protecting the session from edits.
`seasonal_lighting_test` and `seasonal_lighting_render_test` check solar
continuity, both hemispheres and lighting across the world seam.

`tree_asset_test` checks all registered shapes, exact native registration,
closed casters and absence of unreferenced mesh batches.
`tree_paint_render_test` renders opposite sun directions and compares isolated
canopies, external shadows and ambient-only lighting.
`lightloom_game_test`, receiver-cache tests, weather tests and overview tests
exercise real production rendering, dynamic light and unchanged source artwork.
See [foliage](FOLIAGE_RENDERING.md), [shadows](OBJECT_SHADOWS.md) and
[validation](../tests/README.md).

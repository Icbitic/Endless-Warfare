# Atmosphere and clouds

The game uses Forward+ with linear tonemapping. At native resolution the
foliage viewport uses 2× multisampling for moving silhouettes. It keeps that
setting across the full native zoom range so a zoom step cannot change the
coverage of a stationary shadow. Coarser views and planar reflections use one
sample. Screen-space and temporal antialiasing stay off.
Compatibility rendering and its colour-conversion branches are unsupported.

`CloudLayer` streams seeded, joined cloud volumes into a low-resolution mask.
The four cached meshes use one welded envelope per cloud and a continuous
contour warp. A shared GPU pose moves each complete cloud coherently.
The projected footprint follows the sun's azimuth. Near the horizon, the
projection approaches a limit of five times cloud height. That smooth limit
avoids a sudden sweep as the sun rises. The ground receives less direct light
at grazing incidence, so a cloud intercepts less of it. The actual sun vector
still drives surface light, tree shadows and daylight through windows.

The native compositor dims sunlit ground and tree shadows together,
preserving each shadow silhouette. A cutaway roof screens most of the
cloud shade indoors. The compositor samples the same shelter texture as
rain and snow, using coordinates relative to the view. The texture changes
only when chunks enter, leave or change.

Volumetric lighting remains deferred and defaults off. `PixelAtmosphere`
allocates its optional FogVolume/material lazily when explicitly enabled.
Its resources are absent during ordinary clear/cloudy/rain/fog weather.
The optional test path uses real geometry shadows and disables temporal
reprojection. Reflections have their own fog-free environment.

The weather presets use native rain, impact pixels, clouds and
stepped pixel haze. See [weather](WEATHER.md). Weather and cloud changes retain
live sun tint/energy and do not rebuild terrain or tree meshes.

`atmosphere_render_test` verifies the optional scattering path, cloud shadows,
fixed-clock repeatability and exact toggle-off restoration.
`weather_render_test` verifies the current presets with volumetrics disabled.
Run graphical checks through `tools/validate.py --visual-only`.

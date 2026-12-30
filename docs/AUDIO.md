# Island audio

Press **M** to change Music, Ambience and Effects or mute the game.
The mixer shows the current title or “Between songs” during a quiet interval.
The game remembers these settings in `user://sound.cfg`. Losing focus
fades the mix and pauses the score. Closing a world stops its voices.
All files ship with the client and play offline.

## What to listen for

- Follow a path from the sea to an inland pond. Breakers recede at sea
  and give way to a gentle lap at the pond. Ice quiets the two independently.
  Walk across the shore or past a fire with headphones. Each sound follows
  its own side of the screen. Music, wind and rain keep their original width.
- Walk along a pond past a spring. Listen for the higher trickle just below
  the source rock and the lower lap of open water on the other side. It
  fades over seven cells and stops as ice covers the current.
- A windy meadow changes to leaves under the trees. Both quieten in rain
  and as snow builds up. Roofs move the rain overhead. A fire is local to
  its oven or stove. The same fire sounds softer beyond a closed door and
  quieter still through a wall. Cold stoves and open rafters stay silent.
- In rain, walk past a tent. Drops on the canvas follow the fly over
  six cells, fading through walls. A palm shelter has no canvas and
  an unlit fire ring stays quiet.
- In a paved court, listen for rain on stone. Wet woodland carries
  droplets falling from the canopy. They also return in a spring thaw.
  At the edge of a roof, runoff uses the same recording as leaf drips.
  Where both overlap the stronger source wins. The ground beside the
  eaves catches rain while the covered floor stays dry.
- Three short checks upwind distinguish an exposed lane from the lee of
  a wall. Gaps admit wind. A roofless enclosure can shelter flags,
  laundry and awnings without producing overhead rain.
- At a mill wheel or sluice, water runs only where a loaded water cell
  touches the intake. A dry ditch or a frozen channel falls silent.
- Follow the sound of bubbling water towards a vent or mudpot. An adit
  carries a low cavern wash. A broken beacon, mill or shelter can creak
  and a sun shrine has a distant chime. Beside a pier, the wind brings
  out a quieter creak in the planks above the water. A longer deck moves
  the sound towards its centre without multiplying its volume. Like the
  hearth, these sources pan with the listener.
- Zoom out to hear the air over the world map. Panning through unexplored
  ground never requests terrain or treats a missing island as open water.
- Place an object on a claimed island. A quiet wooden knock confirms the
  accepted command. A rejected change stays silent.

Exposed cranes creak quietly. Bells in a yard carry less than the shrine
chime. Dye rails use the same wind recording as hanging laundry. Shelter,
distance and wind strength affect these sounds. Warm, dry beds rustle
more than damp or frozen ones. Potted kitchen herbs only count as a crop
when planted on tilled soil, so a tent beside herbs keeps its camp music.

The listener uses the current camera cell. `island_listener.gd` reads loaded
cells within a 12-cell radius when the location or world revision changes.
`island_sound.gd` refreshes the gains about six times per second and fades
voices on each frame. Each layer has a single player shared by all sources.
The surf, pond, spring, canvas and hearth buses follow the weighted centre of their audible
sources. A wall muffles its fire before that centre is calculated.
Both the music and ambience use a client-only random stream.

## Original instrumental score

| Title | Length | First choice |
| --- | --- | --- |
| Fernlight | 1m 36s | Inland daylight |
| Tidepath | 1m 40s | A beach with audible surf |
| Where the Pines End | 1m 43s | Low sun in fair weather |
| Windowglow | 1m 48s | Night |
| Blue Eaves | 2m 08s | Daytime rain or drizzle |
| First Frost | 1m 52s | Snowfall or deep cover |
| Folded Maps | 1m 44s | A field camp in daylight |
| Open Shutters | 2m 02s | A furnished village in daylight |
| Clover in the Courtyard | 1m 36s | Abandoned rooms, arches and old stonework in daylight |
| Lines of Latitude | 1m 50s | Wide world map |
| Orchard Steps | 1m 32s | Orchards, mill wheels and sluices |
| Sounding Stone | 1m 28s | Stone and geothermal landmarks |

Twelve more pieces belong to particular regions. The nearest building
within ten cells sets the local theme if it has a regional finish.
At a port that finish can come from a neighbouring coast. Elsewhere the
listener uses the nearest loaded land within twelve cells. Each chunk
already carries the regional ID, so the client can select a track offline.
See [the 128 building traditions](../crates/terrain/data/traditions.json)
for the exact associations. The score is original music for a fictional world.

| Regional theme | Length | Music key |
| --- | --- | --- |
| Painted Rushes | 1m 34s | rushes |
| Rain on Cypress | 1m 32s | cypress |
| Above the Terraces | 1m 34s | highland |
| Indigo Afternoon | 1m 38s | indigo |
| Market at Dusk | 1m 29s | lotus |
| When the Lagoon Rests | 1m 41s | lagoon |
| Under the Felt Sky | 1m 37s | steppe |
| Awnings in the Sun | 1m 45s | routes |
| Windows on the Lane | 1m 36s | strings |
| Bracken Under Snow | 1m 32s | bracken |
| Seeds in the Shade | 1m 18s | forest |
| Road to the Orchard | 1m 44s | valley |

During fair daylight a new region can introduce its theme before the
usual camp, village, beach or meadow music. It plays at most once per
cycle of the twelve general tracks. Other regional themes only enter
the set when you reach their islands.

At full map scale, guitar and piano play over distant wind. Zooming out
never cuts a piece short. The map theme gets first choice when the next
song starts. On an island, snow takes priority, followed by night and rain.
In fair weather below 20° of solar elevation, the music follows the low
sun. Higher in the sky, a door, lit stove or lamp within ten cells can
bring in the village piece. The nearest empty jamb, cold stove, rubble or
old stone arch can instead bring in Clover in the Courtyard. Storage and
tables survive abandonment, so those alone leave the coast or forest audible.
A field tent marks a camp even next to a pilgrim's stone. Where there
is no tent, a thatch shelter with a fire ring nearby marks a desert stop.
The listener uses the same loaded cells as the camera. Travel does not
change the simulation or save a visit flag.

The music was made for this game with Sound. Each song ends naturally or
with a short fade. Weather, travel and sunset influence the next selection
without interrupting the current piece. If the local song has already played,
the game draws from the remaining general songs. A second draw helps
save location, weather and time themes for their own settings. In daylight it saves Windowglow whenever
another song remains.

Each song plays once per set. Between pieces the island plays on its own
for 48–96 seconds. With Ambience turned off the gap takes 12–24 seconds.
Muting the game or switching windows pauses the countdown.

## Recording credits

All sound effects come from field and studio recordings released under
[CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/). Each link
below points to the individual recording and its license. The shipped
effects use selected passages, frequency balance and level adjustments.
The ambient loops use overlapping ends. Interface taps use short pitched
excerpts with a close attack and a quiet tail.

| Game sounds | Recording | Recordist |
| --- | --- | --- |
| Wind | [Wind from inside #1](https://bigsoundbank.com/wind-from-inside-1-s1714.html) | Joseph Sardin |
| Forest | [Wind in a Tree](https://bigsoundbank.com/wind-in-a-tree-s0659.html) | Joseph Sardin |
| Meadow | [Wind in Tall Grass](https://bigsoundbank.com/wind-in-tall-grass-s0908.html) | Joseph Sardin |
| Beach | [Small Waves, Froth and Beach](https://bigsoundbank.com/small-waves-froth-and-beach-s1447.html) | Joseph Sardin |
| Pond | [Snowmelt flowing into lake at Okanagan Mountain Provincial Park](https://commons.wikimedia.org/wiki/File:Snowmelt_flowing_into_lake_at_Okanagan_Mountain_Provincial_Park.flac) | Extemporalist |
| Rock springs and travertine | [Swale flowing into a stream](https://commons.wikimedia.org/wiki/File:Swale.ogg) | Ksd5 |
| Rain outside | [Light Rain Distant Thunder July 5th 2016](https://commons.wikimedia.org/wiki/File:Light_Rain_Distant_Thunder_July_5th_2016.wav) | kvgarlic |
| Rain on canvas | [Rain on tent](https://freesound.org/people/Breviceps/sounds/484723/) | Breviceps |
| Water at an intake | [Mini waterfall](https://bigsoundbank.com/mini-waterfall-s0996.html) | Joseph Sardin |
| Wet paving | [Rain on concrete](https://bigsoundbank.com/rain-on-concrete-s1289.html) | Joseph Sardin |
| Canopy drips | [Rain on Puddle](https://bigsoundbank.com/rain-on-puddle-s1290.html) | Joseph Sardin |
| Cloth in a breeze | [Flag in the wind #1](https://bigsoundbank.com/flag-in-the-wind-1-s1632.html) | Joseph Sardin |
| Rain on a roof | [Summer Rain on Terrace](https://bigsoundbank.com/summer-rain-on-terrace-s1019.html) | Joseph Sardin |
| Stoves and ovens | [Fireplace #2](https://bigsoundbank.com/fireplace-2-s0031.html) and [Fire Crackle](https://commons.wikimedia.org/wiki/File:Fire_Crackle.wav) | Joseph Sardin and Dma62 |
| Geothermal water | [Boiling water](https://bigsoundbank.com/boiling-water-s0149.html) and [Small Broth in a Pot](https://bigsoundbank.com/small-broth-in-a-pot-s0492.html) | Joseph Sardin |
| Mine openings | [Cave #1](https://bigsoundbank.com/cave-1-s2135.html) | Joseph Sardin |
| Wind in damaged timber | [Creaking of wicker](https://bigsoundbank.com/creaking-of-wicker-s0865.html) | Joseph Sardin |
| Shrine | [1 pendulum chime](https://bigsoundbank.com/1-pendulum-chime-s3360.html) | Axeline T |
| Choose and close | [Gavel, 3 Blows](https://bigsoundbank.com/gavel-3-blows-s1590.html) | Joseph Sardin |
| Slider tick and placement | [Plant a wooden picket](https://bigsoundbank.com/plant-a-wooden-picket-s1389.html) | Joseph Sardin |

## Testing

Run `godot --headless --script res://tests/island_sound_test.gd` after
importing assets. This exercises separate shore and ice responses,
roof shelter, all eight field camps, cold and hot stoves, track choice and continuity, effect
acknowledgements, focus controls and the independent preferences file.

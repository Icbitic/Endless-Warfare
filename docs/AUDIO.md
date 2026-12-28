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
- Zoom out to hear the air over the world map. Panning through unexplored
  ground never requests terrain or treats a missing island as open water.
- Place an object on a claimed island. A quiet wooden knock confirms the
  accepted command. A rejected change stays silent.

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
The listener reads the same loaded cells as the camera. No visit flag or
extra island data is needed.

The music was made for this game with Sound. Each song ends naturally or
with a short fade. Weather, travel and sunset influence the next selection
without interrupting the current piece. If the local song has already played,
the game draws from the remaining songs. If it picks Folded Maps, Clover in the
Courtyard, First Frost, Where the Pines End, Windowglow or Lines of Latitude, it draws
once more. This leaves those pieces available more often for camps, old ruins,
snow, low sun, night and map travel. In daylight it saves Windowglow whenever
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
| Rain on a roof | [Summer Rain on Terrace](https://bigsoundbank.com/summer-rain-on-terrace-s1019.html) | Joseph Sardin |
| Stoves and ovens | [Fireplace #2](https://bigsoundbank.com/fireplace-2-s0031.html) and [Fire Crackle](https://commons.wikimedia.org/wiki/File:Fire_Crackle.wav) | Joseph Sardin and Dma62 |
| Choose and close | [Gavel, 3 Blows](https://bigsoundbank.com/gavel-3-blows-s1590.html) | Joseph Sardin |
| Slider tick and placement | [Plant a wooden picket](https://bigsoundbank.com/plant-a-wooden-picket-s1389.html) | Joseph Sardin |

## Testing

Run `godot --headless --script res://tests/island_sound_test.gd` after
importing assets. This exercises separate shore and ice responses,
roof shelter, all eight field camps, cold and hot stoves, track choice and continuity, effect
acknowledgements, focus controls and the independent preferences file.

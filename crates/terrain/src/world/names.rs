//! Names for the chart. A pilot's vocabulary reflects both the shape of
//! a chain and the work done there. Distant names use just the archipelago
//! plan. Local names travel with the surveyed signs.
use crate::{
    archipelago::{Layout, distance_squared, wrap},
    random::Rng,
    region::{CIRCUMFERENCE, HALF_HEIGHT, Island, Parameters, Region},
    sites::{Sign, Site},
};
use glam::{IVec2, ivec2};
use std::collections::{HashMap, HashSet};

const LOCAL: [&str; 16] = [
    "Silk Yunzhou Porcelain Lantern Kingfisher Inkstone Lotus Jade Reed Mulberry Oar Lacquer",
    "Seiran Maple Camellia Sakura Heron Cedar Hinode Amber Pine Mist Indigo Moon",
    "Saffron Kora Snowbell Juniper Slate Cloud Spindle Saddle Copper Salt Namri Tea",
    "Jasmine Varuna Malura Pepper Spice Marigold Ochre Teak Pearl Tamarind Banyan Chandri",
    "Mekai Tamlan Silkwood Plum Fern Maiya Orchid Dragonfly Cane Crane Lotus Rain",
    "Nutmeg Clove Sago Seraya Rattan Copal Coral Shell Mangrove Spice Nectar Bamboo",
    "Breadfruit Canoe Starlight Lagoon Coconut Tapa Moonrise Aruana Coral Motu Palm Pearl",
    "Orkhai Bluegrass Kulan Steppe Azure Flint Reed Wool Poppy Millet Hawk Wheat",
    "Glass Bronze Rosewater Cypress Fig Walnut Turquoise Copper Lapis Marjan Salt Mosaic",
    "Laurel Olive Marona Vine Cypress Saffron Vesper Levan Almond Clay Pumice Citron",
    "Bramble Heath Dunmore Bluebell Thistle Flax Rye Caerwen Chestnut Bracken Beech Chalk",
    "Pine Birch Heather Lindar Oar Spruce Fir Runa Fjell Amber Skeld Rowan",
    "Amara Henna Dune Copper Brass Millet Sahara Ochre Cotton Hibiscus Indigo Reed",
    "Ebony Sandalwood Cinnamon Clove Kisiwa Coral Papyrus Salt Coffee Acacia Baobab Pepper",
    "Cedar Chestnut Flint Willow Agate Juniper Redwood Mesquite Maple Turquoise Birch Alder",
    "Cacao Silver Lapis Pacari Currant Loom Copper Opal Coffee Cotton Maize Indigo",
];
const ICE: &str = "Rime Northlight Alabaster Winter Glimmer Hoarfrost Cloudbreak Snowdrop Starfall Moonstone Drift Shiver Pale Shale Mirage Ghost Flurry Frost Quartz Pewter Greywater Gale Hail Nightfall Pack Bluedrift Glass Windless Stormlight Whitecap Sunless Coldwater Meltwater Iceblink Midnight Eider Darkwater Dusk Lantern Ashen Aurora";
const SEA: &str = "Windward Sunward Amber Maelstrom Foam Current Thunder Lightning Compass Leadline Chalk Horizon Moon Mist Westwind Eastwind Rain Tide Starboard Sable Dawn Squall Breaker Tempest Star Silver Gale Oyster Jet Cinder Glass Opal Gannet Gull Lantern Eclipse Sundial Shadow Copper Ripple Bell Evening Sail Anchor Swift Heron";

fn vocabulary(p: &Parameters) -> &'static str {
    if p.tradition != 0 {
        LOCAL[(p.tradition as usize - 1) / 8]
    } else if p.center.y.abs() >= HALF_HEIGHT * 2 / 3 {
        ICE
    } else {
        SEA
    }
}

fn form(p: &Parameters) -> &'static str {
    match p.composition {
        0 | 6 => "Crown Ring Crescent Wreath",
        1 => "Gates Narrows Channel Strait",
        2 | 4 => "Hook Arc Bend Spur",
        3 | 7 => "Inlets Fork Narrows Waters",
        5 => "Steps Ledges Ridge Banks",
        8 => "Outliers Watch Isles",
        _ => "Group Isles",
    }
}

fn choose<'a>(rng: &mut Rng, words: &'a str) -> &'a str {
    let mut entries = words.split_ascii_whitespace();
    entries
        .nth(rng.int(0, entries.clone().count() as i32 - 1) as usize)
        .unwrap()
}

// Draw without replacement in the archipelago's fixed island order. Use
// the cheap capacity check, so visiting a port never surveys its neighbours.
fn local_root(region: &Region, island: &Island) -> &'static str {
    let rank = region
        .islands
        .iter()
        .take_while(|i| i.code < island.code)
        .filter(|i| crate::sites::may_have_sites(i, true))
        .count();
    let mut rng = Rng::region(region.seed.into(), region.key, "port-names");
    let words = match island.traditions[0] {
        0 => SEA, // a settlement retained from an earlier generation
        n => LOCAL[(n as usize - 1) / 8],
    };
    // Reserve a space and five letters for the short form of every sign.
    let short = |s: &'static str| s.split_ascii_whitespace().filter(|w| w.len() <= 10);
    let mut roots: Vec<_> = short(words).collect();
    for _ in 0..rank {
        roots.swap_remove(rng.int(0, roots.len() as i32 - 1) as usize);
        if roots.is_empty() {
            roots.extend(short(SEA).filter(|w| words == SEA || !short(words).any(|s| s == *w)));
        }
    }
    roots[rng.int(0, roots.len() as i32 - 1) as usize]
}

pub(super) fn settlement(region: &Region, island: &Island, site: &Site) -> [u8; 16] {
    let mut rng = Rng::region(island.seed.into(), site.origin, "place-name");
    let forms = match site.sign() {
        Sign::Wharf => "Wharf Quay Port Landing Haven",
        Sign::Farm => "Fields Green Grange Orchard Croft",
        Sign::Mill => "Mill Mills Wheel",
        Sign::Market => "Market Square Cross Fair",
        Sign::Kiln => "Kilns Pottery Yard",
        Sign::Fort => "Watch Hold Guard Fort",
        Sign::Sanctuary => "Sanctum Court Shrine",
        Sign::Beacon => "Beacon Watch",
        // A more specific ink drawing leaves established place names intact.
        _ if site.kind == "ruin" => "Ruins Stones Oldgate",
        _ if site.landing.is_some() => "Haven Pier Port Roads",
        _ if site.kind == "outpost" => "Station Post House",
        _ => match site.name {
            "wheelwright" | "guild_yard" | "timber_post" => "Works Yard Row",
            "well_close" | "wash_green" => "Well Green Court",
            _ => "Lane Green End Close Court Cross Row Gate",
        },
    };
    let mut title = [0; 16];
    let root = local_root(region, island);
    let mut fits = forms
        .split_ascii_whitespace()
        .filter(|s| root.len() + s.len() < title.len());
    let form = fits
        .nth(rng.int(0, fits.clone().count() as i32 - 1) as usize)
        .unwrap();
    let name = format!("{root} {form}");
    title[..name.len()].copy_from_slice(name.as_bytes());
    title
}

#[derive(Default)]
struct Names {
    titles: HashSet<String>,
    roots: HashMap<&'static str, Vec<IVec2>>,
}

impl Names {
    fn title(&mut self, p: &Parameters, head: bool) -> String {
        let mut rng = Rng::region(p.seed, p.key, "chart-names");
        let mut words = vocabulary(p);
        for attempt in 0..64 {
            if attempt == 16 {
                words = SEA;
            }
            let root = choose(&mut rng, words);
            // Spend different roots on the far chart before reusing one
            // for a small passage within a group.
            if attempt < 16
                && self.roots.get(root).is_some_and(|places| {
                    attempt < 6
                        || places
                            .iter()
                            .any(|&q| distance_squared(p.center, q) < 46000_i64.pow(2))
                })
            {
                continue;
            }
            let noun = match rng.int(0, 9) {
                0..=5 if head => "Chain Passage Islands Isles Reach Sound Sea",
                0..=5 => form(p),
                _ => "Sound Isles Roads Reach Bank Passage Shoals Channel Shelf Waters",
            };
            let label = format!("{root} {}", choose(&mut rng, noun));
            if label.len() <= 20 && self.titles.insert(label.clone()) {
                self.roots.entry(root).or_default().push(p.center);
                return label;
            }
        }
        format!("Isles {} {}", p.key.x, p.key.y)
    }
}

struct Place<'a> {
    plan: &'a Parameters,
    anchor: IVec2,
    head: bool,
    clearance: i32,
}

// Distance in longitude units on the cylindrical chart. One north/south
// cell spans twice the angle of one east/west cell. Always use the short
// arc, so a pair across the seam has the same priority as any other pair.
fn distance(a: IVec2, b: IVec2) -> i32 {
    wrap(a.x - b.x).abs().max(2 * (a.y - b.y).abs())
}

pub(super) fn page(layout: &Layout) -> Vec<u8> {
    let mut plans: Vec<_> = layout.fields().collect();
    plans.sort_unstable_by_key(|p| (-p.reach, p.key.y, p.key.x));
    let mut provinces = HashMap::new();
    for p in &plans {
        *provinces.entry(p.province).or_insert(0) += 1;
    }
    let mut places: Vec<_> = plans
        .into_iter()
        .map(|plan| {
            // Typeset near the equator-facing rim of each shelf so
            // names fit between the polar rules even at world scale.
            let reach = plan.reach * 9 / 10;
            let dy = if plan.center.y <= 0 { reach } else { -reach };
            Place {
                plan,
                anchor: ivec2(wrap(plan.center.x), plan.center.y + dy),
                head: provinces.remove(&plan.province).unwrap_or(0) > 1,
                clearance: CIRCUMFERENCE,
            }
        })
        .collect();

    // Farthest-first sampling makes a nested index. Each prefix is a
    // spaced subset of the next scale, independent of the camera rectangle.
    let mut data = Vec::with_capacity(places.len() * 36);
    let mut used = Names::default();
    for i in 0..places.len() {
        let next = i + places[i..]
            .iter()
            .enumerate()
            .max_by_key(|(_, p)| (p.clearance, p.head, p.plan.reach))
            .unwrap()
            .0;
        places.swap(i, next);
        let p = &places[i];
        let anchor = p.anchor;
        let name = used.title(p.plan, p.head);
        // Keep the real centre as well as the label offset. A client can
        // locate a named group independently of its type size or scale.
        for n in [
            anchor.x,
            p.plan.center.y,
            p.clearance,
            anchor.y - p.plan.center.y,
        ] {
            data.extend(n.to_le_bytes());
        }
        data.extend(name.as_bytes());
        data.resize(data.len() + 20 - name.len(), 0);
        for other in &mut places[i + 1..] {
            other.clearance = other.clearance.min(distance(anchor, other.anchor));
        }
    }
    data
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_scale_is_a_spaced_prefix_across_the_dateline() {
        let half = CIRCUMFERENCE / 2;
        assert_eq!(distance(ivec2(half - 1, 0), ivec2(-half, 0)), 1);
        for seed in [12345, 18] {
            let layout = Layout::new(seed, &HashSet::new());
            let bytes = page(&layout);
            assert_eq!(bytes, page(&Layout::new(seed, &HashSet::new())));
            let mut centers: HashSet<_> = layout.fields().map(|p| p.center).collect();
            let mut labels = HashSet::new();
            let mut anchors = Vec::new();
            let mut previous = CIRCUMFERENCE;
            assert_eq!(bytes.len(), centers.len() * 36);
            for record in bytes.chunks_exact(36) {
                let word = |i: usize| i32::from_le_bytes(record[i..i + 4].try_into().unwrap());
                let center = ivec2(word(0), word(4));
                assert!(centers.remove(&center));
                let point = center + IVec2::Y * word(12);
                let gap = word(8);
                assert!(point.y.abs() < HALF_HEIGHT && gap > 0 && gap <= previous);
                assert!(anchors.iter().all(|&a| distance(a, point) >= gap));
                previous = gap;
                anchors.push(point);
                let title = std::str::from_utf8(&record[16..])
                    .unwrap()
                    .trim_end_matches('\0');
                assert!(!title.is_empty() && title.is_ascii() && labels.insert(title));
            }
            assert!(centers.is_empty());
        }
    }
}

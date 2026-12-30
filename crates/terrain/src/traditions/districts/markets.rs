//! The market street links the original three approaches. A regional
//! shopfront faces a work yard picked from the island's local trades.
use super::*;

type Row = &'static [u8; 21];

#[rustfmt::skip]
fn shops(plan: Plan) -> &'static [Row; 9] {
    use Plan::*;
    match plan {
        Court | Cloister => &[
            b"  ####+####+####     ",
            b"  #L__12______K#     ",
            b"  #_____[]_____+  U  ",
            b"  +_H_______C__#     ",
            b"  ######D#######     ",
            b"  %~~q~===~~j~~%  &  ",
            b"R %~====:====~~%     ",
            b"  %~==......===%     ",
            b"  %%~..~....~~%%     ",
        ],
        Arcade | Exchange => &[
            b"                     ",
            b"##+#####+#######+##  ",
            b"#B__C#W______H#78_#  ",
            b"+____#o_12____#___+  ",
            b"#C___#____[]__#K__#  ",
            b"##D######D######D##  ",
            b"==:======:======:==  ",
            b"==.====.....====.==  ",
            b"~~.~b~~.....~U~~.~~  ",
        ],
        Lane | Row => &[
            b" ####+###~q~~~U      ",
            b" #L___C_#~~~         ",
            b" +___12_#~.w###+#### ",
            b" #B_____+~.~#H__[]_# ",
            b" #_[]___#~.~+______+ ",
            b" ##D#####~.~#_K____# ",
            b" ~~.~~q~~~.~####D### ",
            b" ~~....~~~..~m~=:=~~ ",
            b" ~~~~~.~~~~.~~~...~~ ",
        ],
        Hearth | Longhouse => &[
            b"                     ",
            b" ####+####+###  ---| ",
            b" #SC__12____L#  ~~~| ",
            b" #___________#  ~T~| ",
            b" +__34___()__+  ~~~| ",
            b" #___________#  ~~~| ",
            b" #H___B____K_#  ~e~| ",
            b" ###D#########  ~~~| ",
            b" ~~=:=~q~~~b~~  ~~-- ",
        ],
        Garden | Veranda | Green => &[
            b"         ##+#######+#",
            b" -----|  #L___C___<>#",
            b" ~~~~~|  +__12______+",
            b" ~r~r~|  #o______W__#",
            b" ~~~~~|  ###D########",
            b" ~r~r~|  ===:=======%",
            b" ~~~~~|  ==...=m=~q~%",
            b" ~~~m~~  ~~...~~~~~~%",
            b" ----~~  ~~...~~j~~%%",
        ],
        Workshop | Wing => &[
            b"                     ",
            b" ##+#####+#          ",
            b" #A_____K_# %%%=^*%% ",
            b" #____56__+ %=?;=^=% ",
            b" +_[]_____# ^=O====% ",
            b" #_____H__# %^^==?^% ",
            b" ####D##### %==;=^^~ ",
            b" ~~~=:=~b~~ ~e~~.~P~ ",
            b" ~~~...~~~~ ~~~~.~~~ ",
        ],
        Ring | Plaza => &[
            b"                     ",
            b" ####+##%%%%%##+#### ",
            b" #K___C#===j=#12__W# ",
            b" +_____#=====#____o+ ",
            b" #_[]__#==:==#_C___# ",
            b" ###D###.....###D### ",
            b" %==:===========:==% ",
            b" %==.....=.....====% ",
            b" %%%%~..~....~~%%%%% ",
        ],
        Terrace => &[
            b"  %%%==^^%%%         ",
            b"  %=?===^*%~         ",
            b"  %=O;===^^%         ",
            b"  ^^^=?=;==% ###+### ",
            b"  ~~^==O^^=% #K___H# ",
            b"  ~%%;^===^% +__W__# ",
            b"  ~~===:===~ #C____+ ",
            b"  ~~...~~v~~ ##D#### ",
            b"  ~~.~~~~~~~ ~=:=~m~ ",
        ],
    }
}

#[rustfmt::skip]
fn stalls(trade: &str) -> &'static [Row; 11] {
    match trade {
        "exchange_square" | "caravan_court" | "guild_yard" => &[
            b"     ~~.....~~       ",
            b"  ~~~===...===~~~    ",
            b"  ~&~==....=s=~~U~   ",
            b"  ~~~==.===..=~~~~   ",
            b"  ~~~~,.~~~..~~~~~   ",
            b"   ~c~,,~b~..~~$~~   ",
            b"   ~~~,.....,~~~~~   ",
            b"   ~~~~~~~,,,~~~~~   ",
            b"    ~w~~~~,~~~~~~    ",
            b"     ~~~~~,~~R~      ",
            b"          ,          ",
        ],
        "indigo_yard" | "lantern_row" => &[
            b"         ..~         ",
            b"     ~~~~..~~   |    ",
            b"   i~~~~~.~~~x~~|    ",
            b"  ~~~~~~~.~~~~~~|    ",
            b"  ~~x~~~~..~~~~~|    ",
            b"  ~~~~~~~..~g~~~|    ",
            b"  ~n~~...,.~~~~--    ",
            b"  ~~~~.~~,.~~~       ",
            b"   ~f~.~b,.,~~U      ",
            b"   ~~~.~~,.,~~       ",
            b"          ,          ",
        ],
        "timber_wharf" | "timber_post" | "wheelwright" => &[
            b"    ,,               ",
            b"    ,,~~~~   ~~~--   ",
            b"    ,,,,~~~~~T~~~|   ",
            b"    ~~~,~~~~~~~~~|   ",
            b"   ~P~~,,,,,~~/~~|   ",
            b"  |~~~~~~~,,~~~~~|   ",
            b"  |~~T~~e~,,~~~~~|   ",
            b"  |~~~~~~~,,~~t~~|   ",
            b"  ---~~~~~,,~  ---   ",
            b"       ~~~,~         ",
            b"          ,          ",
        ],
        "potters_gate" | "potters_close" | "kiln_terraces" => &[
            b"         ,           ",
            b"   %~~~~~,~~~~~      ",
            b"   %~~k~~,~~~j~~     ",
            b"  ~~^~~~~,,~~~~~~    ",
            b"   ~%~j~~,,~~U~~     ",
            b"   ~%~~~,,,~~~~~%    ",
            b"    %%%~,.~~~~k~%    ",
            b"   ~~~~~..~~c~~~%    ",
            b"   ~~b~...~~~~%%%    ",
            b"   ~~~~....          ",
            b"          .          ",
        ],
        "netmakers_cove" | "smokehouse_bay" | "sail_loft" => &[
            b"    ~~~...~~~~       ",
            b"  ~N~~~...~~N~~~|    ",
            b"  ~~~~~~,~~~~~~~|    ",
            b"    e~~~,~~~~n~~|    ",
            b"  ~~~~~~,,,,~~~~|    ",
            b"  ~r~~b~~~~,~~~~|    ",
            b"  ~~~~~~~~~,~~~~~    ",
            b"    -----~~,~~$~~    ",
            b"        ~..,~~~~~    ",
            b"         ..~         ",
            b"          ,          ",
        ],
        "orchard_row" | "fruit_press" | "market_garden" | "palm_market" => &[
            b"      .~~~~~~.       ",
            b"  ~~~~..~~~~~.~~     ",
            b"  ~w~~.......=~~&~   ",
            b"  ~~~~~~...=m=~~~~   ",
            b"    .~~~..===~~~~~   ",
            b"  ~~.....~~~~p~~~    ",
            b"  ~h~~~~.~~~~~~~%    ",
            b"  ~~~~j~..~~w~~~%    ",
            b"   ~~~~~~..~~~~%%    ",
            b"     ---~~.          ",
            b"          .          ",
        ],
        "harvest_croft" | "mill_court" | "bakehouse" | "bread_market" | "winter_fold" => &[
            b"        .            ",
            b"   ~~  ~.~~~~~       ",
            b"  ~h~~ ~...~~u~~     ",
            b"  ~~~~~~~..~~~~~     ",
            b"  ~~M~M~~~.~~b~~     ",
            b"  ~~~~~~~~...~~~|    ",
            b"  ~~M~M~~.,~..~~|    ",
            b"  ~~~~~~~.,~~~~~|    ",
            b"   ----~~.,~~h~~|    ",
            b"         .,~~~---    ",
            b"          ,          ",
        ],
        _ => &[
            b"   ...~~~~~~~~~...   ",
            b"  ~==.=====m===.==~  ",
            b"  ~=s......==...==~  ",
            b"  ~==.=~~...===.=j~  ",
            b"  ~~~.~q~~~.~~..~~~  ",
            b"     .~~~~~.~~.~     ",
            b"  ~U~.~~&~~...~~w~   ",
            b"   ~~.~~~~~.~~~~~    ",
            b"     ,,,,,,.~~~      ",
            b"     ~~~~~..~~R      ",
            b"          .          ",
        ],
    }
}

// Run the street along the slope. Shops need the flatter upper side,
// while the open yard faces lower ground or the nearby water.
fn aspect(t: &Terrain, center: IVec2) -> IVec2 {
    let cost = |&d: &IVec2| {
        let mut lo = f32::INFINITY;
        let mut hi = f32::NEG_INFINITY;
        let mut shore = 0.;
        for x in [-8, 0, 8] {
            let p = center + x * d.perp();
            let yard = index(p + 8 * d, t.side);
            shore += t.h[yard] + f32::from(t.coast[yard].min(14));
            for y in [3, 8] {
                let h = t.h[index(p - y * d, t.side)];
                lo = lo.min(h);
                hi = hi.max(h);
            }
        }
        ((shore + 3. * (hi - lo)) * 10.).round() as i32
    };
    [IVec2::X, IVec2::Y, IVec2::NEG_X, IVec2::NEG_Y]
        .into_iter()
        .min_by_key(cost)
        .unwrap()
}

pub(crate) fn market(t: &mut Terrain, center: IVec2, hand: i32, seed: i32) -> [IVec2; 3] {
    let out = aspect(t, center);
    stamp(
        &mut t.cells,
        t.side,
        center,
        hand,
        out,
        t.island.traditions[0],
        seed,
    )
}

pub(super) fn stamp(
    cells: &mut [Cell],
    side: i32,
    center: IVec2,
    hand: i32,
    out: IVec2,
    id: u8,
    seed: i32,
) -> [IVec2; 3] {
    let local = &STYLES[id as usize - 1];
    let trade = match seed.rem_euclid(6) {
        0 => "exchange_square",
        1 => "well_close",
        _ => &local.industry,
    };
    let top = shops(local.plan);
    let bottom = stalls(trade);
    // End the paving just beyond the last shop walk. The road builder
    // will continue the lanes that are actually used by the village.
    let opening = |&glyph: &u8| b".,:=".contains(&glyph);
    let mut street = [b' '; 21];
    let mut edge = 7..13;
    for row in [top[8], bottom[0]] {
        if let Some(lo) = row.iter().position(opening) {
            edge.start = edge.start.min(lo.saturating_sub(1));
        }
        if let Some(hi) = row.iter().rposition(opening) {
            edge.end = edge.end.max(hi + 2).min(21);
        }
    }
    street[edge.clone()].fill(b'.');
    let along = ivec2(out.y.abs(), out.x.abs()) * hand;
    for (y, row) in top
        .iter()
        .copied()
        .chain([&street])
        .chain(bottom.iter().copied())
        .enumerate()
    {
        for (x, &glyph) in row.iter().enumerate() {
            if glyph == b' ' {
                continue;
            }
            let p = center + (x as i32 - 10) * along + (y as i32 - 10) * out;
            let c = &mut cells[index(p, side)];
            let paving = if glyph == b',' { 2 } else { 3 };
            lay_turned(c, glyph, id, hand, out.x != 0, paving);
        }
    }
    [
        center - out + (edge.start as i32 - 10) * along,
        center - out + (edge.end as i32 - 11) * along,
        center + 10 * out,
    ]
}
